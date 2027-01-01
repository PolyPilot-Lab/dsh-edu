// World-space freehand ink engine (variable-width tapered marker/pen, chisel
// highlighter, swept-segment eraser, undo/redo, two-finger pinch cancellation,
// board surface themes, and circle-to-ask lasso hit testing).
// Pure Dart + dart:ui geometry so it runs cleanly in headless unit tests.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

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

  EduInkStroke? _activeStroke;
  List<EduInkStroke>? _eraseSnapshot;
  Offset? _lastErase;
  Offset? _smoothedWorld;
  double _smoothPressure = 0.9;
  int _lastMoveMicros = 0;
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
  bool get canUndo => _past.isNotEmpty;
  bool get canRedo => _future.isNotEmpty;
  double get activeEraseRadius => _eraseRadius;

  int get totalPoints => _strokes.fold(0, (n, s) => n + s.points.length);

  Rect? bounds() {
    if (_strokes.isEmpty) return null;
    var r = _strokes.first.bounds;
    for (var i = 1; i < _strokes.length; i++) {
      r = r.expandToInclude(_strokes[i].bounds);
    }
    return r;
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
    cancel();
    final k = zoom.isFinite && zoom > 0 ? zoom.clamp(_minZoom, 12.0) : 1.0;
    _activeZoom = k;
    _activeShape = shape ?? (straightLine ? EduStrokeShape.line : EduStrokeShape.freehand);
    _straightStart = world;
    _lastMoveMicros = timestampMicros ?? DateTime.now().microsecondsSinceEpoch;
    if (tool == EduBoardTool.eraser) {
      _eraseSnapshot = List.of(_strokes);
      _lastErase = world;
      _eraseRadius = 16.0 / k;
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
    if (_eraseSnapshot != null && _lastErase != null) {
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
    _smoothedWorld = null;
    _activeShape = EduStrokeShape.freehand;
    _straightStart = null;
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
    cancel();
    if (_past.isEmpty) return false;
    _future.add(_strokes);
    _strokes = _placeStrokes(_past.removeLast());
    return true;
  }

  bool redo() {
    cancel();
    if (_future.isEmpty) return false;
    _past.add(_strokes);
    _strokes = _placeStrokes(_future.removeLast());
    return true;
  }

  bool clearAll() {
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
    var removed = false;
    for (var i = _strokes.length - 1; i >= 0; i--) {
      final stroke = _strokes[i];
      if (!stroke.bounds.overlaps(sweepBox)) continue;
      if (strokeIntersectsSegment(stroke, a, b, r)) {
        _strokes.removeAt(i);
        removed = true;
      }
    }
    return removed;
  }
}

/// Builds a closed variable-width marker/calligraphy polygon outline from
/// [points] and [pressures] (inspired by perfect-freehand, pure Dart).
/// Returns left-side edge followed by reversed right-side edge, with subtle
/// entry/exit tapers and smooth rounded end caps.
List<Offset> buildTaperedStrokeOutline(
  List<Offset> points,
  List<double> pressures,
  double baseWidth, {
  bool taperStart = true,
  bool taperEnd = true,
}) {
  if (points.length < 2) return const [];
  final n = points.length;
  final left = <Offset>[];
  final right = <Offset>[];

  // Compute cumulative arc length for smooth start/end taper in world units.
  final cumLen = List<double>.filled(n, 0.0);
  for (var i = 1; i < n; i++) {
    cumLen[i] = cumLen[i - 1] + (points[i] - points[i - 1]).distance;
  }
  final totalLen = cumLen.last;
  final startTaperDist = math.min(baseWidth * 2.2, totalLen * 0.22);
  final endTaperDist = math.min(baseWidth * 3.4, totalLen * 0.28);

  Offset prevNormal = const Offset(0, 1);

  for (var i = 0; i < n; i++) {
    final Offset dir;
    if (i == 0) {
      dir = points[1] - points[0];
    } else if (i == n - 1) {
      dir = points[n - 1] - points[n - 2];
    } else {
      dir = points[i + 1] - points[i - 1];
    }
    final len = dir.distance;
    final normal = len > 1e-4 ? Offset(-dir.dy / len, dir.dx / len) : prevNormal;
    prevNormal = normal;

    final p = i < pressures.length ? pressures[i] : 0.9;
    var r = (baseWidth * 0.5) * p;
    if (taperStart && startTaperDist > 0.5 && cumLen[i] < startTaperDist) {
      final t = (cumLen[i] / startTaperDist).clamp(0.0, 1.0);
      r *= 0.62 + 0.38 * math.sqrt(t);
    }
    if (taperEnd && endTaperDist > 0.5 && totalLen - cumLen[i] < endTaperDist) {
      final t = ((totalLen - cumLen[i]) / endTaperDist).clamp(0.0, 1.0);
      r *= 0.36 + 0.64 * math.sqrt(t);
    }
    r = math.max(0.35, r);
    left.add(points[i] + normal * r);
    right.add(points[i] - normal * r);
  }

  // Add subtle rounded end-cap around the final point for natural nib exit.
  final outline = <Offset>[...left];
  final endDir = points[n - 1] - points[n - 2];
  final endLen = endDir.distance;
  if (endLen > 1e-4) {
    final unit = endDir / endLen;
    final endR = (left.last - right.last).distance * 0.5;
    outline.add(points.last + unit * (endR * 0.75));
  }
  for (var i = right.length - 1; i >= 0; i--) {
    outline.add(right[i]);
  }
  // Start rounded nib cap.
  final startDir = points[1] - points[0];
  final startLen = startDir.distance;
  if (startLen > 1e-4) {
    final unit = startDir / startLen;
    final startR = (left.first - right.first).distance * 0.5;
    outline.add(points.first - unit * (startR * 0.75));
  }
  return outline;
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
