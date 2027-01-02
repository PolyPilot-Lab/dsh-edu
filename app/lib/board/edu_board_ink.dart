// World-space freehand ink engine (variable-width tapered marker/pen, chisel
// highlighter, swept-segment eraser, undo/redo, two-finger pinch cancellation,
// board surface themes, and circle-to-ask lasso hit testing).
// Pure Dart + dart:ui geometry so it runs cleanly in headless unit tests.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show Offset, Path, Rect;

/// Cosine threshold (`~69.5°` turn) below which a vertex is treated as a sharp
/// corner (e.g. digits `4`, `7`, `Z`, `=`) rather than a smooth curve bend.
const double kSharpCornerDotThreshold = 0.35;

/// Maximum outer miter extrusion ratio relative to local stroke half-width.
/// Prevents infinite spikes and bowtie flips on acute corners and 180° hairpins.
const double kDefaultMiterLimit = 2.0;

enum EduBoardTool { pan, bluePen, redPen, highlighter, laser, eraser, lasso }

/// Freehand vs geometry-assisted marker shapes.
enum EduStrokeShape {
  freehand('自由'),
  line('直线'),
  arrow('箭头');

  const EduStrokeShape(this.label);
  final String label;

  EduStrokeShape next() => EduStrokeShape.values[(index + 1) % EduStrokeShape.values.length];
}

/// Physical board surface presets for authentic whiteboard / draft paper / chalkboard feel.
enum EduBoardSurface {
  whiteboard('暖白板'),
  gridPaper('方格纸'),
  chalkboard('黑板');

  const EduBoardSurface(this.label);

  final String label;

  bool get isDarkBoard => this == EduBoardSurface.chalkboard;

  EduBoardSurface next() => EduBoardSurface.values[(index + 1) % EduBoardSurface.values.length];

  static EduBoardSurface parse(Object? raw) => switch (raw) {
    'gridPaper' => EduBoardSurface.gridPaper,
    'chalkboard' => EduBoardSurface.chalkboard,
    _ => EduBoardSurface.whiteboard,
  };
}

/// 3-step marker nib thickness preset.
enum EduInkWeight {
  fine('细', 0.72),
  medium('中', 1.0),
  bold('粗', 1.48);

  const EduInkWeight(this.label, this.factor);

  final String label;
  final double factor;
}

enum EduInkKind {
  blue,
  red,
  highlighter;

  static EduInkKind? parse(Object? raw) => switch (raw) {
    'blue' => EduInkKind.blue,
    'red' => EduInkKind.red,
    'highlighter' => EduInkKind.highlighter,
    _ => null,
  };
}

/// One freehand stroke stored in board world coordinates, with per-point
/// normalized pressure/velocity weights (`0.35..1.45`) for natural marker feel.
final class EduInkStroke {
  final EduInkKind kind;
  final double width;
  final List<Offset> points;
  final List<double> pressures;
  /// Optional hand-drawn arrowhead wings (rendered when [shape] was arrow).
  final List<List<Offset>> extras;
  late Rect bounds;

  // Retain world points for older readers. The origin records which layout
  // the points belong to, including when a stroke is sitting in history.
  ({String id, Offset origin})? _card;
  String? get cardId => _card?.id;

  void _anchorTo(Map<String, Rect> cards) {
    final center = bounds.center;
    for (final MapEntry(:key, :value) in cards.entries) {
      if (!value.contains(center)) continue;
      _card = (id: key, origin: value.topLeft);
      return;
    }
  }

  EduInkStroke atCardOrigin(Offset? origin) {
    final card = _card;
    if (card == null || origin == null || card.origin == origin) return this;
    final delta = origin - card.origin;
    // Geometry caches are keyed by stroke identity. Also leave snapshots
    // taken before the move (including in-flight exports) untouched.
    return EduInkStroke(
      kind: kind,
      width: width,
      points: [for (final p in points) p + delta],
      pressures: pressures,
      extras: [
        for (final wing in extras) [for (final p in wing) p + delta],
      ],
    ).._card = (id: card.id, origin: origin);
  }

  EduInkStroke({
    required this.kind,
    required this.width,
    required List<Offset> points,
    List<double>? pressures,
    List<List<Offset>> extras = const [],
  }) : points = List.of(points),
       pressures = pressures != null && pressures.length == points.length
           ? List.of(pressures)
           : _synthesizePressures(points),
       extras = [for (final e in extras) List.of(e)] {
    _recomputeBounds();
  }

  void addPoint(Offset p, {double pressure = 0.9}) {
    points.add(p);
    pressures.add(pressure.clamp(0.35, 1.45));
    final r = width * 0.85;
    bounds = bounds.expandToInclude(Rect.fromLTRB(p.dx - r, p.dy - r, p.dx + r, p.dy + r));
  }

  void _recomputeBounds() {
    if (points.isEmpty) {
      bounds = Rect.zero;
      return;
    }
    final r = width * 0.85;
    var left = points.first.dx - r;
    var top = points.first.dy - r;
    var right = points.first.dx + r;
    var bottom = points.first.dy + r;
    for (var i = 1; i < points.length; i++) {
      final p = points[i];
      if (p.dx - r < left) left = p.dx - r;
      if (p.dy - r < top) top = p.dy - r;
      if (p.dx + r > right) right = p.dx + r;
      if (p.dy + r > bottom) bottom = p.dy + r;
    }
    for (final wing in extras) {
      for (final p in wing) {
        if (p.dx - r < left) left = p.dx - r;
        if (p.dy - r < top) top = p.dy - r;
        if (p.dx + r > right) right = p.dx + r;
        if (p.dy + r > bottom) bottom = p.dy + r;
      }
    }
    bounds = Rect.fromLTRB(left, top, right, bottom);
  }

