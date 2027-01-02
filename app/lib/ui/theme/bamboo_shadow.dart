import 'dart:math' as math;
import 'dart:ui';

import 'glow_motion.dart';

/// Bamboo by sgryjp (CC BY 2.0). See THIRD_PARTY_NOTICES.md.
/// Keep the original focus and wall texture. The pointer reveals more of
/// the photograph's light areas, leaving the cast shadows dark.
abstract final class BambooShadow {
  static void paint(Canvas canvas, Size size, Image photo, Color light, GlowMotion? motion, Rect? region) {
    if (size.isEmpty) return;
    final scale = math.min(1.5, math.min(size.width / 1130, size.height / 745));
    final cursor = motion?.pointerIn(size) ?? Offset.zero;
    final strength = motion?.proximity ?? 0;
    final paint = Paint()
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

    void corner(Offset origin, double factor, double opacity, double start) {
      // The top of the photo contains the bamboo and its shadow only.
      final source = Rect.fromLTWH(start, 0, 478, 292);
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
}
