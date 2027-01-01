// Pure-Dart specifications and deterministic simulation engines for DSH-EDU
// Universal STEM v3.0 Interactive Labs:
// 1. EduAlgorithmLabSpec / EduAlgorithmSimulator:
//    Bubble Sort, Insertion Sort, Binary Search, and BFS Grid Shortest Path
//    with step-by-step traces, pseudocode line tracking, and POE prediction prompts.
// 2. EduPhysicsCircuitLabSpec / EduPhysicsCircuitSolver:
//    Inclined Plane force vectors & energy balance + DC Series/Parallel & RC Charging circuits.
// 3. EduChemistryLabSpec / EduChemistrySolver:
//    Exact charge-balance Acid-Base pH Titration curves (strong & weak acid) +
//    van 't Hoff / Le Chatelier chemical equilibrium shift solver.
// 4. EduGeometryLabSpec / EduGeometrySolver:
//    Dynamic triangle geometry with exact side lengths, interior angles (sum = 180 deg),
//    Shoelace/Heron area, centroid G, circumcenter O, orthocenter H, altitudes, and Euler line.
//
// Kept outside lib/ui/ with ZERO Flutter / lib/ui/ imports to obey
// test/arch/import_direction_test.dart.

import 'dart:collection';
import 'dart:math' as math;

// ── Unified Sealed Spec Hierarchy ───────────────────────────────────────────

/// Root sealed specification for all Universal STEM v3.0 interactive labs.
///
/// Designed for zero-conflict plug-in: parse any JSON map with [tryParse] and
/// dispatch directly to `EduStemV3LabView`.
sealed class EduStemV3LabSpec {
  const EduStemV3LabSpec({this.label});

  /// Optional custom title shown in the lab header.
  final String? label;

  /// Canonical JSON `type` discriminator for this lab.
  String get labType;

  /// Serializes this spec into a JSON-compatible map.
  Map<String, Object?> toJson();

  /// Parses a JSON map into its concrete [EduStemV3LabSpec], or returns `null`
  /// if the payload does not match any supported v3.0 STEM lab type.
  static EduStemV3LabSpec? tryParse(Map<String, Object?> map) {
    final rawType = _str(map['type'])?.toLowerCase();
    if (rawType == null || rawType.isEmpty) return null;
    return EduAlgorithmLabSpec.tryParse(map) ??
        EduPhysicsCircuitLabSpec.tryParse(map) ??
        EduChemistryLabSpec.tryParse(map) ??
        EduGeometryLabSpec.tryParse(map);
  }
}

// ── 1. Algorithm & Data Structures Lab ──────────────────────────────────────

/// Supported algorithms in [EduAlgorithmLabSpec].
enum EduAlgorithmKind {
  bubbleSort,
  insertionSort,
  binarySearch,
  bfsGrid;

  static EduAlgorithmKind? tryParse(Object? raw) {
    return switch (_str(raw)?.toLowerCase()) {
      'bubble' || 'bubble_sort' || 'bubblesort' => EduAlgorithmKind.bubbleSort,
      'insertion' || 'insertion_sort' || 'insertionsort' => EduAlgorithmKind.insertionSort,
      'binary' || 'binary_search' || 'binarysearch' || 'bsearch' => EduAlgorithmKind.binarySearch,
      'bfs' || 'bfs_grid' || 'bfsgrid' || 'shortest_path' || 'graph_bfs' => EduAlgorithmKind.bfsGrid,
      _ => null,
    };
  }

  String get label => switch (this) {
    EduAlgorithmKind.bubbleSort => '冒泡排序',
    EduAlgorithmKind.insertionSort => '插入排序',
    EduAlgorithmKind.binarySearch => '二分查找',
    EduAlgorithmKind.bfsGrid => 'BFS 最短路',
  };

  String get shortLabel => switch (this) {
    EduAlgorithmKind.bubbleSort => '冒泡',
    EduAlgorithmKind.insertionSort => '插入',
    EduAlgorithmKind.binarySearch => '二分',
    EduAlgorithmKind.bfsGrid => 'BFS',
  };

  String get complexityBadge => switch (this) {
    EduAlgorithmKind.bubbleSort => 'O(n²)',
    EduAlgorithmKind.insertionSort => 'O(n²)',
    EduAlgorithmKind.binarySearch => 'O(log n)',
    EduAlgorithmKind.bfsGrid => 'O(V+E)',
  };
}

/// Discrete grid coordinate `(row, col)` for BFS grid pathfinding.
final class EduGridPoint {
  const EduGridPoint(this.row, this.col);

  final int row;
  final int col;

  String get key => '$row,$col';

  Map<String, Object?> toJson() => {'row': row, 'col': col};

  static EduGridPoint? tryParse(Object? raw) {
    if (raw is Map) {
      final r = _option(raw, const ['row', 'r'], _int);
      final c = _option(raw, const ['col', 'c'], _int);
      if (r != null && c != null) return EduGridPoint(r, c);
    } else if (raw is List && raw.length == 2) {
      final r = _int(raw[0]);
      final c = _int(raw[1]);
      if (r != null && c != null) return EduGridPoint(r, c);
    }
    return null;
  }

  @override
  bool operator ==(Object other) => other is EduGridPoint && other.row == row && other.col == col;

  @override
  int get hashCode => Object.hash(row, col);

  @override
  String toString() => '($row,$col)';
}

/// Predict-Observe-Explain (POE) prompt attached to a decision step in an algorithm trace.
final class EduAlgoPoePrompt {
  const EduAlgoPoePrompt({
    required this.question,
    required this.options,
    required this.correctIndex,
    required this.explanation,
  });

  final String question;
  final List<String> options;
  final int correctIndex;
  final String explanation;
}

/// Single deterministic execution frame emitted by [EduAlgorithmSimulator].
final class EduAlgoFrame {
  const EduAlgoFrame({
    required this.step,
    required this.array,
    this.activeI,
    this.activeJ,
    this.midIndex,
    this.foundIndex,
    this.swapped = false,
    this.sortedBoundary = 0,
    required this.comparisons,
    required this.swaps,
    required this.activeLine,
    required this.description,
    this.poePrompt,
    this.gridRows = 0,
    this.gridCols = 0,
    this.currentCell,
    this.frontier = const [],
    this.visited = const [],
    this.walls = const [],
    this.shortestPath = const [],
    this.distances = const {},
  });

  final int step;
  final List<int> array;
  final int? activeI;
  final int? activeJ;
  final int? midIndex;

  /// For binary search: matched index, or `-1` when search terminates without match.
  /// For BFS: shortest path edge count when goal is reached, or `-1` when unreachable.
  final int? foundIndex;
  final bool swapped;

  /// For bubble sort: start index of sorted suffix (`idx >= sortedBoundary` is sorted).
  /// For insertion sort: length of sorted prefix (`idx < sortedBoundary` is sorted).
  final int sortedBoundary;
  final int comparisons;
  final int swaps;

  /// 1-indexed active line in [EduAlgorithmSimulator.pseudocode].
  final int activeLine;
  final String description;
  final EduAlgoPoePrompt? poePrompt;

  // Grid BFS fields.
  final int gridRows;
  final int gridCols;
  final EduGridPoint? currentCell;
  final List<EduGridPoint> frontier;
  final List<EduGridPoint> visited;
  final List<EduGridPoint> walls;
  final List<EduGridPoint> shortestPath;
  final Map<String, int> distances;
}

/// Specification for the Algorithm & Data Structures Interactive Lab.
final class EduAlgorithmLabSpec extends EduStemV3LabSpec {
  EduAlgorithmLabSpec({
    this.kind = EduAlgorithmKind.bubbleSort,
    List<int> initialArray = defaultArray,
    this.target = 7,
    int gridRows = 5,
    int gridCols = 6,
    EduGridPoint? start,
    EduGridPoint? goal,
    List<EduGridPoint> walls = defaultWalls,
    super.label,
  }) : initialArray = List<int>.unmodifiable(_sanitizeArray(initialArray)),
       gridRows = gridRows.clamp(3, 8),
       gridCols = gridCols.clamp(3, 8),
       start = _clampPoint(start ?? const EduGridPoint(0, 0), gridRows.clamp(3, 8), gridCols.clamp(3, 8)),
       goal = _clampPoint(
         goal ?? EduGridPoint(gridRows.clamp(3, 8) - 1, gridCols.clamp(3, 8) - 1),
         gridRows.clamp(3, 8),
         gridCols.clamp(3, 8),
       ),
       walls = List<EduGridPoint>.unmodifiable(
         _sanitizeWalls(
           walls,
           gridRows.clamp(3, 8),
           gridCols.clamp(3, 8),
           _clampPoint(start ?? const EduGridPoint(0, 0), gridRows.clamp(3, 8), gridCols.clamp(3, 8)),
           _clampPoint(
             goal ?? EduGridPoint(gridRows.clamp(3, 8) - 1, gridCols.clamp(3, 8) - 1),
             gridRows.clamp(3, 8),
             gridCols.clamp(3, 8),
           ),
         ),
       );

  static const List<int> defaultArray = [6, 2, 8, 4, 1, 7, 3];
  static const List<EduGridPoint> defaultWalls = [
    EduGridPoint(0, 2),
    EduGridPoint(1, 2),
    EduGridPoint(2, 2),
    EduGridPoint(2, 4),
    EduGridPoint(3, 4),
  ];

  final EduAlgorithmKind kind;
  final List<int> initialArray;
  final int target;
  final int gridRows;
  final int gridCols;
  final EduGridPoint start;
  final EduGridPoint goal;
  final List<EduGridPoint> walls;

  @override
  String get labType => 'algorithm';

  EduAlgorithmLabSpec copyWith({
    EduAlgorithmKind? kind,
    List<int>? initialArray,
    int? target,
    int? gridRows,
    int? gridCols,
    EduGridPoint? start,
    EduGridPoint? goal,
    List<EduGridPoint>? walls,
    String? label,
  }) => EduAlgorithmLabSpec(
    kind: kind ?? this.kind,
    initialArray: initialArray ?? this.initialArray,
    target: target ?? this.target,
    gridRows: gridRows ?? this.gridRows,
    gridCols: gridCols ?? this.gridCols,
    start: start ?? this.start,
    goal: goal ?? this.goal,
    walls: walls ?? this.walls,
    label: label ?? this.label,
  );

  /// Generates the full deterministic execution trace for this spec.
  List<EduAlgoFrame> simulate() => EduAlgorithmSimulator.simulate(this);