  Map<String, Object?> toJson() => {
    if (_card case final card?) 'card': [card.id, card.origin.dx, card.origin.dy],
    'c': kind.name,
    'w': _round1(width),
    'p': [
      for (final p in points) ...[_round1(p.dx), _round1(p.dy)],
    ],
    'pr': [for (final pr in pressures) _round2(pr)],
    if (extras.isNotEmpty)
      'ex': [
        for (final wing in extras)
          [for (final p in wing) ...[_round1(p.dx), _round1(p.dy)]],
      ],
  };

  static EduInkStroke? fromJson(Object? raw, {required int maxPointsAllowed}) {
    if (raw is! Map) return null;
    final kind = EduInkKind.parse(raw['c']);
    final w = raw['w'];
    final p = raw['p'];
    if (kind == null || w is! num || !w.isFinite || w <= 0 || w > EduInkController.maxStrokeWidth) return null;
    if (p is! List || p.length < 2 || p.length.isOdd || p.length > maxPointsAllowed * 2) return null;
    final pts = <Offset>[];
    for (var i = 0; i < p.length; i += 2) {
      final x = p[i];
      final y = p[i + 1];
      if (x is! num || y is! num || !x.isFinite || !y.isFinite || x.abs() > 1e7 || y.abs() > 1e7) {
        return null;
      }
      pts.add(Offset(x.toDouble(), y.toDouble()));
    }
    List<double>? prs;
    final rawPr = raw['pr'];
    if (rawPr is List && rawPr.length == pts.length) {
      final parsed = <double>[];
      var ok = true;
      for (final v in rawPr) {
        if (v is num && v.isFinite) {
          parsed.add(v.toDouble().clamp(0.35, 1.45));
        } else {
          ok = false;
          break;
        }
      }
      if (ok) prs = parsed;
    }
    final extras = <List<Offset>>[];
    final rawEx = raw['ex'];
    if (rawEx is List) {
      for (final wing in rawEx.take(4)) {
        if (wing is! List || wing.length < 4 || wing.length.isOdd || wing.length > 32) continue;
        final wPts = <Offset>[];
        var ok = true;
        for (var i = 0; i < wing.length; i += 2) {
          final x = wing[i];
          final y = wing[i + 1];
          if (x is! num || y is! num || !x.isFinite || !y.isFinite) {
            ok = false;
            break;
          }
          wPts.add(Offset(x.toDouble(), y.toDouble()));
        }
        if (ok && wPts.length >= 2) extras.add(wPts);
      }
    }
    final stroke = EduInkStroke(kind: kind, width: w.toDouble(), points: pts, pressures: prs, extras: extras);
    if (raw['card'] case [String id, num x, num y] when x.abs() <= 1e7 && y.abs() <= 1e7) {
      stroke._card = (id: id, origin: Offset(x.toDouble(), y.toDouble()));
    }
    return stroke;
  }

  /// Backward-compatible velocity-based pressure synthesis for legacy strokes.
  static List<double> _synthesizePressures(List<Offset> pts) {
    if (pts.isEmpty) return const [];
    if (pts.length == 1) return [0.95];
    final out = <double>[0.82];
    var smooth = 0.85;
    for (var i = 1; i < pts.length; i++) {
      final d = (pts[i] - pts[i - 1]).distance;
      final target = (1.18 - (d / 26.0)).clamp(0.55, 1.15);
      smooth = smooth * 0.65 + target * 0.35;
      out.add(smooth);
    }
    return out;
  }
}

/// Manages world-space strokes with bounded memory, 40-step undo/redo,
/// pressure/velocity calligraphy simulation, EMA jitter smoothing, and
/// swept-segment eraser intersection.
class EduInkController {
  EduInkController([Iterable<EduInkStroke> initial = const []]) : _strokes = List.of(initial);

  static const int maxStrokes = 1200;
  static const int maxTotalPoints = 24000;
  static const int maxPointsPerStroke = 2048;
  static const int maxHistory = 40;
  static const double _minZoom = 0.1;
  static const double _highlighterWidth = 16;
  static final double maxStrokeWidth = _round1(_highlighterWidth * EduInkWeight.bold.factor / _minZoom);

  Map<String, Rect> _cards = const {};

  /// Moving cards is not an ink edit. Project history only when restored,
  /// so a size animation never walks the entire undo/redo stack.
  void placeCards(Map<String, Rect> cards) {
    _cards = cards;
    _placeStrokes(_strokes);
  }

  List<EduInkStroke> _placeStrokes(List<EduInkStroke> strokes) {
    for (var i = 0; i < strokes.length; i++) {
      final stroke = strokes[i];
      strokes[i] = stroke.atCardOrigin(_cards[stroke.cardId]?.topLeft);
    }
    return strokes;
  }

  List<EduInkStroke> _strokes;
  final List<List<EduInkStroke>> _past = [];
  final List<List<EduInkStroke>> _future = [];

