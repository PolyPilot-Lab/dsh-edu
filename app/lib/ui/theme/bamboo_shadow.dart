import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'glow_motion.dart';

/// Bamboo by sgryjp (CC BY 2.0). See THIRD_PARTY_NOTICES.md.
/// Keep the original focus and wall texture. The pointer reveals more of
/// the photograph's light areas, leaving the cast shadows dark.
abstract final class BambooShadow {
  static const _cropWidth = 478;
  static const _cropHeight = 292;
  static const _maxCacheEntries = 4;

  static final _staticCache = <_CachedBambooCorners>[];
  static final _drawPaint = Paint()..filterQuality = FilterQuality.low;

  /// Total number of static corner pairs baked into offscreen [Image]s (tests).
  @visibleForTesting
  static int bakedCount = 0;

  /// Current number of cached static corner pairs (tests).
  @visibleForTesting
  static int get cachedEntryCount => _staticCache.length;

  /// Removes and disposes cached static sprites derived from [photo] or any clone of it.
  static void evict(Image photo) {
    for (var i = _staticCache.length - 1; i >= 0; i--) {
      final entry = _staticCache[i];
      if (identical(entry.photoClone, photo) || entry.photoClone.isCloneOf(photo)) {
        _staticCache.removeAt(i).dispose();
      }
    }
  }

  /// Disposes and clears all cached static corner sprites.
  static void clearCache() {
    for (final entry in _staticCache) {
      entry.dispose();
    }
    _staticCache.clear();
  }

  static void paint(Canvas canvas, Size size, Image photo, Color light, GlowMotion? motion, Rect? region) {
    if (size.isEmpty) return;
    final scale = math.min(1.5, math.min(size.width / 1130, size.height / 745));
    final strength = motion?.proximity ?? 0;

    if (strength <= 0.001) {
      // When pointer proximity is zero (static dark desk / touch tablet / idle),
      // both radial masks collapse to a viewport-independent 478x292 corner sprite.
      // Pre-baking once eliminates 2-4 per-frame saveLayer + BlendMode.dstIn FBO passes.
      final baked = _resolveStatic(photo, light);
      _drawBakedCorner(canvas, Offset(size.width, 0), -scale, baked.topRight, region);
      _drawBakedCorner(canvas, Offset(0, size.height), scale * 0.69, baked.bottomLeft, region);
      return;
    }

    final cursor = motion?.pointerIn(size) ?? Offset.zero;
    final paint = _tintedPaint(light);

    void corner(Offset origin, double factor, double opacity, double start) {
      // The top of the photo contains the bamboo and its shadow only.
      final source = Rect.fromLTWH(start, 0, _cropWidth.toDouble(), _cropHeight.toDouble());
      final bounds = Rect.fromPoints(origin, origin + Offset(source.width * factor, -source.height * factor));
      if (region != null && !region.overlaps(bounds)) return;
      canvas.save();
      canvas.translate(origin.dx, origin.dy);
      canvas.scale(factor, -factor);
      final rect = Offset.zero & source.size;
      final local = Offset((cursor.dx - origin.dx) / factor, (origin.dy - cursor.dy) / factor);
      canvas.saveLayer(rect, Paint());
      canvas.drawImageRect(photo, source, rect, paint);
      final mask = Paint()..blendMode = BlendMode.dstIn;
      Color alpha(double value) => const Color(0xFFFFFFFF).withValues(alpha: value);
      mask.shader = Gradient.radial(
        local,
        175,
        [alpha(opacity * (0.24 + 0.67 * strength)), alpha(opacity * (0.24 + 0.30 * strength)), alpha(opacity * 0.24)],
        const [0, 0.48, 1],
      );
      // Cover fractional edge pixels at non-integral window scales. The
      // image itself still uses the original crop and the layer bounds.
      canvas.drawRect(rect.inflate(2), mask);
      canvas.scale(rect.width, rect.height);
      mask.shader = Gradient.radial(const Offset(0, 0.08), 0.92, [alpha(1), alpha(0.83), alpha(0)], const [0, 0.4, 1]);
      canvas.drawRect(const Rect.fromLTRB(-0.01, -0.01, 1.01, 1.01), mask);
      canvas.restore();
      canvas.restore();
    }

    corner(Offset(size.width, 0), -scale, 1, 0);
    corner(Offset(0, size.height), scale * 0.69, 0.65, 120);
  }