  static EduAlgorithmLabSpec? tryParse(Map<String, Object?> map) {
    final rawType = _str(map['type'])?.toLowerCase();
    const accepted = {
      'algorithm',
      'algo',
      'sorting',
      'bubble_sort',
      'insertion_sort',
      'binary_search',
      'bfs',
      'bfs_grid',
      'shortest_path',
    };
    if (rawType == null || !accepted.contains(rawType)) return null;

    final kind = _option(
      map,
      const ['kind', 'algorithm', 'mode', 'name'],
      EduAlgorithmKind.tryParse,
      implied: EduAlgorithmKind.tryParse(rawType),
      fallback: EduAlgorithmKind.bubbleSort,
    );
    if (kind == null) return null;

    final array = _listOption(map, const ['array', 'initialArray', 'values'], _int, defaultArray);
    final target = _option(map, const ['target'], _int, fallback: 7);
    final rows = _option(map, const ['gridRows', 'rows'], _int, fallback: 5);
    final cols = _option(map, const ['gridCols', 'cols'], _int, fallback: 6);
    if (array == null || target == null || rows == null || cols == null) return null;
    final start = _option(map, const ['start'], EduGridPoint.tryParse, fallback: const EduGridPoint(0, 0));
    final goal = _option(map, const ['goal'], EduGridPoint.tryParse, fallback: EduGridPoint(rows - 1, cols - 1));
    const wallKeys = ['walls', 'obstacles'];
    final walls = _listOption(map, wallKeys, EduGridPoint.tryParse, defaultWalls);
    if (start == null || goal == null || walls == null) return null;

    final spec = EduAlgorithmLabSpec(
      kind: kind,
      initialArray: array,
      target: target,
      gridRows: rows,
      gridCols: cols,
      start: start,
      goal: goal,
      walls: walls,
      label: _str(map['label']),
    );
    // Preset walls can fall outside a custom grid. Only explicit walls are binding.
    if (!_listEq(spec.initialArray, array) ||
        spec.gridRows != rows ||
        spec.gridCols != cols ||
        spec.start != start ||
        spec.goal != goal ||
        (wallKeys.any(map.containsKey) && !_listEq(spec.walls, walls))) {
      return null;
    }
    return spec;
  }

  @override
  Map<String, Object?> toJson() => {
    'type': labType,
    'kind': kind.name,
    'initialArray': initialArray,
    'target': target,
    'gridRows': gridRows,
    'gridCols': gridCols,
    'start': start.toJson(),
    'goal': goal.toJson(),
    'walls': [for (final w in walls) w.toJson()],
    if (label != null) 'label': label,
  };

  @override
  bool operator ==(Object other) =>
      other is EduAlgorithmLabSpec &&
      other.kind == kind &&
      _listEq(other.initialArray, initialArray) &&
      other.target == target &&
      other.gridRows == gridRows &&
      other.gridCols == gridCols &&
      other.start == start &&
      other.goal == goal &&
      _listEq(other.walls, walls) &&
      other.label == label;

  @override
  int get hashCode => Object.hash(
    kind,
    Object.hashAll(initialArray),
    target,
    gridRows,
    gridCols,
    start,
    goal,
    Object.hashAll(walls),
    label,
  );

  static List<int> _sanitizeArray(List<int> raw) {
    final list = raw.isEmpty ? defaultArray : raw;
    final trimmed = list.take(14).toList();
    if (trimmed.length == 1) return [...trimmed, trimmed.first + 1];
    return trimmed;
  }

  static EduGridPoint _clampPoint(EduGridPoint pt, int rows, int cols) =>
      EduGridPoint(pt.row.clamp(0, rows - 1), pt.col.clamp(0, cols - 1));

  static List<EduGridPoint> _sanitizeWalls(
    List<EduGridPoint> walls,
    int rows,
    int cols,
    EduGridPoint start,
    EduGridPoint goal,
  ) {
    final seen = <EduGridPoint>{};
    final out = <EduGridPoint>[];
    for (final w in walls) {
      if (w.row < 0 || w.row >= rows || w.col < 0 || w.col >= cols) continue;
      if (w == start || w == goal) continue;
      if (seen.add(w)) out.add(w);
    }
    return out;
  }
}

/// Deterministic execution trace generator for sorting, binary search, and BFS shortest path.
abstract final class EduAlgorithmSimulator {
  /// Returns 1-indexed pseudocode lines for [kind].
  static List<String> pseudocode(EduAlgorithmKind kind) => switch (kind) {
    EduAlgorithmKind.bubbleSort => const [
      '1. for pass ← 0 to n - 2:',
      '2.   for j ← 0 to n - 2 - pass:',
      '3.     if a[j] > a[j + 1]:',
      '4.       swap(a[j], a[j + 1])',
      '5.   if no swaps in pass: break',
      '6. return sorted array a',
    ],
    EduAlgorithmKind.insertionSort => const [
      '1. for i ← 1 to n - 1:',
      '2.   key ← a[i], j ← i - 1',
      '3.   while j ≥ 0 and a[j] > key:',
      '4.     shift a[j] right (swap with key)',
      '5.   insert key at position j + 1',
      '6. return sorted array a',
    ],
    EduAlgorithmKind.binarySearch => const [
      '1. lo ← 0, hi ← n - 1  (sorted array)',
      '2. while lo ≤ hi:',
      '3.   mid ← ⌊(lo + hi) / 2⌋',
      '4.   if a[mid] == target: return mid',
      '5.   if a[mid] < target: lo ← mid + 1',
      '6.   else: hi ← mid - 1',
      '7. return -1 (not found)',
    ],
    EduAlgorithmKind.bfsGrid => const [
      '1. queue ← [start], dist[start] ← 0',
      '2. while queue is not empty:',
      '3.   u ← queue.dequeue()',
      '4.   if u == goal: reconstruct path',
      '5.   for each open neighbor v of u:',
      '6.     if v unvisited: dist[v] ← dist[u]+1, enqueue(v)',
    ],
  };

  /// Generates all frames for [spec]. Always returns at least 1 frame.
  static List<EduAlgoFrame> simulate(EduAlgorithmLabSpec spec) => switch (spec.kind) {
    EduAlgorithmKind.bubbleSort => _simulateBubbleSort(spec.initialArray),
    EduAlgorithmKind.insertionSort => _simulateInsertionSort(spec.initialArray),
    EduAlgorithmKind.binarySearch => _simulateBinarySearch(spec.initialArray, spec.target),
    EduAlgorithmKind.bfsGrid => _simulateBfsGrid(spec),
  };

  static List<EduAlgoFrame> _simulateBubbleSort(List<int> source) {
    final a = List<int>.from(source);
    final n = a.length;
    final frames = <EduAlgoFrame>[];
    var comparisons = 0;
    var swaps = 0;

    frames.add(
      EduAlgoFrame(
        step: 0,
        array: List<int>.unmodifiable(a),
        sortedBoundary: n,
        comparisons: 0,
        swaps: 0,
        activeLine: 1,
        description: '初始数组（共 $n 项），准备开始冒泡排序',
        poePrompt: n >= 2
            ? EduAlgoPoePrompt(
                question: '首轮比较 a[0]=${a[0]} 与 a[1]=${a[1]}，下一步是否会交换？',
                options: const ['会交换', '不交换'],
                correctIndex: a[0] > a[1] ? 0 : 1,
                explanation: a[0] > a[1]
                    ? '因为 a[0]=${a[0]} > a[1]=${a[1]}，满足冒泡交换条件。'
                    : '因为 a[0]=${a[0]} ≤ a[1]=${a[1]}，顺序正确无需交换。',
              )
            : null,
      ),
    );

    for (var pass = 0; pass < n - 1; pass++) {
      var swappedInPass = false;
      final boundary = n - pass;
      for (var j = 0; j < n - 1 - pass; j++) {
        comparisons++;
        final willSwap = a[j] > a[j + 1];
        frames.add(
          EduAlgoFrame(
            step: frames.length,
            array: List<int>.unmodifiable(a),
            activeI: j,
            activeJ: j + 1,
            swapped: false,
            sortedBoundary: boundary,
            comparisons: comparisons,
            swaps: swaps,
            activeLine: 3,
            description: '比较 a[$j]=${a[j]} 与 a[${j + 1}]=${a[j + 1]}',
            poePrompt: EduAlgoPoePrompt(
              question: '比较 a[$j]=${a[j]} 与 a[${j + 1}]=${a[j + 1]}，下一步是否会交换？',
              options: const ['会交换', '不交换'],
              correctIndex: willSwap ? 0 : 1,
              explanation: willSwap
                  ? '${a[j]} > ${a[j + 1]}，逆序对触发交换。'
                  : '${a[j]} ≤ ${a[j + 1]}，已有序，保持原位。',
            ),
          ),
        );
        if (willSwap) {
          final tmp = a[j];
          a[j] = a[j + 1];
          a[j + 1] = tmp;
          swaps++;
          swappedInPass = true;
          frames.add(
            EduAlgoFrame(
              step: frames.length,
              array: List<int>.unmodifiable(a),
              activeI: j,
              activeJ: j + 1,
              swapped: true,
              sortedBoundary: boundary,
              comparisons: comparisons,
              swaps: swaps,
              activeLine: 4,
              description: '交换 a[$j] 与 a[${j + 1}] → [${a[j]}, ${a[j + 1]}]',
            ),
          );
        }
      }
      if (!swappedInPass) {
        frames.add(
          EduAlgoFrame(
            step: frames.length,
            array: List<int>.unmodifiable(a),
            sortedBoundary: 0,
            comparisons: comparisons,
            swaps: swaps,
            activeLine: 5,
            description: '本轮零交换，提前收敛完成排序！',
          ),
        );
        return frames;
      }
    }

    frames.add(
      EduAlgoFrame(
        step: frames.length,
        array: List<int>.unmodifiable(a),
        sortedBoundary: 0,
        comparisons: comparisons,
        swaps: swaps,
        activeLine: 6,
        description: '冒泡排序完成：共 $comparisons 次比较，$swaps 次交换',
      ),
    );
    return frames;
  }

  static List<EduAlgoFrame> _simulateInsertionSort(List<int> source) {
    final a = List<int>.from(source);
    final n = a.length;
    final frames = <EduAlgoFrame>[];
    var comparisons = 0;
    var swaps = 0;

    frames.add(
      EduAlgoFrame(
        step: 0,
        array: List<int>.unmodifiable(a),
        sortedBoundary: 1,
        comparisons: 0,
        swaps: 0,
        activeLine: 1,
        description: '初始状态：a[0]=${a[0]} 视为已排序前缀',
        poePrompt: n >= 2
            ? EduAlgoPoePrompt(
                question: '待插入元素 a[1]=${a[1]} 与有序区尾部 a[0]=${a[0]} 相比，是否需要左移插入？',
                options: const ['需要交换/左移', '直接留在原位'],
                correctIndex: a[0] > a[1] ? 0 : 1,
                explanation: a[0] > a[1]
                    ? '${a[0]} > ${a[1]}，需将 ${a[0]} 右移以腾出位置。'
                    : '${a[0]} ≤ ${a[1]}，直接扩充有序前缀。',
              )
            : null,
      ),
    );

    for (var i = 1; i < n; i++) {
      final key = a[i];
      frames.add(
        EduAlgoFrame(
          step: frames.length,
          array: List<int>.unmodifiable(a),
          activeI: i,
          midIndex: i,
          sortedBoundary: i,
          comparisons: comparisons,
          swaps: swaps,
          activeLine: 2,
          description: '选取待插入元素 key = a[$i] = $key',
        ),
      );
      var j = i - 1;
      while (j >= 0) {
        comparisons++;
        final willShift = a[j] > key;
        frames.add(
          EduAlgoFrame(
            step: frames.length,
            array: List<int>.unmodifiable(a),
            activeI: j,
            activeJ: j + 1,
            midIndex: j + 1,
            sortedBoundary: i,
            comparisons: comparisons,
            swaps: swaps,
            activeLine: 3,
            description: '比较有序区 a[$j]=${a[j]} 与 key=$key',
            poePrompt: EduAlgoPoePrompt(
              question: '有序元素 a[$j]=${a[j]} 与 key=$key 比较，下一步是否会右移交换？',
              options: const ['会交换右移', '停止并落位'],
              correctIndex: willShift ? 0 : 1,
              explanation: willShift
                  ? 'a[$j]=${a[j]} > $key，继续向左寻找插入点。'
                  : 'a[$j]=${a[j]} ≤ $key，找到正确插入位置 ${j + 1}。',
            ),
          ),
        );
        if (willShift) {
          final tmp = a[j];
          a[j] = a[j + 1];
          a[j + 1] = tmp;
          swaps++;
          frames.add(
            EduAlgoFrame(
              step: frames.length,
              array: List<int>.unmodifiable(a),
              activeI: j,
              activeJ: j + 1,
              midIndex: j,
              swapped: true,
              sortedBoundary: i,
              comparisons: comparisons,
              swaps: swaps,
              activeLine: 4,
              description: '将 ${a[j + 1]} 右移，key=$key 暂置于下标 $j',
            ),
          );
          j--;
        } else {
          break;
        }
      }
      frames.add(
        EduAlgoFrame(
          step: frames.length,
          array: List<int>.unmodifiable(a),
          activeI: j + 1,
          sortedBoundary: i + 1,
          comparisons: comparisons,
          swaps: swaps,
          activeLine: 5,
          description: '前 ${i + 1} 个元素已有序（key=$key 落位于下标 ${j + 1}）',
        ),
      );
    }

    frames.add(
      EduAlgoFrame(
        step: frames.length,
        array: List<int>.unmodifiable(a),
        sortedBoundary: n,
        comparisons: comparisons,
        swaps: swaps,
        activeLine: 6,
        description: '插入排序完成：共 $comparisons 次比较，$swaps 次移动',
      ),
    );
    return frames;
  }