  void Function(bool commit)? _pendingTap;
  EduInkStroke? _activeStroke;
  List<EduInkStroke>? _eraseSnapshot;
  List<EduInkStroke> _lastErased = const [];
  Offset? _lastErase;
  Offset? _smoothedWorld;
  double _smoothPressure = 0.9;
  double _smoothErasePressure = 0.28;
  int _lastMoveMicros = 0;
  double _eraseBaseRadius = 16;
  double _eraseRadius = 14;
  double _minStepDist = 1.4;
  double _activeZoom = 1.0;
  EduStrokeShape _activeShape = EduStrokeShape.freehand;
  Offset? _straightStart;
  int _activePointLimit = maxPointsPerStroke;

  /// A restoring board must not accept edits until its previous ink is loaded.
  bool inputEnabled = true;

  List<EduInkStroke> get strokes => List.unmodifiable(_strokes);
  EduInkStroke? get activeStroke => _activeStroke;
  bool get hasActive => _activeStroke != null || _eraseSnapshot != null;
  bool get isErasing => _eraseSnapshot != null;
  bool get hasPendingTap => _pendingTap != null;
  bool get canUndo => _past.isNotEmpty || (hasPendingTap && (_activeStroke != null || _strokes.isNotEmpty));
  bool get canRedo => _future.isNotEmpty;
  double get activeEraseRadius => _eraseRadius;

  /// Maps normalized stylus pressure in `[0.0, 1.0]` to an eraser radius scale:
  /// light touch (`0.0`) -> `0.45x` (~7.2dp fine precision),
  /// normal touch (`~0.28`) -> `1.0x` (~16dp familiar default),
  /// firm press (`1.0`) -> `2.4x` (~38.4dp broad sweep).
  static double eraseRadiusScaleForPressure(double pressure) {
    final p = pressure.isFinite ? pressure.clamp(0.0, 1.0) : 0.28;
    return 0.45 + p * 1.95;
  }

  /// Strokes removed during the most recent eraser [begin] or [move] call.
  /// Cleared on subsequent pointer steps, [cancel], or [end].
  List<EduInkStroke> get lastErasedStrokes => _lastErased;

  int get totalPoints => _strokes.fold(0, (n, s) => n + s.points.length);

  Rect? bounds() {
    if (_strokes.isEmpty) return null;
    var r = _strokes.first.bounds;
    for (var i = 1; i < _strokes.length; i++) {
      r = r.expandToInclude(_strokes[i].bounds);
    }
    return r;
  }

  /// A lifted stylus tap waits for a possible double-tap. History must see
  /// it before taking a step, while cancellation and restore must discard it.
  void deferTap(void Function(bool commit) resolve) => _pendingTap = resolve;

  void commitPendingTap() => _resolveTap(true);

  void _resolveTap(bool commit) {
    // Detach first: replaying an eraser starts another begin/cancel cycle.
    final resolve = _pendingTap;
    _pendingTap = null;
    resolve?.call(commit);
  }

  /// Starts a pen/highlighter/eraser gesture at world coordinate [world].
  /// Returns false if storage capacity is full or tool is not an ink tool.
  bool begin(
    Offset world,
    EduBoardTool tool,
    double zoom, {
    EduInkWeight weight = EduInkWeight.medium,
    bool straightLine = false,
    EduStrokeShape? shape,
    double? pressure,
    int? timestampMicros,
  }) {
    if (!inputEnabled) return false;
    commitPendingTap();
    cancel();
    _lastErased = const [];
    final k = zoom.isFinite && zoom > 0 ? zoom.clamp(_minZoom, 12.0) : 1.0;
    _activeZoom = k;
    _activeShape = shape ?? (straightLine ? EduStrokeShape.line : EduStrokeShape.freehand);
    _straightStart = world;
    _lastMoveMicros = timestampMicros ?? DateTime.now().microsecondsSinceEpoch;
    if (tool == EduBoardTool.eraser) {
      _eraseSnapshot = List.of(_strokes);
      _lastErase = world;
      _eraseBaseRadius = 16.0 / k;
      if (pressure != null && pressure.isFinite) {
        _smoothErasePressure = pressure.clamp(0.0, 1.0);
        _eraseRadius = _eraseBaseRadius * eraseRadiusScaleForPressure(_smoothErasePressure);
      } else {
        _smoothErasePressure = 0.28;
        _eraseRadius = _eraseBaseRadius;
      }
      _sweepErase(world, world);
      return true;
    }
    final kind = switch (tool) {
      EduBoardTool.bluePen => EduInkKind.blue,
      EduBoardTool.redPen => EduInkKind.red,
      EduBoardTool.highlighter => EduInkKind.highlighter,
      _ => null,
    };
    if (kind == null) return false;
    final remaining = maxTotalPoints - totalPoints;
    if (_strokes.length >= maxStrokes || remaining <= 0) return false;
    final baseWidth = (kind == EduInkKind.highlighter ? _highlighterWidth : 3.2) * weight.factor;
    _minStepDist = 1.35 / k;
    _activePointLimit = math.min(remaining, maxPointsPerStroke);
    _smoothedWorld = world;
    _smoothPressure = pressure != null ? (0.45 + pressure.clamp(0.0, 1.0) * 0.95) : 0.88;
    _activeStroke = EduInkStroke(
      kind: kind,
      width: _round1(baseWidth / k),
      points: [Offset(_round1(world.dx), _round1(world.dy))],
      pressures: [_round2(_smoothPressure)],
    );
    return true;
  }