  static Paint _tintedPaint(Color light) => Paint()
    ..filterQuality = FilterQuality.low
    ..colorFilter = ColorFilter.matrix(<double>[
      0,
      light.r * 0.94,
      0,
      0,
      0,
      0,
      light.g * 0.94,
      0,
      0,
      2,
      0,
      light.b * 0.94,
      0,
      0,
      6,
      0,
      0,
      0,
      1,
      0,
    ]);

  static void _drawBakedCorner(Canvas canvas, Offset origin, double factor, Image baked, Rect? region) {
    final bounds = Rect.fromPoints(origin, origin + Offset(_cropWidth * factor, -_cropHeight * factor));
    if (region != null && !region.overlaps(bounds)) return;
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    canvas.scale(factor, -factor);
    canvas.drawImage(baked, Offset.zero, _drawPaint);
    canvas.restore();
  }

  static _CachedBambooCorners _resolveStatic(Image photo, Color light) {
    final argb = light.toARGB32();
    for (var i = 0; i < _staticCache.length; i++) {
      final existing = _staticCache[i];
      if (existing.lightArgb == argb &&
          (identical(existing.photoClone, photo) || existing.photoClone.isCloneOf(photo))) {
        if (i != _staticCache.length - 1) {
          _staticCache.removeAt(i);
          _staticCache.add(existing);
        }
        return existing;
      }
    }
    if (_staticCache.length >= _maxCacheEntries) {
      _staticCache.removeAt(0).dispose();
    }
    final paint = _tintedPaint(light);
    final photoClone = photo.clone();
    Image? topRight;
    try {
      topRight = _bakeCorner(photo, paint, opacity: 1.0, start: 0);
      final bottomLeft = _bakeCorner(photo, paint, opacity: 0.65, start: 120);
      final entry = _CachedBambooCorners(
        lightArgb: argb,
        photoClone: photoClone,
        topRight: topRight,
        bottomLeft: bottomLeft,
      );
      _staticCache.add(entry);
      bakedCount++;
      return entry;
    } catch (_) {
      topRight?.dispose();
      photoClone.dispose();
      rethrow;
    }
  }

  static Image _bakeCorner(Image photo, Paint tintedPaint, {required double opacity, required double start}) {
    final source = Rect.fromLTWH(start, 0, _cropWidth.toDouble(), _cropHeight.toDouble());
    final rect = Rect.fromLTWH(0, 0, _cropWidth.toDouble(), _cropHeight.toDouble());
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder, rect);
    canvas.drawImageRect(photo, source, rect, tintedPaint);
    final mask = Paint()..blendMode = BlendMode.dstIn;
    Color alpha(double value) => const Color(0xFFFFFFFF).withValues(alpha: value);
    canvas.save();
    canvas.scale(rect.width, rect.height);
    mask.shader = Gradient.radial(
      const Offset(0, 0.08),
      0.92,
      [alpha(opacity * 0.24), alpha(opacity * 0.24 * 0.83), alpha(0)],
      const [0, 0.4, 1],
    );
    canvas.drawRect(const Rect.fromLTRB(-0.01, -0.01, 1.01, 1.01), mask);
    canvas.restore();
    final picture = recorder.endRecording();
    try {
      return picture.toImageSync(_cropWidth, _cropHeight);
    } finally {
      picture.dispose();
    }
  }
}

class _CachedBambooCorners {
  _CachedBambooCorners({
    required this.lightArgb,
    required this.photoClone,
    required this.topRight,
    required this.bottomLeft,
  });

  final int lightArgb;
  final Image photoClone;
  final Image topRight;
  final Image bottomLeft;

  void dispose() {
    photoClone.dispose();
    topRight.dispose();
    bottomLeft.dispose();
  }
}