  static List<EduAlgoFrame> _simulateBinarySearch(List<int> source, int target) {
    final a = List<int>.from(source)..sort();
    final n = a.length;
    final frames = <EduAlgoFrame>[];
    var lo = 0;
    var hi = n - 1;
    var comparisons = 0;

    frames.add(
      EduAlgoFrame(
        step: 0,
        array: List<int>.unmodifiable(a),
        activeI: lo,
        activeJ: hi,
        comparisons: 0,
        swaps: 0,
        activeLine: 1,
        description: '已排序数组查找目标 target = $target，初始区间 [$lo, $hi]',
      ),
    );

    while (lo <= hi) {
      final mid = lo + ((hi - lo) >> 1);
      final val = a[mid];
      comparisons++;
      final correctBranch = val == target ? 0 : (target < val ? 1 : 2);
      final branchExplain = switch (correctBranch) {
        0 => 'a[$mid] = $val == $target，直接命中！',
        1 => 'target=$target < a[$mid]=$val，目标只可能落在左半区 [$lo, ${mid - 1}]。',
        _ => 'target=$target > a[$mid]=$val，目标只可能落在右半区 [${mid + 1}, $hi]。',
      };

      frames.add(
        EduAlgoFrame(
          step: frames.length,
          array: List<int>.unmodifiable(a),
          activeI: lo,
          activeJ: hi,
          midIndex: mid,
          comparisons: comparisons,
          swaps: 0,
          activeLine: 3,
          description: '区间 [$lo, $hi] 取中点 mid=$mid，a[$mid]=$val',
          poePrompt: EduAlgoPoePrompt(
            question: '中点 a[$mid]=$val 与目标 $target 比较，搜索区间应偏向哪侧？',
            options: const ['命中目标', '向左半区', '向右半区'],
            correctIndex: correctBranch,
            explanation: branchExplain,
          ),
        ),
      );

      if (val == target) {
        frames.add(
          EduAlgoFrame(
            step: frames.length,
            array: List<int>.unmodifiable(a),
            activeI: lo,
            activeJ: hi,
            midIndex: mid,
            foundIndex: mid,
            comparisons: comparisons,
            swaps: 0,
            activeLine: 4,
            description: '命中目标 $target！位于下标 $mid（共比较 $comparisons 次）',
          ),
        );
        return frames;
      } else if (val < target) {
        lo = mid + 1;
        frames.add(
          EduAlgoFrame(
            step: frames.length,
            array: List<int>.unmodifiable(a),
            activeI: lo,
            activeJ: hi,
            midIndex: mid,
            comparisons: comparisons,
            swaps: 0,
            activeLine: 5,
            description: 'a[$mid]=$val < $target，收缩左边界 lo ← $lo',
          ),
        );
      } else {
        hi = mid - 1;
        frames.add(
          EduAlgoFrame(
            step: frames.length,
            array: List<int>.unmodifiable(a),
            activeI: lo,
            activeJ: hi,
            midIndex: mid,
            comparisons: comparisons,
            swaps: 0,
            activeLine: 6,
            description: 'a[$mid]=$val > $target，收缩右边界 hi ← $hi',
          ),
        );
      }
    }

    frames.add(
      EduAlgoFrame(
        step: frames.length,
        array: List<int>.unmodifiable(a),
        activeI: lo,
        activeJ: hi,
        foundIndex: -1,
        comparisons: comparisons,
        swaps: 0,
        activeLine: 7,
        description: '区间为空（lo=$lo > hi=$hi），目标 $target 不在数组中',
      ),
    );
    return frames;
  }

  static List<EduAlgoFrame> _simulateBfsGrid(EduAlgorithmLabSpec spec) {
    final rows = spec.gridRows;
    final cols = spec.gridCols;
    final wallSet = spec.walls.toSet();
    final queue = Queue<EduGridPoint>()..add(spec.start);
    final visited = <EduGridPoint>[spec.start];
    final visitedSet = <EduGridPoint>{spec.start};
    final parent = <EduGridPoint, EduGridPoint?>{spec.start: null};
    final dist = <String, int>{spec.start.key: 0};

    final frames = <EduAlgoFrame>[
      EduAlgoFrame(
        step: 0,
        array: const [],
        comparisons: 0,
        swaps: 1,
        activeLine: 1,
        description: '起点 S=${spec.start} 入队，dist=0，按层扩展寻找终点 G=${spec.goal}',
        gridRows: rows,
        gridCols: cols,
        currentCell: spec.start,
        frontier: List<EduGridPoint>.unmodifiable(queue),
        visited: List<EduGridPoint>.unmodifiable(visited),
        walls: spec.walls,
        distances: Map<String, int>.unmodifiable(dist),
      ),
    ];

    const dirs = [
      EduGridPoint(-1, 0),
      EduGridPoint(0, 1),
      EduGridPoint(1, 0),
      EduGridPoint(0, -1),
    ];

    var pops = 0;
    var enqueues = 1;

    while (queue.isNotEmpty) {
      final u = queue.removeFirst();
      pops++;
      final uDist = dist[u.key]!;

      if (u == spec.goal) {
        final path = <EduGridPoint>[];
        EduGridPoint? cur = u;
        while (cur != null) {
          path.add(cur);
          cur = parent[cur];
        }
        final ordered = path.reversed.toList(growable: false);
        frames.add(
          EduAlgoFrame(
            step: frames.length,
            array: const [],
            foundIndex: ordered.length - 1,
            comparisons: pops,
            swaps: enqueues,
            activeLine: 4,
            description: '抵达终点 G=$u！BFS 保证最短路径长度 = ${ordered.length - 1} 步',
            gridRows: rows,
            gridCols: cols,
            currentCell: u,
            frontier: List<EduGridPoint>.unmodifiable(queue),
            visited: List<EduGridPoint>.unmodifiable(visited),
            walls: spec.walls,
            shortestPath: List<EduGridPoint>.unmodifiable(ordered),
            distances: Map<String, int>.unmodifiable(dist),
          ),
        );
        return frames;
      }

      final nextNeighbors = <EduGridPoint>[];
      for (final d in dirs) {
        final nr = u.row + d.row;
        final nc = u.col + d.col;
        if (nr < 0 || nr >= rows || nc < 0 || nc >= cols) continue;
        final v = EduGridPoint(nr, nc);
        if (wallSet.contains(v) || visitedSet.contains(v)) continue;
        nextNeighbors.add(v);
      }
      final hitsGoalNext = nextNeighbors.contains(spec.goal);

      for (final v in nextNeighbors) {
        visitedSet.add(v);
        visited.add(v);
        parent[v] = u;
        dist[v.key] = uDist + 1;
        queue.add(v);
        enqueues++;
      }

      frames.add(
        EduAlgoFrame(
          step: frames.length,
          array: const [],
          comparisons: pops,
          swaps: enqueues,
          activeLine: nextNeighbors.isEmpty ? 3 : 6,
          description: nextNeighbors.isEmpty
              ? '出队 $u (d=$uDist)，无新可通行邻格'
              : '出队 $u (d=$uDist)，将 ${nextNeighbors.length} 个未访问邻格入队 (d=${uDist + 1})',
          poePrompt: EduAlgoPoePrompt(
            question: '扩展 $u 后，下一层邻接点中是否已发现终点 G=${spec.goal}？',
            options: const ['已发现终点入队', '尚未触达终点'],
            correctIndex: hitsGoalNext ? 0 : 1,
            explanation: hitsGoalNext
                ? '终点 G 紧邻 $u，已被标记为最短距离 ${uDist + 1}。'
                : '本层扩展距离为 ${uDist + 1}，继续按 FIFO 队列逐层推进。',
          ),
          gridRows: rows,
          gridCols: cols,
          currentCell: u,
          frontier: List<EduGridPoint>.unmodifiable(queue),
          visited: List<EduGridPoint>.unmodifiable(visited),
          walls: spec.walls,
          distances: Map<String, int>.unmodifiable(dist),
        ),
      );
    }

    frames.add(
      EduAlgoFrame(
        step: frames.length,
        array: const [],
        foundIndex: -1,
        comparisons: pops,
        swaps: enqueues,
        activeLine: 2,
        description: '队列已空，起点 S 无法抵达终点 G（障碍物完全阻隔）',
        gridRows: rows,
        gridCols: cols,
        frontier: const [],
        visited: List<EduGridPoint>.unmodifiable(visited),
        walls: spec.walls,
        distances: Map<String, int>.unmodifiable(dist),
      ),
    );
    return frames;
  }
}

// ── 2. Physics Force/Energy & DC/RC Circuit Lab ─────────────────────────────

/// Active sub-mode of [EduPhysicsCircuitLabSpec].
enum EduPhysicsCircuitMode {
  inclinedPlane,
  dcRcCircuit;

  static EduPhysicsCircuitMode? tryParse(Object? raw) {
    return switch (_str(raw)?.toLowerCase()) {
      'inclined_plane' || 'inclinedplane' || 'incline' || 'force_vectors' => EduPhysicsCircuitMode.inclinedPlane,
      'circuit' ||
      'dc' ||
      'rc' ||
      'rc_circuit' ||
      'dc_circuit' ||
      'dc_rc' ||
      'dc_rc_circuit' ||
      'dcrccircuit' => EduPhysicsCircuitMode.dcRcCircuit,
      _ => null,
    };
  }

  String get label => switch (this) {
    EduPhysicsCircuitMode.inclinedPlane => '斜面受力',
    EduPhysicsCircuitMode.dcRcCircuit => 'RC 电路',
  };
}

/// Circuit topology when [EduPhysicsCircuitLabSpec.mode] is [EduPhysicsCircuitMode.dcRcCircuit].
enum EduCircuitTopology {
  series,
  parallel,
  rcCharging;

  static EduCircuitTopology? tryParse(Object? raw) {
    return switch (_str(raw)?.toLowerCase()) {
      'series' || 'dc_series' => EduCircuitTopology.series,
      'parallel' || 'dc_parallel' => EduCircuitTopology.parallel,
      'rc' || 'rc_charging' || 'rccharging' || 'rc_circuit' => EduCircuitTopology.rcCharging,
      _ => null,
    };
  }