  /// Continues the active ink/erase gesture. Returns true if visual state changed.
  bool move(Offset world, {double? pressure, int? timestampMicros}) {
    _lastErased = const [];
    if (_eraseSnapshot != null && _lastErase != null) {
      if (pressure != null && pressure.isFinite) {
        final clamped = pressure.clamp(0.0, 1.0);
        _smoothErasePressure = _smoothErasePressure * 0.55 + clamped * 0.45;
        _eraseRadius = _eraseBaseRadius * eraseRadiusScaleForPressure(_smoothErasePressure);
      }
      final changed = _sweepErase(_lastErase!, world);
      _lastErase = world;
      return changed;
    }
    final stroke = _activeStroke;
    if (stroke == null) return false;
    if (_activeShape != EduStrokeShape.freehand && _straightStart != null) {
      final start = _straightStart!;
      final diff = world - start;
      final dist = diff.distance;
      if (dist < _minStepDist) return false;
      // Subdivide straight marker stroke so tapered calligraphy outline still feels hand-drawn.
      final steps = (dist / math.max(8.0, stroke.width * 2.5)).ceil().clamp(3, 24);
      final pts = <Offset>[];
      final prs = <double>[];
      for (var i = 0; i <= steps; i++) {
        final t = i / steps;
        pts.add(Offset(_round1(start.dx + diff.dx * t), _round1(start.dy + diff.dy * t)));
        // Gentle center swell like a real ruler-guided marker stroke.
        prs.add(_round2(0.86 + 0.16 * math.sin(t * math.pi)));
      }
      final extras = <List<Offset>>[];
      if (_activeShape == EduStrokeShape.arrow && dist >= stroke.width * 2.5) {
        final dir = diff / dist;
        final perp = Offset(-dir.dy, dir.dx);
        final headLen = math.min((stroke.width * 3.8).clamp(11.0, 24.0), dist * 0.38);
        final spread = headLen * 0.56;
        final w1 = world - dir * headLen + perp * spread;
        final w2 = world - dir * headLen - perp * spread;
        extras.add([
          Offset(_round1(w1.dx), _round1(w1.dy)),
          Offset(_round1((w1.dx + world.dx) / 2), _round1((w1.dy + world.dy) / 2)),
          Offset(_round1(world.dx), _round1(world.dy)),
        ]);
        extras.add([
          Offset(_round1(w2.dx), _round1(w2.dy)),
          Offset(_round1((w2.dx + world.dx) / 2), _round1((w2.dy + world.dy) / 2)),
          Offset(_round1(world.dx), _round1(world.dy)),
        ]);
      }
      _activeStroke = EduInkStroke(
        kind: stroke.kind,
        width: stroke.width,
        points: pts,
        pressures: prs,
        extras: extras,
      );
      return true;
    }
    final last = stroke.points.last;
    final rawDist = (world - last).distance;
    if (rawDist < _minStepDist) return false;
    if (stroke.points.length >= _activePointLimit) return false;

    // Gentle EMA smoothing keeps finger handwriting steady without feeling laggy.
    final prevSmooth = _smoothedWorld ?? world;
    final smoothed = Offset(
      prevSmooth.dx * 0.28 + world.dx * 0.72,
      prevSmooth.dy * 0.28 + world.dy * 0.72,
    );
    _smoothedWorld = smoothed;

    // Real stylus pressure when present; otherwise velocity-based marker thinning.
    final nowMicros = timestampMicros ?? DateTime.now().microsecondsSinceEpoch;
    final dtMs = math.max(4.0, (nowMicros - _lastMoveMicros) / 1000.0);
    _lastMoveMicros = nowMicros;
    final double targetPressure;
    if (pressure != null) {
      targetPressure = 0.42 + pressure.clamp(0.0, 1.0) * 0.98;
    } else {
      final screenPxPerMs = (rawDist * _activeZoom) / dtMs;
      // Slow careful turns -> richer ink (~1.16); fast flicks -> tapered thin (~0.56).
      targetPressure = (1.16 - screenPxPerMs * 0.42).clamp(0.56, 1.18);
    }
    _smoothPressure = _smoothPressure * 0.62 + targetPressure * 0.38;

    stroke.addPoint(
      Offset(_round1(smoothed.dx), _round1(smoothed.dy)),
      pressure: _round2(_smoothPressure),
    );
    return true;
  }

  /// Cancels an in-flight stroke/erase cleanly (e.g. when a 2nd finger lands
  /// to start pinch-zoom), keeping history untouched.
  bool cancel() {
    _resolveTap(false);
    _smoothedWorld = null;
    _activeShape = EduStrokeShape.freehand;
    _straightStart = null;
    _lastErased = const [];
    if (_activeStroke != null) {
      _activeStroke = null;
      return true;
    }
    if (_eraseSnapshot != null) {
      final restored = _eraseSnapshot!.length != _strokes.length;
      _strokes = _placeStrokes(_eraseSnapshot!);
      _eraseSnapshot = null;
      _lastErase = null;
      return restored;
    }
    return false;
  }

