// Original DSH-EDU geometric brand emblem (open notebook + study spark)
// on the launcher's 108x108 grid. Replaces upstream non-AGPL brand paths.

// dart format off
import 'dart:ui' as ui;
import 'dart:ui' show Color, Offset, Path, Rect, Shader;

/// Paths, gradients and measurements of the DSH-EDU brand glyph (see `brand_mark.dart`).
abstract final class BrandGlyph {
  /// The glyph's ink box (open pages and upward study spark).
  static const box = Rect.fromLTRB(25.0, 21.5, 83.0, 79.0);

  /// Width / height of [box].
  static const aspect = 58.0 / 57.5;

  /// Visual centre in the 108 grid (exact area centroid of body + bubble).
  static const centroid = Offset(54.0, 58.365570);

  /// The tile: the 72-unit visible square of the launcher icon.
  static const tileBox = Rect.fromLTWH(18, 18, 72, 72);

  /// Open notebook silhouette (left + right pages + spine).
  static final Path body = Path()
    ..moveTo(25.0, 44.0)
    ..lineTo(51.5, 50.0)
    ..lineTo(56.5, 50.0)
    ..lineTo(83.0, 44.0)
    ..lineTo(83.0, 72.5)
    ..lineTo(54.0, 79.0)
    ..lineTo(25.0, 72.5)
    ..close();

  /// Left page highlight.
  static final Path fin = Path()
    ..moveTo(25.0, 44.0)
    ..lineTo(51.5, 50.0)
    ..lineTo(51.5, 79.0)
    ..lineTo(25.0, 72.5)
    ..close();

  /// Right page highlight.
  static final Path belly = Path()
    ..moveTo(56.5, 50.0)
    ..lineTo(83.0, 44.0)
    ..lineTo(83.0, 72.5)
    ..lineTo(56.5, 79.0)
    ..close();

  /// Upward study spark above the spine.
  static final Path bubble = Path()
    ..moveTo(54.0, 21.5)
    ..lineTo(58.0, 32.0)
    ..lineTo(68.5, 36.0)
    ..lineTo(58.0, 40.0)
    ..lineTo(54.0, 50.5)
    ..lineTo(50.0, 40.0)
    ..lineTo(39.5, 36.0)
    ..lineTo(50.0, 32.0)
    ..close();

  /// The tile's rounded square (the app icon's outline).
  static final Path tile = Path()
    ..moveTo(34.58, 18)
    ..cubicTo(31.39, 18.13, 29.27, 18.57, 27.14, 19.54)
    ..cubicTo(23.87, 21.03, 21.03, 23.87, 19.54, 27.14)
    ..cubicTo(18.57, 29.27, 18.13, 31.39, 18, 34.58)
    ..lineTo(18, 73.42)
    ..cubicTo(18.13, 76.61, 18.57, 78.73, 19.54, 80.86)
    ..cubicTo(21.03, 84.13, 23.87, 86.97, 27.14, 88.46)
    ..cubicTo(29.27, 89.43, 31.39, 89.87, 34.58, 90)
    ..lineTo(73.42, 90)
    ..cubicTo(76.61, 89.87, 78.73, 89.43, 80.86, 88.46)
    ..cubicTo(84.13, 86.97, 86.97, 84.13, 88.46, 80.86)
    ..cubicTo(89.43, 78.73, 89.87, 76.61, 90, 73.42)
    ..lineTo(90, 34.58)
    ..cubicTo(89.87, 31.39, 89.43, 29.27, 88.46, 27.14)
    ..cubicTo(86.97, 23.87, 84.13, 21.03, 80.86, 19.54)
    ..cubicTo(78.73, 18.57, 76.61, 18.13, 73.42, 18)
    ..close();

  static final Shader tileFill = ui.Gradient.linear(
    const Offset(18, 18),
    const Offset(90, 90),
    const [Color(0xFF1F5E7A), Color(0xFF2F8F83)],
    const [0, 1],
  );

  /// Gradients for light and dark surfaces.
  static final Shader tailLight = ui.Gradient.linear(
    const Offset(25, 44),
    const Offset(83, 79),
    const [Color(0xFF1E5D79), Color(0xFF2B867C)],
    const [0, 1],
  );
  static final Shader finLight = ui.Gradient.linear(
    const Offset(25, 44),
    const Offset(52, 79),
    const [Color(0xFF1F5E7A), Color(0xFF2A748A)],
    const [0, 1],
  );
  static final Shader bellyLight = ui.Gradient.linear(
    const Offset(56, 44),
    const Offset(83, 79),
    const [Color(0xFF2F8F83), Color(0xFF3FA89A)],
    const [0, 1],
  );
  static final Shader bubbleLight = ui.Gradient.linear(
    const Offset(54, 21.5),
    const Offset(54, 50.5),
    const [Color(0xFFE09F3E), Color(0xFFC97B2B)],
    const [0, 1],
  );
  static final Shader tailDark = ui.Gradient.linear(
    const Offset(25, 44),
    const Offset(83, 79),
    const [Color(0xFF9AD3E2), Color(0xFFD6F4EE)],
    const [0, 1],
  );
  static final Shader finDark = ui.Gradient.linear(
    const Offset(25, 44),
    const Offset(52, 79),
    const [Color(0xFFEAF7FA), Color(0xFFCBEBF0)],
    const [0, 1],
  );
  static final Shader bellyDark = ui.Gradient.linear(
    const Offset(56, 44),
    const Offset(83, 79),
    const [Color(0xFFAADED7), Color(0xFFD6F4EE)],
    const [0, 1],
  );
  static final Shader bubbleDark = ui.Gradient.linear(
    const Offset(54, 21.5),
    const Offset(54, 50.5),
    const [Color(0xFFFFE199), Color(0xFFFFC866)],
    const [0, 1],
  );
}