  String get label => switch (this) {
    EduCircuitTopology.series => 'DC 串联',
    EduCircuitTopology.parallel => 'DC 并联',
    EduCircuitTopology.rcCharging => 'RC 充电',
  };
}

/// Exact mechanical solution for a block on an inclined plane with Coulomb friction.
final class EduInclinedPlaneResult {
  const EduInclinedPlaneResult({
    required this.massKg,
    required this.angleDeg,
    required this.frictionMu,
    required this.gravity,
    required this.slopeLengthM,
    required this.weightN,
    required this.parallelGravityN,
    required this.normalForceN,
    required this.maxStaticFrictionN,
    required this.frictionForceN,
    required this.netForceN,
    required this.accelerationMs2,
    required this.isStaticEquilibrium,
    required this.criticalAngleDeg,
    required this.heightM,
    required this.initialPotentialJ,
    required this.thermalLossJ,
    required this.finalKineticJ,
    required this.finalSpeedMs,
  });

  final double massKg;
  final double angleDeg;
  final double frictionMu;
  final double gravity;
  final double slopeLengthM;
  final double weightN;
  final double parallelGravityN;
  final double normalForceN;
  final double maxStaticFrictionN;
  final double frictionForceN;
  final double netForceN;
  final double accelerationMs2;
  final bool isStaticEquilibrium;
  final double criticalAngleDeg;
  final double heightM;
  final double initialPotentialJ;
  final double thermalLossJ;
  final double finalKineticJ;
  final double finalSpeedMs;
}

/// Exact Ohm-Kirchhoff & RC transient circuit solution.
final class EduCircuitResult {
  const EduCircuitResult({
    required this.topology,
    required this.sourceVoltageV,
    required this.r1Ohm,
    required this.r2Ohm,
    required this.capacitanceUf,
    required this.timeMs,
    required this.equivalentResistanceOhm,
    required this.totalCurrentA,
    required this.branch1CurrentA,
    required this.branch2CurrentA,
    required this.vR1,
    required this.vR2,
    required this.capacitorVoltageV,
    required this.totalPowerW,
    required this.tauSeconds,
    required this.tauMs,
    required this.storedEnergyMj,
  });

  final EduCircuitTopology topology;
  final double sourceVoltageV;
  final double r1Ohm;
  final double r2Ohm;
  final double capacitanceUf;
  final double timeMs;
  final double equivalentResistanceOhm;
  final double totalCurrentA;
  final double branch1CurrentA;
  final double branch2CurrentA;
  final double vR1;
  final double vR2;
  final double capacitorVoltageV;
  final double totalPowerW;
  final double tauSeconds;
  final double tauMs;
  final double storedEnergyMj;

  /// Evaluates the exact RC charging curve $V_C(t) = V (1 - e^{-t/\tau})$ at [tMs].
  double capacitorVoltageAtMs(double tMs) {
    if (tMs <= 0 || tauMs <= 1e-12) return 0.0;
    return sourceVoltageV * (1.0 - math.exp(-tMs / tauMs));
  }
}

/// Specification for the Physics Force/Energy & DC/RC Circuit Lab.
final class EduPhysicsCircuitLabSpec extends EduStemV3LabSpec {
  EduPhysicsCircuitLabSpec({
    this.mode = EduPhysicsCircuitMode.inclinedPlane,
    double massKg = 2.0,
    double angleDeg = 30.0,
    double frictionMu = 0.25,
    double gravity = 9.8,
    double slopeLengthM = 4.0,
    this.topology = EduCircuitTopology.rcCharging,
    double voltageV = 12.0,
    double r1Ohm = 100.0,
    double r2Ohm = 200.0,
    double capacitanceUf = 500.0,
    double timeMs = 50.0,
    super.label,
  }) : massKg = massKg.clamp(0.2, 20.0),
       angleDeg = angleDeg.clamp(5.0, 75.0),
       frictionMu = frictionMu.clamp(0.0, 1.0),
       gravity = gravity.clamp(1.0, 25.0),
       slopeLengthM = slopeLengthM.clamp(0.5, 20.0),
       voltageV = voltageV.clamp(1.0, 24.0),
       r1Ohm = r1Ohm.clamp(10.0, 2000.0),
       r2Ohm = r2Ohm.clamp(10.0, 2000.0),
       capacitanceUf = capacitanceUf.clamp(10.0, 5000.0),
       _requestedTimeMs = timeMs;

  final EduPhysicsCircuitMode mode;
  final double massKg;
  final double angleDeg;
  final double frictionMu;
  final double gravity;
  final double slopeLengthM;

  final EduCircuitTopology topology;
  final double voltageV;
  final double r1Ohm;
  final double r2Ohm;
  final double capacitanceUf;
  final double _requestedTimeMs;

  /// Recompute the five-time-constant window after clamping R and C.
  double get maxTimeMs {
    final limit = 5.0 * EduPhysicsCircuitSolver._rcTauMs(r1Ohm, capacitanceUf);
    // Decimal inputs can put 5τ a few ulps below the requested endpoint.
    // Keep both the slider and the solver at that same endpoint.
    final excess = _requestedTimeMs - limit;
    return excess > 0 && excess <= limit * 1e-15 ? _requestedTimeMs : limit;
  }

  double get timeMs => _requestedTimeMs.clamp(0.0, topology == EduCircuitTopology.rcCharging ? maxTimeMs : 5000.0);

  @override
  String get labType => 'physics_circuit';

  EduInclinedPlaneResult solveInclinedPlane() => EduPhysicsCircuitSolver.solveInclinedPlane(
    massKg: massKg,
    angleDeg: angleDeg,
    frictionMu: frictionMu,
    gravity: gravity,
    slopeLengthM: slopeLengthM,
  );

  EduCircuitResult solveCircuit() => EduPhysicsCircuitSolver.solveCircuit(
    topology: topology,
    voltageV: voltageV,
    r1Ohm: r1Ohm,
    r2Ohm: r2Ohm,
    capacitanceUf: capacitanceUf,
    timeMs: timeMs,
  );

  EduPhysicsCircuitLabSpec copyWith({
    EduPhysicsCircuitMode? mode,
    double? massKg,
    double? angleDeg,
    double? frictionMu,
    double? gravity,
    double? slopeLengthM,
    EduCircuitTopology? topology,
    double? voltageV,
    double? r1Ohm,
    double? r2Ohm,
    double? capacitanceUf,
    double? timeMs,
    String? label,
  }) => EduPhysicsCircuitLabSpec(
    mode: mode ?? this.mode,
    massKg: massKg ?? this.massKg,
    angleDeg: angleDeg ?? this.angleDeg,
    frictionMu: frictionMu ?? this.frictionMu,
    gravity: gravity ?? this.gravity,
    slopeLengthM: slopeLengthM ?? this.slopeLengthM,
    topology: topology ?? this.topology,
    voltageV: voltageV ?? this.voltageV,
    r1Ohm: r1Ohm ?? this.r1Ohm,
    r2Ohm: r2Ohm ?? this.r2Ohm,
    capacitanceUf: capacitanceUf ?? this.capacitanceUf,
    // Only a DC detour needs the hidden RC cursor. While in RC mode the
    // visible, archived value is the starting point for the next adjustment.
    timeMs: timeMs ?? (this.topology == EduCircuitTopology.rcCharging ? this.timeMs : _requestedTimeMs),
    label: label ?? this.label,
  );

  static EduPhysicsCircuitLabSpec? tryParse(Map<String, Object?> map) {
    final rawType = _str(map['type'])?.toLowerCase();
    const accepted = {
      'physics_circuit',
      'physics',
      'inclined_plane',
      'force_vectors',
      'circuit',
      'dc_circuit',
      'rc_circuit',
    };
    if (rawType == null || !accepted.contains(rawType)) return null;

    // The solver only supports the built-in topologies, not arbitrary networks.
    if (map.containsKey('components') || map.containsKey('connections')) return null;
    const topologyKeys = ['topology', 'circuitType'];
    const voltageKeys = ['voltageV', 'voltage', 'v'];
    const r1Keys = ['r1Ohm', 'r1'];
    const r2Keys = ['r2Ohm', 'r2'];
    const capacitanceKeys = ['capacitanceUf', 'cUf', 'c'];
    const timeKeys = ['timeMs', 'tMs', 't'];
    const circuitKeys = [...topologyKeys, ...voltageKeys, ...r1Keys, ...r2Keys, ...capacitanceKeys, ...timeKeys];
    final topology = _option(
      map,
      topologyKeys,
      EduCircuitTopology.tryParse,
      implied: rawType == 'rc_circuit' ? EduCircuitTopology.rcCharging : null,
      fallback: EduCircuitTopology.rcCharging,
    );
    final mode = _option(
      map,
      const ['mode'],
      EduPhysicsCircuitMode.tryParse,
      implied: EduPhysicsCircuitMode.tryParse(rawType),
      fallback: circuitKeys.any(map.containsKey)
          ? EduPhysicsCircuitMode.dcRcCircuit
          : EduPhysicsCircuitMode.inclinedPlane,
    );
    if (mode == null || topology == null) return null;

    final inputs = _LabNumbers(map);
    final spec = EduPhysicsCircuitLabSpec(
      mode: mode,
      massKg: inputs.number(const ['massKg', 'mass', 'm'], 2.0),
      angleDeg: inputs.number(const ['angleDeg', 'angle', 'theta'], 30.0),
      frictionMu: inputs.number(const ['frictionMu', 'mu', 'friction'], 0.25),
      gravity: inputs.number(const ['gravity', 'g'], 9.8),
      slopeLengthM: inputs.number(const ['slopeLengthM', 'slopeLength', 'length'], 4.0),
      topology: topology,
      voltageV: inputs.number(voltageKeys, 12.0),
      r1Ohm: inputs.number(r1Keys, 100.0),
      r2Ohm: inputs.number(r2Keys, 200.0),
      capacitanceUf: inputs.number(capacitanceKeys, 500.0),
      timeMs: inputs.number(timeKeys, 50.0),
      label: _str(map['label']),
    );
    return inputs.preservedBy(spec) ? spec : null;
  }

  @override
  Map<String, Object?> toJson() => {
    'type': labType,
    'mode': mode.name,
    'massKg': massKg,
    'angleDeg': angleDeg,
    'frictionMu': frictionMu,
    'gravity': gravity,
    'slopeLengthM': slopeLengthM,
    'topology': topology.name,
    'voltageV': voltageV,
    'r1Ohm': r1Ohm,
    'r2Ohm': r2Ohm,
    'capacitanceUf': capacitanceUf,
    'timeMs': timeMs,
    if (label != null) 'label': label,
  };

  @override
  bool operator ==(Object other) =>
      other is EduPhysicsCircuitLabSpec &&
      other.mode == mode &&
      other.massKg == massKg &&
      other.angleDeg == angleDeg &&
      other.frictionMu == frictionMu &&
      other.gravity == gravity &&
      other.slopeLengthM == slopeLengthM &&
      other.topology == topology &&
      other.voltageV == voltageV &&
      other.r1Ohm == r1Ohm &&
      other.r2Ohm == r2Ohm &&
      other.capacitanceUf == capacitanceUf &&
      other.timeMs == timeMs &&
      other.label == label;

  @override
  int get hashCode => Object.hash(
    mode,
    massKg,
    angleDeg,
    frictionMu,
    gravity,
    slopeLengthM,
    topology,
    voltageV,
    r1Ohm,
    r2Ohm,
    capacitanceUf,
    timeMs,
    label,
  );
}