  /// Commits the active gesture onto the undo stack. Returns true if persisted state changed.
  bool end() {
    _smoothedWorld = null;
    _activeShape = EduStrokeShape.freehand;
    _straightStart = null;
    _lastErased = const [];
    if (_activeStroke case final stroke?) {
      _activeStroke = null;
      _pushHistory(List.of(_strokes));
      _strokes.add(stroke.._anchorTo(_cards));
      return true;
    }
    if (_eraseSnapshot case final before?) {
      _eraseSnapshot = null;
      _lastErase = null;
      if (before.length == _strokes.length) return false;
      _pushHistory(before);
      return true;
    }
    return false;
  }

  bool undo() {
    commitPendingTap();
    cancel();
    if (_past.isEmpty) return false;
    _future.add(_strokes);
    _strokes = _placeStrokes(_past.removeLast());
    return true;
  }

  bool redo() {
    commitPendingTap();
    cancel();
    if (_future.isEmpty) return false;
    _past.add(_strokes);
    _strokes = _placeStrokes(_future.removeLast());
    return true;
  }

  bool clearAll() {
    commitPendingTap();
    cancel();
    if (_strokes.isEmpty) return false;
    _pushHistory(List.of(_strokes));
    _strokes = [];
    return true;
  }

  String encodeJson() => jsonEncode([for (final s in _strokes) s.toJson()]);

  void loadJson(String raw) {
    cancel();
    _past.clear();
    _future.clear();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      final loaded = <EduInkStroke>[];
      var remaining = maxTotalPoints;
      for (final item in decoded.take(maxStrokes)) {
        if (remaining <= 0) break;
        final stroke = EduInkStroke.fromJson(item, maxPointsAllowed: math.min(remaining, maxPointsPerStroke));
        if (stroke == null) continue;
        loaded.add(stroke);
        remaining -= stroke.points.length;
      }
      _strokes = loaded;
    } on FormatException {
      // Corrupt saved ink: keep clean canvas.
    }
  }

  void _pushHistory(List<EduInkStroke> snapshot) {
    _past.add(snapshot);
    if (_past.length > maxHistory) _past.removeAt(0);
    _future.clear();
  }

  bool _sweepErase(Offset a, Offset b) {
    final r = _eraseRadius;
    final sweepBox = Rect.fromLTRB(
      math.min(a.dx, b.dx) - r,
      math.min(a.dy, b.dy) - r,
      math.max(a.dx, b.dx) + r,
      math.max(a.dy, b.dy) + r,
    );
    final removed = <EduInkStroke>[];
    for (var i = _strokes.length - 1; i >= 0; i--) {
      final stroke = _strokes[i];
      if (!stroke.bounds.overlaps(sweepBox)) continue;
      if (strokeIntersectsSegment(stroke, a, b, r)) {
        removed.add(_strokes.removeAt(i));
      }
    }
    _lastErased = removed.isEmpty ? const [] : List<EduInkStroke>.unmodifiable(removed);
    return removed.isNotEmpty;
  }
}

/// Computes the PP `pen.js` corner-preserving quadratic Bezier cutoff ratio
/// `t = min(0.5, 2.0 * width / segLen)`.
///
/// On short jittery segments (`segLen <= 4 * width`), `t` saturates at `0.5`
/// (standard midpoint quadratic smoothing). On longer straight segments meeting
/// at a sharp corner, `t < 0.5` keeps the straight sides crisp right up to a
/// tiny `2 * width` corner fillet.
double cornerBezierCutoff(double segLen, double width) {
  if (!segLen.isFinite || segLen <= 1e-4 || !width.isFinite || width <= 0) {
    return 0.5;
  }
  return math.min(0.5, (2.0 * width) / segLen);
}

/// Returns whether the turn [prev] -> [curr] -> [next] is sharper than
/// [dotThreshold] (`dot(dirIn, dirOut) < dotThreshold`).
bool isSharpInkCorner(
  Offset prev,
  Offset curr,
  Offset next, {
  double dotThreshold = kSharpCornerDotThreshold,
}) {
  final inVec = curr - prev;
  final outVec = next - curr;
  final inLen = inVec.distance;
  final outLen = outVec.distance;
  if (inLen <= 1e-4 || outLen <= 1e-4) return false;
  final dot = (inVec.dx * outVec.dx + inVec.dy * outVec.dy) / (inLen * outLen);
  return dot < dotThreshold;
}

