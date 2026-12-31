// Pure-vector activity indicator for DSH-EDU.
// Keeps the existing WhaleTail / WhaleSprites widget & test API surface while
// removing all non-AGPL bitmap whale sprite assets.

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../../performance/refresh_rate.dart';

/// Primary brand accent for light surfaces.
const deepSeekBlue = Color(0xFF1F5E7A);

/// Lifted brand accent for dark surfaces.
const deepSeekBlueDark = Color(0xFF7EC8C4);

/// Activity indicator color by surface brightness.
Color whaleColorFor(Brightness brightness) => brightness == Brightness.dark ? deepSeekBlueDark : deepSeekBlue;

/// Kept for API compatibility with existing callers/tests.
class WhaleSheet {
  const WhaleSheet(this.image, this.frames, this.frameMs);
  final ui.Image image;
  final int frames;
  final int frameMs;

  Duration get loop => Duration(milliseconds: frames * frameMs);
}

/// Kept for API compatibility with existing callers/tests.
class WhaleAtlas {
  const WhaleAtlas({required this.frameWidth, required this.frameHeight, required this.columns, required this.levels});

  final int frameWidth;
  final int frameHeight;
  final int columns;
  final Map<int, WhaleSheet> levels;

  double get aspect => frameWidth / frameHeight;

  WhaleSheet sheet(int level) => levels[level.clamp(1, 4)] ?? levels[1]!;

  Rect frameRect(int frame) {
    final row = frame ~/ columns;
    final col = frame % columns;
    return Rect.fromLTWH(
      (col * frameWidth).toDouble(),
      (row * frameHeight).toDouble(),
      frameWidth.toDouble(),
      frameHeight.toDouble(),
    );
  }
}

/// Compatibility shim: vector painter needs no sprite assets on disk.
abstract final class WhaleSprites {
  static const manifest = '';
  static const aspect = 120 / 96;

  static WhaleAtlas? _atlas;

  static WhaleAtlas? get cached => _atlas;

  static Future<WhaleAtlas> load([AssetBundle? bundle]) async {
    if (_atlas != null) return _atlas!;
    final recorder = ui.PictureRecorder();
    Canvas(recorder);
    final picture = recorder.endRecording();
    final placeholder = await picture.toImage(1, 1);
    picture.dispose();
    final sheet = WhaleSheet(placeholder, 1, 100);
    _atlas = WhaleAtlas(
      frameWidth: 1,
      frameHeight: 1,
      columns: 1,
      levels: {1: sheet, 2: sheet, 3: sheet, 4: sheet},
    );
    return _atlas!;
  }

  @visibleForTesting
  static void reset() {
    _atlas = null;
  }
}

/// Pure-vector geometric pulse indicator (three rising study bars) replacing
/// upstream non-AGPL whale sprite sheets.
class WhaleTail extends StatefulWidget {
  const WhaleTail({super.key, this.level = 1, required this.color, this.height = 20, this.still = false});

  final int level;
  final Color color;
  final double height;
  final bool still;

  @override
  State<WhaleTail> createState() => WhaleTailState();
}

class WhaleTailState extends State<WhaleTail> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_onTick);
  final _repaint = ValueNotifier<int>(0);
  final _passive = PassiveMotionHandle();
  bool _reduced = false;
  bool _tickersEnabled = true;

  static const _ease = 0.35;
  int _form = 2;
  double _phase = 0;
  double _rate = 0;
  Duration _last = Duration.zero;

  static int formOf(int level) => level <= 2 ? 2 : level.clamp(2, 4);

  static double rateOf(int level) => switch (level) {
    <= 0 => 0.3,
    1 => 0.5,
    _ => 1.0,
  };

  @override
  void initState() {
    super.initState();
    _form = formOf(widget.level);
    _rate = rateOf(widget.level);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _tickersEnabled = TickerMode.valuesOf(context).enabled;
    _sync();
  }

  @override
  void didUpdateWidget(WhaleTail oldWidget) {
    super.didUpdateWidget(oldWidget);
    _form = formOf(widget.level);
    _sync();
  }

  @override
  void dispose() {
    _passive.dispose();
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  bool get _moving => !widget.still && !_reduced;

  @visibleForTesting
  int get shownForm => _moving ? _form : 1;

  @visibleForTesting
  double get rate => _rate;

  @visibleForTesting
  int get frame => _phase.floor() % 12;

  void _sync() {
    if (_moving && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    } else if (!_moving && _ticker.isActive) {
      _ticker.stop();
      _repaint.value++;
    }
    _passive.setActive(_ticker.isActive && _tickersEnabled && widget.level <= 1);
  }

  void _onTick(Duration elapsed) {
    final dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    if (dt <= 0) return;
    final target = rateOf(widget.level);
    _rate += (target - _rate) * (1 - math.exp(-dt / _ease));
    _phase = (_phase + dt * 10.0 * _rate) % 12.0;
    _repaint.value++;
  }

  @override
  Widget build(BuildContext context) {
    final size = Size(widget.height * WhaleSprites.aspect, widget.height);
    return ExcludeSemantics(
      child: SizedBox.fromSize(
        size: size,
        child: CustomPaint(
          painter: _PulseIndicatorPainter(state: this, repaint: _repaint, color: widget.color),
        ),
      ),
    );
  }
}

class _PulseIndicatorPainter extends CustomPainter {
  _PulseIndicatorPainter({required this.state, required Listenable repaint, required this.color})
    : super(repaint: repaint);

  final WhaleTailState state;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..style = PaintingStyle.fill;
    final barW = size.width * 0.16;
    final gap = size.width * 0.12;
    final totalW = barW * 3 + gap * 2;
    final startX = (size.width - totalW) / 2;
    final rad = Radius.circular(barW / 2);

    for (var i = 0; i < 3; i++) {
      final t = state._moving
          ? 0.5 + 0.5 * math.sin((state._phase / 12.0) * 2 * math.pi - i * 1.15)
          : (i == 1 ? 0.85 : 0.45);
      final h = size.height * (0.34 + 0.52 * t);
      final top = (size.height - h) / 2;
      paint.color = color.withValues(alpha: color.a * (0.45 + 0.55 * t));
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(startX + i * (barW + gap), top, barW, h), rad),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_PulseIndicatorPainter old) => old.state != state || old.color != color;
}