/// Exact analytical solvers for inclined-plane mechanics and DC/RC circuits.
abstract final class EduPhysicsCircuitSolver {
  static double _rcTauMs(double resistanceOhm, double capacitanceUf) => resistanceOhm * capacitanceUf / 1000.0;

  static EduInclinedPlaneResult solveInclinedPlane({
    required double massKg,
    required double angleDeg,
    required double frictionMu,
    double gravity = 9.8,
    double slopeLengthM = 4.0,
  }) {
    final rad = angleDeg * math.pi / 180.0;
    final sinT = math.sin(rad);
    final cosT = math.cos(rad);
    final weight = massKg * gravity;
    final parallel = weight * sinT;
    final normal = weight * cosT;
    final maxStatic = frictionMu * normal;
    final isStatic = parallel <= maxStatic + 1e-12;
    final friction = isStatic ? parallel : maxStatic;
    final netForce = isStatic ? 0.0 : math.max(0.0, parallel - maxStatic);
    final accel = isStatic ? 0.0 : netForce / massKg;
    final criticalDeg = math.atan(frictionMu) * 180.0 / math.pi;

    final height = slopeLengthM * sinT;
    final ep = massKg * gravity * height;
    final thermal = isStatic ? 0.0 : friction * slopeLengthM;
    final ek = isStatic ? 0.0 : math.max(0.0, ep - thermal);
    final speed = isStatic ? 0.0 : math.sqrt(2.0 * ek / massKg);

    return EduInclinedPlaneResult(
      massKg: massKg,
      angleDeg: angleDeg,
      frictionMu: frictionMu,
      gravity: gravity,
      slopeLengthM: slopeLengthM,
      weightN: weight,
      parallelGravityN: parallel,
      normalForceN: normal,
      maxStaticFrictionN: maxStatic,
      frictionForceN: friction,
      netForceN: netForce,
      accelerationMs2: accel,
      isStaticEquilibrium: isStatic,
      criticalAngleDeg: criticalDeg,
      heightM: height,
      initialPotentialJ: ep,
      thermalLossJ: thermal,
      finalKineticJ: ek,
      finalSpeedMs: speed,
    );
  }

  static EduCircuitResult solveCircuit({
    required EduCircuitTopology topology,
    required double voltageV,
    required double r1Ohm,
    required double r2Ohm,
    required double capacitanceUf,
    required double timeMs,
  }) {
    final cFarad = capacitanceUf * 1e-6;
    switch (topology) {
      case EduCircuitTopology.series:
        final req = r1Ohm + r2Ohm;
        final i = voltageV / req;
        final vr1 = i * r1Ohm;
        final vr2 = i * r2Ohm;
        final tauS = req * cFarad;
        return EduCircuitResult(
          topology: topology,
          sourceVoltageV: voltageV,
          r1Ohm: r1Ohm,
          r2Ohm: r2Ohm,
          capacitanceUf: capacitanceUf,
          timeMs: timeMs,
          equivalentResistanceOhm: req,
          totalCurrentA: i,
          branch1CurrentA: i,
          branch2CurrentA: i,
          vR1: vr1,
          vR2: vr2,
          capacitorVoltageV: 0.0,
          totalPowerW: voltageV * i,
          tauSeconds: tauS,
          tauMs: tauS * 1000.0,
          storedEnergyMj: 0.0,
        );
      case EduCircuitTopology.parallel:
        final req = (r1Ohm * r2Ohm) / (r1Ohm + r2Ohm);
        final i1 = voltageV / r1Ohm;
        final i2 = voltageV / r2Ohm;
        final iTotal = i1 + i2;
        final tauS = req * cFarad;
        return EduCircuitResult(
          topology: topology,
          sourceVoltageV: voltageV,
          r1Ohm: r1Ohm,
          r2Ohm: r2Ohm,
          capacitanceUf: capacitanceUf,
          timeMs: timeMs,
          equivalentResistanceOhm: req,
          totalCurrentA: iTotal,
          branch1CurrentA: i1,
          branch2CurrentA: i2,
          vR1: voltageV,
          vR2: voltageV,
          capacitorVoltageV: 0.0,
          totalPowerW: voltageV * iTotal,
          tauSeconds: tauS,
          tauMs: tauS * 1000.0,
          storedEnergyMj: 0.0,
        );
      case EduCircuitTopology.rcCharging:
        final tauMs = _rcTauMs(r1Ohm, capacitanceUf);
        final tauS = tauMs / 1000.0;
        final ratio = tauMs > 1e-12 ? (timeMs / tauMs).clamp(0.0, 60.0) : 60.0;
        final expNeg = math.exp(-ratio);
        final vc = voltageV * (1.0 - expNeg);
        final vr = voltageV * expNeg;
        final i = vr / r1Ohm;
        final energyMj = 0.5 * cFarad * vc * vc * 1000.0;
        return EduCircuitResult(
          topology: topology,
          sourceVoltageV: voltageV,
          r1Ohm: r1Ohm,
          r2Ohm: r2Ohm,
          capacitanceUf: capacitanceUf,
          timeMs: timeMs,
          equivalentResistanceOhm: r1Ohm,
          totalCurrentA: i,
          branch1CurrentA: i,
          branch2CurrentA: 0.0,
          vR1: vr,
          vR2: 0.0,
          capacitorVoltageV: vc,
          totalPowerW: voltageV * i,
          tauSeconds: tauS,
          tauMs: tauMs,
          storedEnergyMj: energyMj,
        );
    }
  }
}

// ── 3. Chemistry Acid-Base Titration & Le Chatelier Equilibrium Lab ─────────

/// Active mode of [EduChemistryLabSpec].
enum EduChemistryMode {
  titration,
  equilibrium;

  static EduChemistryMode? tryParse(Object? raw) {
    return switch (_str(raw)?.toLowerCase()) {
      'titration' || 'acid_base' || 'ph_titration' => EduChemistryMode.titration,
      'equilibrium' || 'le_chatelier' || 'lechatelier' || 'shift' => EduChemistryMode.equilibrium,
      _ => null,
    };
  }

  String get label => switch (this) {
    EduChemistryMode.titration => '酸碱滴定',
    EduChemistryMode.equilibrium => '勒夏特列平衡',
  };
}

/// Analyte acid strength for titration curves.
enum EduAcidStrength {
  strong,
  weak;

  static EduAcidStrength parse(Object? raw) => tryParse(raw) ?? EduAcidStrength.weak;

  static EduAcidStrength? tryParse(Object? raw) {
    return switch (_str(raw)?.toLowerCase()) {
      'strong' || 'hcl' || 'strong_acid' => EduAcidStrength.strong,
      'weak' || 'ch3cooh' || 'ch₃cooh' || 'weak_acid' => EduAcidStrength.weak,
      _ => null,
    };
  }

  String get label => switch (this) {
    EduAcidStrength.strong => '强酸 HCl',
    EduAcidStrength.weak => '弱酸 CH₃COOH',
  };
}

/// Equilibrium shift direction predicted by comparing $Q$ against $K(T)$.
enum EduEquilibriumShift {
  forward,
  reverse,
  balanced;

  String get label => switch (this) {
    EduEquilibriumShift.forward => '正向移动 →',
    EduEquilibriumShift.reverse => '← 逆向移动',
    EduEquilibriumShift.balanced => '动态平衡 ⇌',
  };
}

/// Exact pH titration state at added strong-base volume [titrantVolumeMl].
final class EduTitrationState {
  const EduTitrationState({
    required this.titrantVolumeMl,
    required this.pH,
    required this.equivalenceVolumeMl,
    required this.equivalencePh,
    required this.halfEquivalenceVolumeMl,
    required this.pKa,
    required this.zoneLabel,
    required this.phenolphthaleinState,
    required this.methylOrangeState,
  });

  final double titrantVolumeMl;
  final double pH;
  final double equivalenceVolumeMl;
  final double equivalencePh;
  final double halfEquivalenceVolumeMl;
  final double? pKa;
  final String zoneLabel;
  final String phenolphthaleinState;
  final String methylOrangeState;
}

/// Exact van 't Hoff & Le Chatelier equilibrium shift snapshot.
final class EduEquilibriumState {
  const EduEquilibriumState({
    required this.reactionEquation,
    required this.deltaHKj,
    required this.deltaGasMoles,
    required this.temperatureK,
    required this.pressureAtm,
    required this.reactantFactor,
    required this.kAtT,
    required this.reactionQuotientQ,
    required this.log10QOverK,
    required this.shift,
    required this.explanation,
  });

  final String reactionEquation;
  final double deltaHKj;
  final int deltaGasMoles;
  final double temperatureK;
  final double pressureAtm;
  final double reactantFactor;
  final double kAtT;
  final double reactionQuotientQ;
  final double log10QOverK;
  final EduEquilibriumShift shift;
  final String explanation;
}

/// Specification for the Chemistry Titration & Le Chatelier Equilibrium Lab.
final class EduChemistryLabSpec extends EduStemV3LabSpec {
  EduChemistryLabSpec({
    this.mode = EduChemistryMode.titration,
    this.acidStrength = EduAcidStrength.weak,
    double acidVolumeMl = 25.0,
    double acidMolarity = 0.10,
    double baseMolarity = 0.10,
    double acidKa = 1.8e-5,
    double titrantVolumeMl = 12.5,
    double maxTitrantMl = 50.0,
    this.reactionEquation = 'N₂(g) + 3H₂(g) ⇌ 2NH₃(g)',
    int coeffA = 1,
    int coeffB = 3,
    int coeffC = 2,
    int coeffD = 0,
    double deltaHKj = -92.4,
    double referenceTempK = 298.0,
    double referenceK = 1.0,
    double temperatureK = 298.0,
    double pressureAtm = 1.0,
    double reactantFactor = 1.0,
    super.label,
  }) : acidVolumeMl = acidVolumeMl.clamp(5.0, 100.0),
       acidMolarity = acidMolarity.clamp(0.01, 1.0),
       baseMolarity = baseMolarity.clamp(0.01, 1.0),
       acidKa = acidKa.clamp(1e-10, 1.0),
       maxTitrantMl = maxTitrantMl.clamp(20.0, 100.0),
       titrantVolumeMl = titrantVolumeMl.clamp(0.0, maxTitrantMl.clamp(20.0, 100.0)),
       coeffA = coeffA.clamp(1, 6),
       coeffB = coeffB.clamp(0, 6),
       coeffC = coeffC.clamp(1, 6),
       coeffD = coeffD.clamp(0, 6),
       deltaHKj = deltaHKj.clamp(-300.0, 300.0),
       referenceTempK = referenceTempK.clamp(200.0, 800.0),
       referenceK = referenceK.clamp(1e-6, 1e6),
       temperatureK = temperatureK.clamp(200.0, 800.0),
       pressureAtm = pressureAtm.clamp(0.1, 10.0),
       reactantFactor = reactantFactor.clamp(0.1, 5.0);

  final EduChemistryMode mode;
  final EduAcidStrength acidStrength;
  final double acidVolumeMl;
  final double acidMolarity;
  final double baseMolarity;
  final double acidKa;
  final double titrantVolumeMl;
  final double maxTitrantMl;

  final String reactionEquation;
  final int coeffA;
  final int coeffB;
  final int coeffC;
  final int coeffD;
  final double deltaHKj;
  final double referenceTempK;
  final double referenceK;
  final double temperatureK;
  final double pressureAtm;
  final double reactantFactor;

  @override
  String get labType => 'chemistry';