/// Builds a centerline [Path] using PP `pen.js` hybrid corner-preserving
/// quadratic Bezier joins.
///
/// Smooth bends (`dot(dirIn, dirOut) >= [sharpCornerDotThreshold]`) join at
/// segment midpoints (`t = 0.5`) so handwriting curves stay jitter-free.
/// Sharp corners (`dot < threshold`, e.g. digits `4`, `7`, `Z`, `=`) clamp the
/// fillet to `t = min(0.5, 2.0 * width / segLen)` so straight segments stay
/// crisp right up to the vertex.
Path buildCornerPreservingCenterlinePath(
  List<Offset> points, {
  required double width,
  double sharpCornerDotThreshold = kSharpCornerDotThreshold,
}) {
  final path = Path();
  final pts = _dedupePolyline(points);
  if (pts.isEmpty) return path;
  path.moveTo(pts.first.dx, pts.first.dy);
  if (pts.length == 1) return path;
  if (pts.length == 2) {
    path.lineTo(pts.last.dx, pts.last.dy);
    return path;
  }

  final safeWidth = width.isFinite && width > 0 ? width : 1.0;
  var cursor = pts.first;

  for (var i = 1; i < pts.length - 1; i++) {
    final prev = pts[i - 1];
    final curr = pts[i];
    final next = pts[i + 1];
    final inVec = curr - prev;
    final outVec = next - curr;
    final inLen = inVec.distance;
    final outLen = outVec.distance;
    if (inLen <= 1e-4 || outLen <= 1e-4) continue;

    final dot = ((inVec.dx * outVec.dx + inVec.dy * outVec.dy) / (inLen * outLen)).clamp(-1.0, 1.0);
    final isSharp = dot < sharpCornerDotThreshold;
    final tIn = isSharp ? cornerBezierCutoff(inLen, safeWidth) : 0.5;
    final tOut = isSharp ? cornerBezierCutoff(outLen, safeWidth) : 0.5;

    final cutIn = Offset(curr.dx - inVec.dx * tIn, curr.dy - inVec.dy * tIn);
    final cutOut = Offset(curr.dx + outVec.dx * tOut, curr.dy + outVec.dy * tOut);

    if ((cutIn - cursor).distanceSquared > 1e-8) {
      path.lineTo(cutIn.dx, cutIn.dy);
    }
    path.quadraticBezierTo(curr.dx, curr.dy, cutOut.dx, cutOut.dy);
    cursor = cutOut;
  }

  if ((pts.last - cursor).distanceSquared > 1e-8) {
    path.lineTo(pts.last.dx, pts.last.dy);
  }
  return path;
}

/// Builds a closed variable-width marker/calligraphy polygon outline from
/// [points] and [pressures] with miter-clamped corner joins.
///
/// Smooth curves keep natural variable-width calligraphy flow; sharp corners
/// (`4`, `7`, `Z`, `=`) preserve full corner thickness up to [miterLimit];
/// acute bends and 180° hairpin reversals switch to a bounded rounded/beveled
/// outer cap with an inner pivot clamp so the outline never produces NaN,
/// huge spikes, or bowtie self-intersections.
List<Offset> buildTaperedStrokeOutline(
  List<Offset> points,
  List<double> pressures,
  double baseWidth, {
  bool taperStart = true,
  bool taperEnd = true,
  double miterLimit = kDefaultMiterLimit,
}) {
  if (!baseWidth.isFinite || baseWidth <= 0 || points.length < 2) return const [];
  final effectiveMiter = miterLimit.isFinite ? miterLimit.clamp(1.0, 8.0) : kDefaultMiterLimit;

  // Deduplicate consecutive near-coincident points while keeping matching pressures.
  final pts = <Offset>[];
  final prs = <double>[];
  for (var i = 0; i < points.length; i++) {
    final p = points[i];
    if (!p.dx.isFinite || !p.dy.isFinite) continue;
    final pr = (i < pressures.length && pressures[i].isFinite) ? pressures[i].clamp(0.35, 1.45) : 0.9;
    if (pts.isNotEmpty && (p - pts.last).distanceSquared <= 1e-8) {
      prs[prs.length - 1] = math.max(prs.last, pr);
      continue;
    }
    pts.add(p);
    prs.add(pr);
  }
  final n = pts.length;
  if (n < 2) return const [];

  // Compute cumulative arc length and per-segment unit directions/normals.
  final cumLen = List<double>.filled(n, 0.0);
  final segLen = List<double>.filled(n - 1, 0.0);
  final segDir = List<Offset>.filled(n - 1, Offset.zero);
  final segNorm = List<Offset>.filled(n - 1, Offset.zero);
  for (var i = 0; i < n - 1; i++) {
    final diff = pts[i + 1] - pts[i];
    final len = diff.distance;
    segLen[i] = len;
    cumLen[i + 1] = cumLen[i] + len;
    final dir = diff / len;
    segDir[i] = dir;
    segNorm[i] = Offset(-dir.dy, dir.dx);
  }

  final totalLen = cumLen.last;
  if (totalLen <= 1e-4) return const [];
  final startTaperDist = math.min(baseWidth * 2.2, totalLen * 0.22);
  final endTaperDist = math.min(baseWidth * 3.4, totalLen * 0.28);

  final radii = List<double>.filled(n, 0.35);
  for (var i = 0; i < n; i++) {
    var r = (baseWidth * 0.5) * prs[i];
    if (taperStart && startTaperDist > 0.5 && cumLen[i] < startTaperDist) {
      final t = (cumLen[i] / startTaperDist).clamp(0.0, 1.0);
      r *= 0.62 + 0.38 * math.sqrt(t);
    }
    if (taperEnd && endTaperDist > 0.5 && totalLen - cumLen[i] < endTaperDist) {
      final t = ((totalLen - cumLen[i]) / endTaperDist).clamp(0.0, 1.0);
      r *= 0.36 + 0.64 * math.sqrt(t);
    }
    radii[i] = math.max(0.35, r);
  }

  final left = <Offset>[pts.first + segNorm.first * radii.first];
  final right = <Offset>[pts.first - segNorm.first * radii.first];

  for (var i = 1; i < n - 1; i++) {
    final p = pts[i];
    final r = radii[i];
    final d0 = segDir[i - 1];
    final d1 = segDir[i];
    final n0 = segNorm[i - 1];
    final n1 = segNorm[i];
    final dot = (d0.dx * d1.dx + d0.dy * d1.dy).clamp(-1.0, 1.0);
    final cross = d0.dx * d1.dy - d0.dy * d1.dx;

    final cosHalfSq = math.max(0.0, (1.0 + dot) * 0.5);
    final cosHalf = math.sqrt(cosHalfSq);
    final sinHalf = math.sqrt(math.max(0.0, (1.0 - dot) * 0.5));
    final miterScale = cosHalf > 1e-4 ? (1.0 / cosHalf) : double.infinity;

    if (miterScale <= effectiveMiter && cosHalf > 1e-4) {
      // Miter bisector is well-conditioned: keep full outer corner thickness
      // while clamping the inner side so short segments never fold/bowtie.
      final rawBisector = n0 + n1;
      final bLen = rawBisector.distance;
      final bisector = bLen > 1e-6 ? rawBisector / bLen : n0;

      final minAdj = math.min(segLen[i - 1], segLen[i]);
      var innerScale = miterScale;
      if (sinHalf > 1e-3) {
        final maxInnerShift = minAdj * 0.85;
        final allowedScale = maxInnerShift / (r * sinHalf);
        if (allowedScale < innerScale) {
          innerScale = allowedScale.clamp(0.0, innerScale);
        }
      }

      if (cross >= 0) {
        // Turning toward +normal: left is inner, right is outer.
        left.add(p + bisector * (r * innerScale));
        right.add(p - bisector * (r * miterScale));
      } else {
        // Turning toward -normal: left is outer, right is inner.
        left.add(p + bisector * (r * miterScale));
        right.add(p - bisector * (r * innerScale));
      }
    } else {
      // Acute bend exceeding miterLimit or 180° hairpin reversal:
      // emit a bounded rounded/beveled outer tip cap (using well-conditioned
      // outward vector `d0 - d1`, never dividing by zero even at 180°) and
      // clamp the inner vertex to `p` so edges never twist into a bowtie.
      final outVec = d0 - d1;
      final outLen = outVec.distance;
      final outDir = outLen > 1e-6 ? outVec / outLen : d0;
      final capRadius = r * math.min(effectiveMiter, 1.08);

      if (cross >= 0) {
        left.add(p);
        right.add(p - n0 * r);
        right.add(p + outDir * capRadius);
        right.add(p - n1 * r);
      } else {
        right.add(p);
        left.add(p + n0 * r);
        left.add(p + outDir * capRadius);
        left.add(p + n1 * r);
      }
    }
  }

  left.add(pts.last + segNorm.last * radii.last);
  right.add(pts.last - segNorm.last * radii.last);

  // Assemble closed polygon with rounded exit and entry nib caps.
  final outline = <Offset>[...left];
  outline.add(pts.last + segDir.last * (radii.last * 0.75));
  for (var i = right.length - 1; i >= 0; i--) {
    outline.add(right[i]);
  }
  outline.add(pts.first - segDir.first * (radii.first * 0.75));
  return outline;
}