  double get equivalenceVolumeMl => (acidMolarity * acidVolumeMl) / baseMolarity;

  int get deltaGasMoles => (coeffC + coeffD) - (coeffA + coeffB);

  EduTitrationState solveTitration({double? atVolumeMl}) => EduChemistrySolver.solveTitration(
    this,
    titrantVolumeMl: atVolumeMl ?? titrantVolumeMl,
  );

  EduEquilibriumState solveEquilibrium() => EduChemistrySolver.solveEquilibrium(this);

  EduChemistryLabSpec copyWith({
    EduChemistryMode? mode,
    EduAcidStrength? acidStrength,
    double? acidVolumeMl,
    double? acidMolarity,
    double? baseMolarity,
    double? acidKa,
    double? titrantVolumeMl,
    double? maxTitrantMl,
    String? reactionEquation,
    int? coeffA,
    int? coeffB,
    int? coeffC,
    int? coeffD,
    double? deltaHKj,
    double? referenceTempK,
    double? referenceK,
    double? temperatureK,
    double? pressureAtm,
    double? reactantFactor,
    String? label,
  }) => EduChemistryLabSpec(
    mode: mode ?? this.mode,
    acidStrength: acidStrength ?? this.acidStrength,
    acidVolumeMl: acidVolumeMl ?? this.acidVolumeMl,
    acidMolarity: acidMolarity ?? this.acidMolarity,
    baseMolarity: baseMolarity ?? this.baseMolarity,
    acidKa: acidKa ?? this.acidKa,
    titrantVolumeMl: titrantVolumeMl ?? this.titrantVolumeMl,
    maxTitrantMl: maxTitrantMl ?? this.maxTitrantMl,
    reactionEquation: reactionEquation ?? this.reactionEquation,
    coeffA: coeffA ?? this.coeffA,
    coeffB: coeffB ?? this.coeffB,
    coeffC: coeffC ?? this.coeffC,
    coeffD: coeffD ?? this.coeffD,
    deltaHKj: deltaHKj ?? this.deltaHKj,
    referenceTempK: referenceTempK ?? this.referenceTempK,
    referenceK: referenceK ?? this.referenceK,
    temperatureK: temperatureK ?? this.temperatureK,
    pressureAtm: pressureAtm ?? this.pressureAtm,
    reactantFactor: reactantFactor ?? this.reactantFactor,
    label: label ?? this.label,
  );

  static EduChemistryLabSpec? tryParse(Map<String, Object?> map) {
    final rawType = _str(map['type'])?.toLowerCase();
    const accepted = {
      'chemistry',
      'titration',
      'acid_base',
      'ph_titration',
      'equilibrium',
      'le_chatelier',
    };
    if (rawType == null || !accepted.contains(rawType)) return null;

    final mode = _option(
      map,
      const ['mode'],
      EduChemistryMode.tryParse,
      implied: EduChemistryMode.tryParse(rawType),
      fallback: EduChemistryMode.titration,
    );
    final strength = _option(
      map,
      const ['acidStrength', 'acid'],
      EduAcidStrength.tryParse,
      fallback: EduAcidStrength.weak,
    );
    final equation = _option(map, const ['reactionEquation', 'equation'], _str, fallback: 'N₂(g) + 3H₂(g) ⇌ 2NH₃(g)');
    if (mode == null || strength == null || equation == null) return null;

    final inputs = _LabNumbers(map);
    final volume = inputs.number(const ['titrantVolumeMl', 'vb'], 12.5);
    final spec = EduChemistryLabSpec(
      mode: mode,
      acidStrength: strength,
      acidVolumeMl: inputs.number(const ['acidVolumeMl', 'va'], 25.0),
      acidMolarity: inputs.number(const ['acidMolarity', 'ca'], 0.10),
      baseMolarity: inputs.number(const ['baseMolarity', 'cb'], 0.10),
      acidKa: inputs.number(const ['acidKa', 'ka'], 1.8e-5),
      titrantVolumeMl: volume,
      maxTitrantMl: inputs.number(const ['maxTitrantMl'], math.max(50.0, volume)),
      reactionEquation: equation,
      coeffA: inputs.integer(const ['coeffA', 'a'], 1),
      coeffB: inputs.integer(const ['coeffB', 'b'], 3),
      coeffC: inputs.integer(const ['coeffC', 'c'], 2),
      coeffD: inputs.integer(const ['coeffD', 'd'], 0),
      deltaHKj: inputs.number(const ['deltaHKj', 'deltaH'], -92.4),
      referenceTempK: inputs.number(const ['referenceTempK', 'tRef'], 298.0),
      referenceK: inputs.number(const ['referenceK', 'kRef'], 1.0),
      temperatureK: inputs.number(const ['temperatureK', 'temperature', 'tempK'], 298.0),
      pressureAtm: inputs.number(const ['pressureAtm', 'pressure'], 1.0),
      reactantFactor: inputs.number(const ['reactantFactor', 'concentrationFactor'], 1.0),
      label: _str(map['label']),
    );
    return inputs.preservedBy(spec) ? spec : null;
  }

  @override
  Map<String, Object?> toJson() => {
    'type': labType,
    'mode': mode.name,
    'acidStrength': acidStrength.name,
    'acidVolumeMl': acidVolumeMl,
    'acidMolarity': acidMolarity,
    'baseMolarity': baseMolarity,
    'acidKa': acidKa,
    'titrantVolumeMl': titrantVolumeMl,
    'maxTitrantMl': maxTitrantMl,
    'reactionEquation': reactionEquation,
    'coeffA': coeffA,
    'coeffB': coeffB,
    'coeffC': coeffC,
    'coeffD': coeffD,
    'deltaHKj': deltaHKj,
    'referenceTempK': referenceTempK,
    'referenceK': referenceK,
    'temperatureK': temperatureK,
    'pressureAtm': pressureAtm,
    'reactantFactor': reactantFactor,
    if (label != null) 'label': label,
  };

  @override
  bool operator ==(Object other) =>
      other is EduChemistryLabSpec &&
      other.mode == mode &&
      other.acidStrength == acidStrength &&
      other.acidVolumeMl == acidVolumeMl &&
      other.acidMolarity == acidMolarity &&
      other.baseMolarity == baseMolarity &&
      other.acidKa == acidKa &&
      other.titrantVolumeMl == titrantVolumeMl &&
      other.maxTitrantMl == maxTitrantMl &&
      other.reactionEquation == reactionEquation &&
      other.coeffA == coeffA &&
      other.coeffB == coeffB &&
      other.coeffC == coeffC &&
      other.coeffD == coeffD &&
      other.deltaHKj == deltaHKj &&
      other.referenceTempK == referenceTempK &&
      other.referenceK == referenceK &&
      other.temperatureK == temperatureK &&
      other.pressureAtm == pressureAtm &&
      other.reactantFactor == reactantFactor &&
      other.label == label;

  @override
  int get hashCode => Object.hash(
    mode,
    acidStrength,
    acidVolumeMl,
    acidMolarity,
    baseMolarity,
    acidKa,
    titrantVolumeMl,
    maxTitrantMl,
    reactionEquation,
    coeffA,
    coeffB,
    coeffC,
    coeffD,
    deltaHKj,
    referenceTempK,
    referenceK,
    temperatureK,
    pressureAtm,
    reactantFactor,
    label,
  );
}

/// Exact charge-balance titration and van 't Hoff equilibrium solvers.
abstract final class EduChemistrySolver {
  static const double kw = 1.0e-14;
  static const double gasConstantR = 8.314462618;