/// Builds a closed filled [Path] for a variable-width tapered stroke, combining
/// miter-clamped outline geometry from [buildTaperedStrokeOutline] with PP
/// `pen.js` hybrid corner-preserving quadratic Bezier smoothing on the outline.
Path buildTaperedStrokePath(
  List<Offset> points,
  List<double> pressures,
  double baseWidth, {
  bool taperStart = true,
  bool taperEnd = true,
  double miterLimit = kDefaultMiterLimit,
  double sharpCornerDotThreshold = kSharpCornerDotThreshold,
}) {
  final outline = buildTaperedStrokeOutline(
    points,
    pressures,
    baseWidth,
    taperStart: taperStart,
    taperEnd: taperEnd,
    miterLimit: miterLimit,
  );
  return buildClosedOutlinePath(
    outline,
    cornerWidth: baseWidth * 0.25,
    sharpCornerDotThreshold: sharpCornerDotThreshold,
  );
}

/// Converts a closed polygon [outline] into a smooth [Path] that preserves
/// sharp corners via [cornerBezierCutoff] while keeping smooth segments
/// midpoint-interpolated.
Path buildClosedOutlinePath(
  List<Offset> outline, {
  required double cornerWidth,
  double sharpCornerDotThreshold = kSharpCornerDotThreshold,
}) {
  final path = Path();
  final ring = _dedupeClosedRing(outline);
  final m = ring.length;
  if (m < 3) return path;

  final safeWidth = cornerWidth.isFinite && cornerWidth > 0 ? cornerWidth : 0.5;
  final cutIns = List<Offset>.filled(m, Offset.zero);
  final cutOuts = List<Offset>.filled(m, Offset.zero);

  for (var i = 0; i < m; i++) {
    final prev = ring[(i - 1 + m) % m];
    final curr = ring[i];
    final next = ring[(i + 1) % m];
    final inVec = curr - prev;
    final outVec = next - curr;
    final inLen = inVec.distance;
    final outLen = outVec.distance;
    if (inLen <= 1e-4 || outLen <= 1e-4) {
      cutIns[i] = curr;
      cutOuts[i] = curr;
      continue;
    }
    final dot = ((inVec.dx * outVec.dx + inVec.dy * outVec.dy) / (inLen * outLen)).clamp(-1.0, 1.0);
    final isSharp = dot < sharpCornerDotThreshold;
    final tIn = isSharp ? cornerBezierCutoff(inLen, safeWidth) : 0.5;
    final tOut = isSharp ? cornerBezierCutoff(outLen, safeWidth) : 0.5;
    cutIns[i] = Offset(curr.dx - inVec.dx * tIn, curr.dy - inVec.dy * tIn);
    cutOuts[i] = Offset(curr.dx + outVec.dx * tOut, curr.dy + outVec.dy * tOut);
  }

  path.moveTo(cutIns.first.dx, cutIns.first.dy);
  var cursor = cutIns.first;
  for (var i = 0; i < m; i++) {
    final cutIn = cutIns[i];
    final cutOut = cutOuts[i];
    if (i > 0 && (cutIn - cursor).distanceSquared > 1e-8) {
      path.lineTo(cutIn.dx, cutIn.dy);
    }
    path.quadraticBezierTo(ring[i].dx, ring[i].dy, cutOut.dx, cutOut.dy);
    cursor = cutOut;
  }
  path.close();
  return path;
}