  /// Computes exact pH of a strong acid or weak monoprotic acid titrated with strong base.
  static double computePh({
    required EduAcidStrength acidStrength,
    required double acidVolumeMl,
    required double acidMolarity,
    required double baseMolarity,
    required double titrantVolumeMl,
    double acidKa = 1.8e-5,
  }) {
    final vb = math.max(0.0, titrantVolumeMl);
    final vTot = acidVolumeMl + vb;
    final cA = (acidMolarity * acidVolumeMl) / vTot;
    final cB = (baseMolarity * vb) / vTot;

    if (acidStrength == EduAcidStrength.strong) {
      final delta = cA - cB;
      if (delta.abs() < 1e-14) return 7.0;
      if (delta > 0) {
        final h = 0.5 * (delta + math.sqrt(delta * delta + 4.0 * kw));
        return (-_log10(h)).clamp(0.0, 14.0);
      } else {
        final excessBase = -delta;
        final oh = 0.5 * (excessBase + math.sqrt(excessBase * excessBase + 4.0 * kw));
        return (14.0 + _log10(oh)).clamp(0.0, 14.0);
      }
    }

    // Weak monoprotic acid + strong base exact charge balance:
    // g(pH) = [H+] + cB - Kw/[H+] - cA * Ka / ([H+] + Ka) = 0.
    // g(pH) is strictly monotonically decreasing in pH -> bisection finds the unique root.
    var lo = -0.5;
    var hi = 14.5;
    for (var i = 0; i < 72; i++) {
      final mid = 0.5 * (lo + hi);
      final h = math.pow(10.0, -mid).toDouble();
      final g = h + cB - (kw / h) - (cA * acidKa) / (h + acidKa);
      if (g > 0) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return (0.5 * (lo + hi)).clamp(0.0, 14.0);
  }

  /// Solves the complete titration state at [titrantVolumeMl].
  static EduTitrationState solveTitration(EduChemistryLabSpec spec, {double? titrantVolumeMl}) {
    final vb = (titrantVolumeMl ?? spec.titrantVolumeMl).clamp(0.0, spec.maxTitrantMl);
    final vEq = spec.equivalenceVolumeMl;
    final vHalf = 0.5 * vEq;
    final pH = computePh(
      acidStrength: spec.acidStrength,
      acidVolumeMl: spec.acidVolumeMl,
      acidMolarity: spec.acidMolarity,
      baseMolarity: spec.baseMolarity,
      titrantVolumeMl: vb,
      acidKa: spec.acidKa,
    );
    final eqPh = computePh(
      acidStrength: spec.acidStrength,
      acidVolumeMl: spec.acidVolumeMl,
      acidMolarity: spec.acidMolarity,
      baseMolarity: spec.baseMolarity,
      titrantVolumeMl: vEq,
      acidKa: spec.acidKa,
    );
    final pKa = spec.acidStrength == EduAcidStrength.weak ? -_log10(spec.acidKa) : null;

    final String zone;
    if (vb < 0.05) {
      zone = '初始酸液';
    } else if ((vb - vEq).abs() <= math.max(0.35, vEq * 0.02)) {
      zone = '滴定突跃 · 当量点';
    } else if (vb < vEq) {
      if (spec.acidStrength == EduAcidStrength.weak && (vb - vHalf).abs() <= math.max(1.5, vEq * 0.12)) {
        zone = '缓冲中心 (pH ≈ pKa)';
      } else if (spec.acidStrength == EduAcidStrength.weak) {
        zone = '弱酸缓冲区间';
      } else {
        zone = '酸液过量区';
      }
    } else {
      zone = '强碱过量区';
    }

    final phen = pH < 8.2
        ? '无色'
        : pH <= 10.0
        ? '浅粉过渡'
        : '玫红色';
    final methyl = pH < 3.1
        ? '红色'
        : pH <= 4.4
        ? '橙色过渡'
        : '黄色';

    return EduTitrationState(
      titrantVolumeMl: vb,
      pH: pH,
      equivalenceVolumeMl: vEq,
      equivalencePh: eqPh,
      halfEquivalenceVolumeMl: vHalf,
      pKa: pKa,
      zoneLabel: zone,
      phenolphthaleinState: phen,
      methylOrangeState: methyl,
    );
  }

  /// Evaluates $K(T)$ via the van 't Hoff equation and reaction quotient $Q$ after
  /// temperature, pressure, and reactant concentration perturbations.
  static EduEquilibriumState solveEquilibrium(EduChemistryLabSpec spec) {
    final exponent = (-(spec.deltaHKj * 1000.0) / gasConstantR) *
        ((1.0 / spec.temperatureK) - (1.0 / spec.referenceTempK));
    final kAtT = spec.referenceK * math.exp(exponent.clamp(-40.0, 40.0));

    final reactantSum = spec.coeffA + spec.coeffB;
    final deltaN = spec.deltaGasMoles;
    // Starting from equilibrium Q_0 = referenceK:
    // Pressure P scales every gaseous species by P -> factor P^(Delta n).
    // Reactant multiplier alpha scales reactants by alpha -> factor alpha^(-(a+b)).
    final q = spec.referenceK *
        math.pow(spec.pressureAtm, deltaN).toDouble() *
        math.pow(spec.reactantFactor, -reactantSum).toDouble();

    final safeQ = math.max(q, 1e-30);
    final safeK = math.max(kAtT, 1e-30);
    final lnRatio = math.log(safeQ / safeK);
    final log10Ratio = lnRatio / math.ln10;

    final EduEquilibriumShift shift;
    if (lnRatio.abs() < 1e-4) {
      shift = EduEquilibriumShift.balanced;
    } else if (safeQ < safeK) {
      shift = EduEquilibriumShift.forward;
    } else {
      shift = EduEquilibriumShift.reverse;
    }

    final reasons = <String>[];
    if ((spec.temperatureK - spec.referenceTempK).abs() > 0.5) {
      final heated = spec.temperatureK > spec.referenceTempK;
      final endo = spec.deltaHKj > 0;
      reasons.add(
        heated
            ? (endo ? '升温利好吸热正反应（K增大）' : '升温抑制放热正反应（K减小）')
            : (endo ? '降温抑制吸热正反应（K减小）' : '降温利好放热正反应（K增大）'),
      );
    }
    if ((spec.pressureAtm - 1.0).abs() > 0.02 && deltaN != 0) {
      final higherP = spec.pressureAtm > 1.0;
      final favorsForward = (higherP && deltaN < 0) || (!higherP && deltaN > 0);
      reasons.add(
        higherP
            ? (favorsForward ? '加压向气体分子数减少方向（正向）移动' : '加压向气体分子数减少方向（逆向）移动')
            : (favorsForward ? '减压向气体分子数增多方向（正向）移动' : '减压向气体分子数增多方向（逆向）移动'),
      );
    }
    if ((spec.reactantFactor - 1.0).abs() > 0.02) {
      reasons.add(spec.reactantFactor > 1.0 ? '增大反应物浓度使 Q 减小，推动正向移动' : '降低反应物浓度使 Q 增大，引发逆向移动');
    }

    final explanation = reasons.isEmpty
        ? '当前处于参考平衡态：Q = K(T)，正逆反应速率相等。'
        : '${reasons.join('；')}。综合判据：${shift == EduEquilibriumShift.balanced ? 'Q = K' : (shift == EduEquilibriumShift.forward ? 'Q < K → 正向移动' : 'Q > K → 逆向移动')}。';

    return EduEquilibriumState(
      reactionEquation: spec.reactionEquation,
      deltaHKj: spec.deltaHKj,
      deltaGasMoles: deltaN,
      temperatureK: spec.temperatureK,
      pressureAtm: spec.pressureAtm,
      reactantFactor: spec.reactantFactor,
      kAtT: kAtT,
      reactionQuotientQ: q,
      log10QOverK: log10Ratio,
      shift: shift,
      explanation: explanation,
    );
  }
}

// ── 4. Dynamic Geometry Lab (Mini-GeoGebra) ─────────────────────────────────

/// Pure-Dart 2D Euclidean point in world coordinates.
final class EduGeoPoint {
  const EduGeoPoint(this.x, this.y);

  final double x;
  final double y;

  double distanceTo(EduGeoPoint other) {
    final dx = x - other.x;
    final dy = y - other.y;
    return math.sqrt(dx * dx + dy * dy);
  }

  EduGeoPoint operator +(EduGeoPoint other) => EduGeoPoint(x + other.x, y + other.y);
  EduGeoPoint operator -(EduGeoPoint other) => EduGeoPoint(x - other.x, y - other.y);
  EduGeoPoint operator *(double scalar) => EduGeoPoint(x * scalar, y * scalar);

  double dot(EduGeoPoint other) => x * other.x + y * other.y;

  Map<String, Object?> toJson() => {'x': x, 'y': y};

  static EduGeoPoint? tryParse(Object? raw) {
    if (raw is Map) {
      final x = _num(raw['x']);
      final y = _num(raw['y']);
      if (x != null && y != null) return EduGeoPoint(x, y);
    } else if (raw is List && raw.length == 2) {
      final x = _num(raw[0]);
      final y = _num(raw[1]);
      if (x != null && y != null) return EduGeoPoint(x, y);
    }
    return null;
  }

  @override
  bool operator ==(Object other) => other is EduGeoPoint && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() => '(${x.toStringAsFixed(2)}, ${y.toStringAsFixed(2)})';
}

/// Complete triangle geometry analysis including Euler line invariants.
final class EduTriangleMetrics {
  const EduTriangleMetrics({
    required this.a,
    required this.b,
    required this.c,
    required this.sideA,
    required this.sideB,
    required this.sideC,
    required this.perimeter,
    required this.area,
    required this.heronArea,
    required this.angleADeg,
    required this.angleBDeg,
    required this.angleCDeg,
    required this.angleSumDeg,
    required this.isDegenerate,
    required this.isEquilateral,
    required this.classification,
    required this.centroid,
    required this.circumcenter,
    required this.circumradius,
    required this.orthocenter,
    required this.eulerIdentityError,
    required this.ogDistance,
    required this.ghDistance,
    required this.altitudeFootA,
    required this.altitudeFootB,
    required this.altitudeFootC,
  });

  final EduGeoPoint a;
  final EduGeoPoint b;
  final EduGeoPoint c;

  /// Opposite side lengths: `sideA = |BC|`, `sideB = |CA|`, `sideC = |AB|`.
  final double sideA;
  final double sideB;
  final double sideC;
  final double perimeter;
  final double area;
  final double heronArea;

  final double angleADeg;
  final double angleBDeg;
  final double angleCDeg;
  final double angleSumDeg;

  final bool isDegenerate;
  final bool isEquilateral;
  final String classification;

  /// Centroid $G = (A + B + C) / 3$.
  final EduGeoPoint centroid;

  /// Circumcenter $O$ (null if triangle is degenerate).
  final EduGeoPoint? circumcenter;
  final double circumradius;

  /// Orthocenter $H = A + B + C - 2O$ (null if triangle is degenerate).
  final EduGeoPoint? orthocenter;

  /// Distance $|G - (2O + H)/3|$, verifying exact Euler-line collinearity & 1:2 ratio.
  final double eulerIdentityError;
  final double ogDistance;
  final double ghDistance;

  /// Feet of altitudes dropped from A, B, C onto lines BC, CA, AB respectively.
  final EduGeoPoint? altitudeFootA;
  final EduGeoPoint? altitudeFootB;
  final EduGeoPoint? altitudeFootC;
}

/// Specification for the Dynamic Geometry Interactive Lab.
final class EduGeometryLabSpec extends EduStemV3LabSpec {
  const EduGeometryLabSpec({
    this.a = const EduGeoPoint(-3.0, -2.0),
    this.b = const EduGeoPoint(4.0, -2.0),
    this.c = const EduGeoPoint(1.2, 3.2),
    this.showCircumcircle = true,
    this.showOrthocenter = true,
    this.showEulerLine = true,
    this.showAltitudes = false,
    this.xMin = -6.0,
    this.xMax = 6.0,
    this.yMin = -5.0,
    this.yMax = 5.0,
    super.label,
  });

  final EduGeoPoint a;
  final EduGeoPoint b;
  final EduGeoPoint c;
  final bool showCircumcircle;
  final bool showOrthocenter;
  final bool showEulerLine;
  final bool showAltitudes;
  final double xMin;
  final double xMax;
  final double yMin;
  final double yMax;

  @override
  String get labType => 'geometry';

  EduTriangleMetrics analyze() => EduGeometrySolver.analyze(a, b, c);

  EduGeometryLabSpec copyWith({
    EduGeoPoint? a,
    EduGeoPoint? b,
    EduGeoPoint? c,
    bool? showCircumcircle,
    bool? showOrthocenter,
    bool? showEulerLine,
    bool? showAltitudes,
    double? xMin,
    double? xMax,
    double? yMin,
    double? yMax,
    String? label,
  }) => EduGeometryLabSpec(
    a: a ?? this.a,
    b: b ?? this.b,
    c: c ?? this.c,
    showCircumcircle: showCircumcircle ?? this.showCircumcircle,
    showOrthocenter: showOrthocenter ?? this.showOrthocenter,
    showEulerLine: showEulerLine ?? this.showEulerLine,
    showAltitudes: showAltitudes ?? this.showAltitudes,
    xMin: xMin ?? this.xMin,
    xMax: xMax ?? this.xMax,
    yMin: yMin ?? this.yMin,
    yMax: yMax ?? this.yMax,
    label: label ?? this.label,
  );

  static EduGeometryLabSpec? tryParse(Map<String, Object?> map) {
    final rawType = _str(map['type'])?.toLowerCase();
    const accepted = {
      'geometry',
      'dynamic_geometry',
      'triangle',
      'euler_line',
      'geogebra',
    };
    if (rawType == null || !accepted.contains(rawType)) return null;

    if (map.containsKey('shape') && _str(map['shape'])?.toLowerCase() != 'triangle') return null;
    if (map.containsKey('d') || map.containsKey('D')) return null;
    final named = const ['a', 'A', 'b', 'B', 'c', 'C'].where(map.containsKey);
    if (named.isNotEmpty && named.length != 3) return null;
    final sources = [
      if (named.isNotEmpty) [map['a'] ?? map['A'], map['b'] ?? map['B'], map['c'] ?? map['C']],
      if (map.containsKey('vertices')) map['vertices'],
      if (map.containsKey('points')) map['points'],
    ];
    if (sources.length > 1) return null;
    const preset = EduGeometryLabSpec();
    var (a, b, c) = (preset.a, preset.b, preset.c);
    if (sources.isNotEmpty) {
      final vertices = sources.single;
      if (vertices is! List || vertices.length != 3) return null;
      final points = vertices.map(EduGeoPoint.tryParse).whereType<EduGeoPoint>().toList();
      if (points.length != 3) return null;
      [a, b, c] = points;
      final metrics = EduGeometrySolver.analyze(a, b, c);
      if (metrics.isDegenerate || !metrics.area.isFinite || !metrics.circumradius.isFinite) return null;
    }

    (double, double)? bounds(String axis, double halfSpan, List<double> coordinates) {
      final lower = _num(map['${axis}Min']);
      final upper = _num(map['${axis}Max']);
      if ((map.containsKey('${axis}Min') && lower == null) || (map.containsKey('${axis}Max') && upper == null)) {
        return null;
      }
      if (lower != null && upper != null && lower >= upper) return null;
      final low = coordinates.reduce(math.min);
      final high = coordinates.reduce(math.max);
      // Keep familiar axes when they fit. Translate distant triangles instead
      // of zooming out to include the origin and shrinking the drag targets.
      final fits = low >= -halfSpan + 0.3 && high <= halfSpan - 0.3;
      final center = fits ? 0.0 : low + (high - low) / 2;
      final radius = fits ? halfSpan : math.max(halfSpan, (high - low) * 0.625);
      var min = lower ?? center - radius;
      var max = upper ?? center + radius;
      if (lower == null && upper != null) min = math.min(min, upper - 2 * radius);
      if (upper == null && lower != null) max = math.max(max, lower + 2 * radius);
      // Finite endpoints can overflow on subtraction, or round to the same double.
      if (max <= min || !(max - min).isFinite) return (center - radius, center + radius);
      return (min, max);
    }

    final x = bounds('x', 6.0, [a.x, b.x, c.x]);
    final y = bounds('y', 5.0, [a.y, b.y, c.y]);
    if (x == null || y == null) return null;
    final circle = _option(map, const ['showCircumcircle'], _bool, fallback: preset.showCircumcircle);
    final ortho = _option(map, const ['showOrthocenter'], _bool, fallback: preset.showOrthocenter);
    final euler = _option(map, const ['showEulerLine'], _bool, fallback: preset.showEulerLine);
    final altitudes = _option(map, const ['showAltitudes'], _bool, fallback: preset.showAltitudes);
    if (circle == null || ortho == null || euler == null || altitudes == null) return null;

    return EduGeometryLabSpec(
      a: a,
      b: b,
      c: c,
      showCircumcircle: circle,
      showOrthocenter: ortho,
      showEulerLine: euler,
      showAltitudes: altitudes,
      xMin: x.$1,
      xMax: x.$2,
      yMin: y.$1,
      yMax: y.$2,
      label: _str(map['label']),
    );
  }

  @override
  Map<String, Object?> toJson() => {
    'type': labType,
    'a': a.toJson(),
    'b': b.toJson(),
    'c': c.toJson(),
    'showCircumcircle': showCircumcircle,
    'showOrthocenter': showOrthocenter,
    'showEulerLine': showEulerLine,
    'showAltitudes': showAltitudes,
    'xMin': xMin,
    'xMax': xMax,
    'yMin': yMin,
    'yMax': yMax,
    if (label != null) 'label': label,
  };

  @override
  bool operator ==(Object other) =>
      other is EduGeometryLabSpec &&
      other.a == a &&
      other.b == b &&
      other.c == c &&
      other.showCircumcircle == showCircumcircle &&
      other.showOrthocenter == showOrthocenter &&
      other.showEulerLine == showEulerLine &&
      other.showAltitudes == showAltitudes &&
      other.xMin == xMin &&
      other.xMax == xMax &&
      other.yMin == yMin &&
      other.yMax == yMax &&
      other.label == label;

  @override
  int get hashCode => Object.hash(
    a,
    b,
    c,
    showCircumcircle,
    showOrthocenter,
    showEulerLine,
    showAltitudes,
    xMin,
    xMax,
    yMin,
    yMax,
    label,
  );
}

/// Exact Euclidean triangle & Euler-line analyzer.
abstract final class EduGeometrySolver {
  static EduTriangleMetrics analyze(EduGeoPoint a, EduGeoPoint b, EduGeoPoint c) {
    final sideA = b.distanceTo(c);
    final sideB = c.distanceTo(a);
    final sideC = a.distanceTo(b);
    final perimeter = sideA + sideB + sideC;

    final twiceSignedArea = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
    final area = 0.5 * twiceSignedArea.abs();
    final s = 0.5 * perimeter;
    final heronArea = math.sqrt(math.max(0.0, s * (s - sideA) * (s - sideB) * (s - sideC)));

    final centroid = EduGeoPoint((a.x + b.x + c.x) / 3.0, (a.y + b.y + c.y) / 3.0);
    final isDegenerate = area < 1e-6 || sideA < 1e-6 || sideB < 1e-6 || sideC < 1e-6;

    if (isDegenerate) {
      return EduTriangleMetrics(
        a: a,
        b: b,
        c: c,
        sideA: sideA,
        sideB: sideB,
        sideC: sideC,
        perimeter: perimeter,
        area: 0.0,
        heronArea: 0.0,
        angleADeg: 0.0,
        angleBDeg: 0.0,
        angleCDeg: 0.0,
        angleSumDeg: 0.0,
        isDegenerate: true,
        isEquilateral: false,
        classification: '三点共线（退化）',
        centroid: centroid,
        circumcenter: null,
        circumradius: double.nan,
        orthocenter: null,
        eulerIdentityError: double.nan,
        ogDistance: 0.0,
        ghDistance: 0.0,
        altitudeFootA: null,
        altitudeFootB: null,
        altitudeFootC: null,
      );
    }

    final cosA = ((sideB * sideB + sideC * sideC - sideA * sideA) / (2.0 * sideB * sideC)).clamp(-1.0, 1.0);
    final cosB = ((sideA * sideA + sideC * sideC - sideB * sideB) / (2.0 * sideA * sideC)).clamp(-1.0, 1.0);
    final cosC = ((sideA * sideA + sideB * sideB - sideC * sideC) / (2.0 * sideA * sideB)).clamp(-1.0, 1.0);

    const toDeg = 180.0 / math.pi;
    final angleA = math.acos(cosA) * toDeg;
    final angleB = math.acos(cosB) * toDeg;
    final angleC = math.acos(cosC) * toDeg;
    final angleSum = angleA + angleB + angleC;

    final maxAngle = math.max(angleA, math.max(angleB, angleC));
    final String classification;
    if ((maxAngle - 90.0).abs() < 0.35) {
      classification = '直角三角形';
    } else if (maxAngle > 90.0) {
      classification = '钝角三角形';
    } else {
      classification = '锐角三角形';
    }

    final d = 2.0 * (a.x * (b.y - c.y) + b.x * (c.y - a.y) + c.x * (a.y - b.y));
    final a2 = a.x * a.x + a.y * a.y;
    final b2 = b.x * b.x + b.y * b.y;
    final c2 = c.x * c.x + c.y * c.y;
    final ox = (a2 * (b.y - c.y) + b2 * (c.y - a.y) + c2 * (a.y - b.y)) / d;
    final oy = (a2 * (c.x - b.x) + b2 * (a.x - c.x) + c2 * (b.x - a.x)) / d;
    final circumcenter = EduGeoPoint(ox, oy);
    final circumradius = circumcenter.distanceTo(a);

    // Vector identity: H = A + B + C - 2O  <=>  G = (2O + H) / 3.
    final orthocenter = EduGeoPoint(a.x + b.x + c.x - 2.0 * ox, a.y + b.y + c.y - 2.0 * oy);
    final expectedG = EduGeoPoint((2.0 * ox + orthocenter.x) / 3.0, (2.0 * oy + orthocenter.y) / 3.0);
    final eulerError = centroid.distanceTo(expectedG);
    final ogDist = circumcenter.distanceTo(centroid);
    final ghDist = centroid.distanceTo(orthocenter);
    final isEquilateral = circumcenter.distanceTo(orthocenter) < 1e-3;

    return EduTriangleMetrics(
      a: a,
      b: b,
      c: c,
      sideA: sideA,
      sideB: sideB,
      sideC: sideC,
      perimeter: perimeter,
      area: area,
      heronArea: heronArea,
      angleADeg: angleA,
      angleBDeg: angleB,
      angleCDeg: angleC,
      angleSumDeg: angleSum,
      isDegenerate: false,
      isEquilateral: isEquilateral,
      classification: isEquilateral ? '等边三角形' : classification,
      centroid: centroid,
      circumcenter: circumcenter,
      circumradius: circumradius,
      orthocenter: orthocenter,
      eulerIdentityError: eulerError,
      ogDistance: ogDist,
      ghDistance: ghDist,
      altitudeFootA: _projectPointOntoLine(a, b, c),
      altitudeFootB: _projectPointOntoLine(b, c, a),
      altitudeFootC: _projectPointOntoLine(c, a, b),
    );
  }

  static EduGeoPoint _projectPointOntoLine(EduGeoPoint p, EduGeoPoint lineStart, EduGeoPoint lineEnd) {
    final ab = lineEnd - lineStart;
    final len2 = ab.dot(ab);
    if (len2 < 1e-12) return lineStart;
    final t = (p - lineStart).dot(ab) / len2;
    return EduGeoPoint(lineStart.x + ab.x * t, lineStart.y + ab.y * t);
  }
}

// ── Shared Parsing & Math Utilities ─────────────────────────────────────────

// Only omission permits a default. Explicit aliases must agree with each other
// and with the choice implied by a shorthand type such as "binary_search".
T? _option<T extends Object>(
  Map<Object?, Object?> map,
  List<String> keys,
  T? Function(Object?) parse, {
  T? implied,
  T? fallback,
}) {
  var value = implied;
  for (final key in keys) {
    if (!map.containsKey(key)) continue;
    final parsed = parse(map[key]);
    if (parsed == null || (value != null && value != parsed)) return null;
    value = parsed;
  }
  return value ?? fallback;
}

// Constructors clamp interactive edits. At the JSON boundary, only omitted
// fields may take defaults or be clamped. Each alias list starts with the archive key.
final class _LabNumbers {
  _LabNumbers(this.map);

  final Map<String, Object?> map;
  final _explicit = <String, num?>{};

  double number(List<String> keys, double fallback) => _read(keys, _num, fallback);
  int integer(List<String> keys, int fallback) => _read(keys, _int, fallback);

  T _read<T extends num>(List<String> keys, T? Function(Object?) parse, T fallback) {
    if (!keys.any(map.containsKey)) return fallback;
    final value = _option(map, keys, parse, fallback: fallback);
    _explicit[keys.first] = value;
    return value ?? fallback;
  }

  bool preservedBy(EduStemV3LabSpec spec) {
    final fields = spec.toJson();
    return _explicit.entries.every((e) => e.value != null && fields[e.key] == e.value);
  }
}

List<T>? _listOption<T extends Object>(
  Map<String, Object?> map,
  List<String> keys,
  T? Function(Object?) parse,
  List<T> fallback,
) {
  List<T>? value;
  for (final key in keys) {
    if (!map.containsKey(key)) continue;
    final raw = map[key];
    if (raw is! List) return null;
    final items = raw.map(parse).whereType<T>().toList();
    if (items.length != raw.length || (value != null && !_listEq(value, items))) return null;
    value = items;
  }
  return value ?? fallback;
}

double _log10(double v) => math.log(v) / math.ln10;

String? _str(Object? v) {
  if (v is! String) return null;
  final s = v.trim();
  return s.isEmpty ? null : s;
}

double? _num(Object? v) {
  if (v is num && v.isFinite) return v.toDouble();
  if (v is String) {
    final parsed = double.tryParse(v.trim());
    if (parsed != null && parsed.isFinite) return parsed;
  }
  return null;
}

int? _int(Object? v) {
  if (v is int) return v;
  if (v is num && v.isFinite && v == v.toInt()) return v.toInt();
  if (v is String) return int.tryParse(v.trim());
  return null;
}

bool? _bool(Object? v) {
  if (v is bool) return v;
  if (v is String) {
    final s = v.trim().toLowerCase();
    if (s == 'true' || s == '1') return true;
    if (s == 'false' || s == '0') return false;
  }
  return null;
}

bool _listEq<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