List<Offset> _dedupePolyline(List<Offset> points) {
  final out = <Offset>[];
  for (final p in points) {
    if (!p.dx.isFinite || !p.dy.isFinite) continue;
    if (out.isNotEmpty && (p - out.last).distanceSquared <= 1e-8) continue;
    out.add(p);
  }
  return out;
}

List<Offset> _dedupeClosedRing(List<Offset> points) {
  final out = _dedupePolyline(points);
  while (out.length >= 2 && (out.first - out.last).distanceSquared <= 1e-8) {
    out.removeLast();
  }
  return out;
}

/// Returns whether [stroke] touches or crosses segment [a]–[b] within [radius].
bool strokeIntersectsSegment(EduInkStroke stroke, Offset a, Offset b, double radius) {
  final pts = stroke.points;
  if (pts.isEmpty) return false;
  final hitR = radius + stroke.width / 2;
  if (_pointToSegmentDistSq(pts.first, a, b) <= hitR * hitR) return true;
  for (var i = 1; i < pts.length; i++) {
    final p0 = pts[i - 1];
    final p1 = pts[i];
    if (_segmentsCross(p0, p1, a, b)) return true;
    if (_pointToSegmentDistSq(p1, a, b) <= hitR * hitR ||
        _pointToSegmentDistSq(a, p0, p1) <= hitR * hitR ||
        _pointToSegmentDistSq(b, p0, p1) <= hitR * hitR) {
      return true;
    }
  }
  return false;
}

/// Identifies card ids circled or tapped by a world-space [lasso] stroke.
List<String> hitTestLasso(List<Offset> lasso, Map<String, Rect> cardRects) {
  if (lasso.isEmpty || cardRects.isEmpty) return const [];
  var left = lasso.first.dx;
  var top = lasso.first.dy;
  var right = left;
  var bottom = top;
  for (final p in lasso) {
    if (p.dx < left) left = p.dx;
    if (p.dy < top) top = p.dy;
    if (p.dx > right) right = p.dx;
    if (p.dy > bottom) bottom = p.dy;
  }
  // Treat very tiny strokes as a tap with a forgiving 18-unit radius.
  final box = (right - left < 16 && bottom - top < 16)
      ? Rect.fromCenter(center: Offset((left + right) / 2, (top + bottom) / 2), width: 36, height: 36)
      : Rect.fromLTRB(left, top, right, bottom);

  final hits = <(String, double)>[];
  for (final MapEntry(:key, :value) in cardRects.entries) {
    final inter = value.intersect(box);
    if (inter.width <= 0 || inter.height <= 0) continue;
    final overlapArea = inter.width * inter.height;
    hits.add((key, overlapArea));
  }
  hits.sort((a, b) => b.$2.compareTo(a.$2));
  return [for (final h in hits) h.$1];
}

double _pointToSegmentDistSq(Offset p, Offset a, Offset b) {
  final dx = b.dx - a.dx;
  final dy = b.dy - a.dy;
  final norm = dx * dx + dy * dy;
  final t = norm > 0 ? (((p.dx - a.dx) * dx + (p.dy - a.dy) * dy) / norm).clamp(0.0, 1.0) : 0.0;
  final ex = p.dx - (a.dx + dx * t);
  final ey = p.dy - (a.dy + dy * t);
  return ex * ex + ey * ey;
}

bool _segmentsCross(Offset p0, Offset p1, Offset a, Offset b) {
  final cross = (b.dx - a.dx) * (p1.dy - p0.dy) - (b.dy - a.dy) * (p1.dx - p0.dx);
  if (cross.abs() < 1e-9) return false;
  final t = ((p0.dx - a.dx) * (p1.dy - p0.dy) - (p0.dy - a.dy) * (p1.dx - p0.dx)) / cross;
  final s = ((p0.dx - a.dx) * (b.dy - a.dy) - (p0.dy - a.dy) * (b.dx - a.dx)) / cross;
  return t >= 0 && t <= 1 && s >= 0 && s <= 1;
}

double _round1(double v) => (v * 10).roundToDouble() / 10;
double _round2(double v) => (v * 100).roundToDouble() / 100;
