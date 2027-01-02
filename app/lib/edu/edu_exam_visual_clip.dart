// Pure-Dart offline visual question clip, ink-box trim, gray-paper background
// whitening, 4-corner projective perspective deskew, and answer-preserving
// question-clip binding engine for DSH-EDU.
//
// Operates directly on RGBA8888 Uint8List buffers with zero Flutter UI imports
// so it satisfies test/arch/import_direction_test.dart and runs identically in
// headless tests, isolates, and mobile/desktop pipelines.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'edu_exam_splitter.dart';

/// Upper pixel-count guardrail (~100 MiB RGBA) preventing OOM on malformed inputs.
const int kEduVisualClipMaxPixels = 25 * 1000 * 1000;

/// Schema version for serialized [EduVisualQuestionClip] metadata.
const int eduVisualClipSchemaVersion = 1;

// ---------------------------------------------------------------------------
// 1. Geometry & Pure-Dart RGBA Raster Buffer
// ---------------------------------------------------------------------------

/// 2D floating-point coordinate in pixel or normalized space.
final class EduPoint2D {
  const EduPoint2D(this.x, this.y);

  final double x;
  final double y;

  bool get isFinite => x.isFinite && y.isFinite;

  double distanceTo(EduPoint2D other) {
    final dx = x - other.x;
    final dy = y - other.y;
    return math.sqrt(dx * dx + dy * dy);
  }

  Map<String, Object?> toJson() => {'x': x, 'y': y};

  static EduPoint2D? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final rx = raw['x'];
    final ry = raw['y'];
    if (rx is! num || ry is! num) return null;
    final dx = rx.toDouble();
    final dy = ry.toDouble();
    if (!dx.isFinite || !dy.isFinite) return null;
    return EduPoint2D(dx, dy);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is EduPoint2D && x == other.x && y == other.y;

  @override
  int get hashCode => Object.hash(x == 0.0 ? 0.0 : x, y == 0.0 ? 0.0 : y);

  @override
  String toString() => 'EduPoint2D(${x.toStringAsFixed(2)}, ${y.toStringAsFixed(2)})';
}

/// Resolution-independent normalized rectangle in `[0.0, 1.0]` coordinates.
final class EduNormalizedRect {
  const EduNormalizedRect._({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  /// Constructs a clamped `[0.0, 1.0]` rectangle with `left + width <= 1.0`
  /// and `top + height <= 1.0`.
  factory EduNormalizedRect({
    required double left,
    required double top,
    required double width,
    required double height,
  }) {
    final l = _cleanUnit(left, 0.0);
    final t = _cleanUnit(top, 0.0);
    final w = (width.isFinite ? width : 0.0).clamp(0.0, math.max(0.0, 1.0 - l)).toDouble();
    final h = (height.isFinite ? height : 0.0).clamp(0.0, math.max(0.0, 1.0 - t)).toDouble();
    return EduNormalizedRect._(left: l, top: t, width: w, height: h);
  }

  /// Constructs a normalized rectangle from `(left, top, right, bottom)`,
  /// repairing inverted edges automatically.
  factory EduNormalizedRect.fromLTRB(double left, double top, double right, double bottom) {
    var l = _cleanUnit(left, 0.0);
    var t = _cleanUnit(top, 0.0);
    var r = _cleanUnit(right, 1.0);
    var b = _cleanUnit(bottom, 1.0);
    if (l > r) {
      final tmp = l;
      l = r;
      r = tmp;
    }
    if (t > b) {
      final tmp = t;
      t = b;
      b = tmp;
    }
    return EduNormalizedRect._(left: l, top: t, width: r - l, height: b - t);
  }

  /// Converts pixel coordinates `[left, right) × [top, bottom)` into normalized space.
  factory EduNormalizedRect.fromPixelBounds({
    required int left,
    required int top,
    required int right,
    required int bottom,
    required int imageWidth,
    required int imageHeight,
  }) {
    if (imageWidth <= 0 || imageHeight <= 0) {
      return const EduNormalizedRect._(left: 0, top: 0, width: 0, height: 0);
    }
    return EduNormalizedRect.fromLTRB(
      left / imageWidth,
      top / imageHeight,
      right / imageWidth,
      bottom / imageHeight,
    );
  }

  static const EduNormalizedRect full = EduNormalizedRect._(left: 0, top: 0, width: 1, height: 1);

  final double left;
  final double top;
  final double width;
  final double height;

  double get right => (left + width).clamp(0.0, 1.0);
  double get bottom => (top + height).clamp(0.0, 1.0);
  double get area => width * height;
  bool get isEmpty => width <= 1e-9 || height <= 1e-9;

  /// Maps this normalized rectangle into clamped pixel bounds `[left, left+width)`.
  ({int left, int top, int width, int height}) toPixelRect(int imageWidth, int imageHeight) {
    if (imageWidth <= 0 || imageHeight <= 0 || isEmpty) {
      return (left: 0, top: 0, width: 0, height: 0);
    }
    final x0 = (left * imageWidth).floor().clamp(0, imageWidth - 1);
    final y0 = (top * imageHeight).floor().clamp(0, imageHeight - 1);
    final x1 = (right * imageWidth).ceil().clamp(x0 + 1, imageWidth);
    final y1 = (bottom * imageHeight).ceil().clamp(y0 + 1, imageHeight);
    return (left: x0, top: y0, width: x1 - x0, height: y1 - y0);
  }

  /// True when the interior of this rectangle overlaps [other].
  bool intersects(EduNormalizedRect other) {
    if (isEmpty || other.isEmpty) return false;
    return left < other.right - 1e-9 &&
        right > other.left + 1e-9 &&
        top < other.bottom - 1e-9 &&
        bottom > other.top + 1e-9;
  }

  /// Intersection-over-Union in `[0.0, 1.0]`.
  double iou(EduNormalizedRect other) {
    if (!intersects(other)) return 0.0;
    final ix0 = math.max(left, other.left);
    final iy0 = math.max(top, other.top);
    final ix1 = math.min(right, other.right);
    final iy1 = math.min(bottom, other.bottom);
    final inter = math.max(0.0, ix1 - ix0) * math.max(0.0, iy1 - iy0);
    final union = area + other.area - inter;
    return union > 1e-12 ? (inter / union).clamp(0.0, 1.0) : 0.0;
  }

  Map<String, Object?> toJson() => {
    'left': _round6(left),
    'top': _round6(top),
    'width': _round6(width),
    'height': _round6(height),
  };

  static EduNormalizedRect? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final l = raw['left'];
    final t = raw['top'];
    final w = raw['width'];
    final h = raw['height'];
    if (l is! num || t is! num || w is! num || h is! num) return null;
    if (!l.isFinite || !t.isFinite || !w.isFinite || !h.isFinite) return null;
    return EduNormalizedRect(
      left: l.toDouble(),
      top: t.toDouble(),
      width: w.toDouble(),
      height: h.toDouble(),
    );
  }

  static int _q6(double v) => (v * 1e6).round();

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduNormalizedRect &&
          _q6(left) == _q6(other.left) &&
          _q6(top) == _q6(other.top) &&
          _q6(width) == _q6(other.width) &&
          _q6(height) == _q6(other.height);

  @override
  int get hashCode => Object.hash(_q6(left), _q6(top), _q6(width), _q6(height));

  @override
  String toString() =>
      'EduNormalizedRect(l:${left.toStringAsFixed(3)}, t:${top.toStringAsFixed(3)}, '
      'w:${width.toStringAsFixed(3)}, h:${height.toStringAsFixed(3)})';
}

bool _exceedsMaxPixels(int width, int height) =>
    width <= 0 ||
    height <= 0 ||
    width > kEduVisualClipMaxPixels ||
    height > kEduVisualClipMaxPixels ||
    width > kEduVisualClipMaxPixels ~/ height;

/// Pure-Dart RGBA8888 image buffer (`width * height * 4` bytes, row-major).
final class EduRasterImage {
  /// Validates dimensions, pixel budget, and byte length before copying [rgba].
  factory EduRasterImage({
    required int width,
    required int height,
    required Uint8List rgba,
  }) {
    if (width <= 0 || height <= 0) {
      throw ArgumentError('Image dimensions must be positive ($width x $height)');
    }
    if (_exceedsMaxPixels(width, height)) {
      throw ArgumentError('Image exceeds max pixel budget ($width x $height)');
    }
    final expectedBytes = width * height * 4;
    if (rgba.length != expectedBytes) {
      throw ArgumentError(
        'Expected $expectedBytes RGBA bytes for ${width}x$height, got ${rgba.length}',
      );
    }
    return EduRasterImage._owned(
      width: width,
      height: height,
      rgba: Uint8List.fromList(rgba),
    );
  }

  /// Internal zero-copy constructor for freshly allocated buffers owned by this library.
  EduRasterImage._owned({required this.width, required this.height, required this.rgba});

  /// Creates a solid-color RGBA image.
  factory EduRasterImage.filled({
    required int width,
    required int height,
    int r = 255,
    int g = 255,
    int b = 255,
    int a = 255,
  }) {
    if (_exceedsMaxPixels(width, height)) {
      throw ArgumentError('Invalid image dimensions ($width x $height)');
    }
    final rc = r.clamp(0, 255);
    final gc = g.clamp(0, 255);
    final bc = b.clamp(0, 255);
    final ac = a.clamp(0, 255);
    final buf = Uint8List(width * height * 4);
    for (var i = 0; i < buf.length; i += 4) {
      buf[i] = rc;
      buf[i + 1] = gc;
      buf[i + 2] = bc;
      buf[i + 3] = ac;
    }
    return EduRasterImage._owned(width: width, height: height, rgba: buf);
  }

  /// Builds an opaque RGBA image from single-channel grayscale luminance bytes.
  factory EduRasterImage.fromGrayscale({
    required int width,
    required int height,
    required Uint8List luma,
  }) {
    if (_exceedsMaxPixels(width, height)) {
      throw ArgumentError('Invalid image dimensions ($width x $height)');
    }
    final expectedPixels = width * height;
    if (luma.length != expectedPixels) {
      throw ArgumentError('Expected $expectedPixels grayscale bytes, got ${luma.length}');
    }
    final buf = Uint8List(expectedPixels * 4);
    for (var p = 0; p < luma.length; p++) {
      final v = luma[p];
      final off = p * 4;
      buf[off] = v;
      buf[off + 1] = v;
      buf[off + 2] = v;
      buf[off + 3] = 255;
    }
    return EduRasterImage._owned(width: width, height: height, rgba: buf);
  }

  final int width;
  final int height;
  final Uint8List rgba;

  int get pixelCount => width * height;

  /// BT.601 integer luminance (`0..255`) at `(x, y)`.
  int lumaAt(int x, int y) {
    final off = (y * width + x) * 4;
    return (77 * rgba[off] + 150 * rgba[off + 1] + 29 * rgba[off + 2]) >> 8;
  }

  /// Returns a freshly allocated `width * height` BT.601 grayscale buffer.
  Uint8List toGrayscaleLuma() {
    final out = Uint8List(width * height);
    for (var p = 0, off = 0; p < out.length; p++, off += 4) {
      out[p] = (77 * rgba[off] + 150 * rgba[off + 1] + 29 * rgba[off + 2]) >> 8;
    }
    return out;
  }

  /// Extracts a clamped pixel sub-rectangle `[left, left + cropWidth) × [top, top + cropHeight)`.
  EduRasterImage cropPixels({
    required int left,
    required int top,
    required int width,
    required int height,
  }) {
    final x0 = left.clamp(0, this.width - 1);
    final y0 = top.clamp(0, this.height - 1);
    final cw = width.clamp(1, this.width - x0);
    final ch = height.clamp(1, this.height - y0);
    final out = Uint8List(cw * ch * 4);
    final rowBytes = cw * 4;
    for (var y = 0; y < ch; y++) {
      final srcOff = ((y0 + y) * this.width + x0) * 4;
      final dstOff = y * rowBytes;
      out.setRange(dstOff, dstOff + rowBytes, rgba, srcOff);
    }
    return EduRasterImage._owned(width: cw, height: ch, rgba: out);
  }

  /// Returns a copy with all normalized [regions] painted clean paper white
  /// (used to scrub answer boxes out of student-facing visual question clips).
  EduRasterImage maskRegionsWhite(
    Iterable<EduNormalizedRect> regions, {
    int fillValue = 255,
  }) {
    final list = [
      for (final r in regions)
        if (!r.isEmpty) r,
    ];
    if (list.isEmpty) return this;
    final copy = Uint8List.fromList(rgba);
    final v = fillValue.clamp(0, 255);
    for (final rect in list) {
      final px = rect.toPixelRect(width, height);
      for (var y = px.top; y < px.top + px.height; y++) {
        var off = (y * width + px.left) * 4;
        for (var x = 0; x < px.width; x++, off += 4) {
          copy[off] = v;
          copy[off + 1] = v;
          copy[off + 2] = v;
          copy[off + 3] = 255;
        }
      }
    }
    return EduRasterImage._owned(width: width, height: height, rgba: copy);
  }

  /// Deterministic SHA-256 hex digest incorporating dimensions and RGBA bytes.
  String sha256Hex() {
    final header = Uint8List(8);
    ByteData.sublistView(header)
      ..setUint32(0, width)
      ..setUint32(4, height);
    final sink = _DigestSink();
    final conv = sha256.startChunkedConversion(sink);
    conv.add(header);
    conv.add(rgba);
    conv.close();
    return sink.digest.toString();
  }
}

final class _DigestSink implements Sink<Digest> {
  Digest? _digest;
  Digest get digest => _digest!;
  @override
  void add(Digest data) => _digest = data;
  @override
  void close() {}
}

// ---------------------------------------------------------------------------
// 2. Adaptive Ink-Box Detection & Margin Trimming
// ---------------------------------------------------------------------------

/// Result of detecting dark ink boundaries inside a scanned/photographed page.
final class EduInkBoundsResult {
  const EduInkBoundsResult({
    required this.hasInk,
    required this.pixelLeft,
    required this.pixelTop,
    required this.pixelRight,
    required this.pixelBottom,
    required this.normalizedRect,
    required this.thresholdUsed,
    required this.backgroundLuma,
    required this.inkPixelCount,
  });

  final bool hasInk;
  final int pixelLeft;
  final int pixelTop;
  final int pixelRight;
  final int pixelBottom;
  final EduNormalizedRect normalizedRect;

  /// Effective luminance threshold below which pixels were classified as ink.
  final int thresholdUsed;

  /// Estimated global paper background luminance (85th percentile).
  final int backgroundLuma;

  final int inkPixelCount;

  int get pixelWidth => math.max(0, pixelRight - pixelLeft);
  int get pixelHeight => math.max(0, pixelBottom - pixelTop);
}

/// Result of trimming excess white/gray margins around a question's ink box.
final class EduTrimmedQuestionClip {
  const EduTrimmedQuestionClip({
    required this.image,
    required this.normalizedRect,
    required this.inkBounds,
    required this.trimmed,
  });

  final EduRasterImage image;
  final EduNormalizedRect normalizedRect;
  final EduInkBoundsResult inkBounds;
  final bool trimmed;
}

Uint8List? _regionMask(int width, int height, List<EduNormalizedRect> regions) {
  Uint8List? mask;
  for (final rect in regions) {
    if (rect.isEmpty) continue;
    mask ??= Uint8List(width * height);
    final px = rect.toPixelRect(width, height);
    for (var y = px.top; y < px.top + px.height; y++) {
      final start = y * width + px.left;
      mask.fillRange(start, start + px.width, 1);
    }
  }
  return mask;
}

/// Detects the tight bounding box of dark ink inside [image] while ignoring
/// uneven gray paper shadows and thin outer scan borders.
///
/// Uses a coarse 2D local-background surface (85th-percentile tile luminance)
/// plus Otsu thresholding on the darkness residual `(localBg - luma)` so
/// shadowed paper stays classified as background while ink inside shadows is
/// still cleanly detected.
EduInkBoundsResult detectInkBounds(
  EduRasterImage image, {
  double borderIgnoreRatio = 0.02,
  double minRowInkFraction = 0.002,
  double minColInkFraction = 0.002,
  int? overrideThreshold,
  List<EduNormalizedRect> ignoreRegions = const [],
}) {
  final w = image.width;
  final h = image.height;
  final luma = image.toGrayscaleLuma();

  final ignoredMask = _regionMask(w, h, ignoreRegions);

  final safeBorder = borderIgnoreRatio.isFinite ? borderIgnoreRatio.clamp(0.0, 0.2) : 0.02;
  final marginX = w >= 24 ? (w * safeBorder).floor().clamp(0, (w - 4) ~/ 2) : 0;
  final marginY = h >= 24 ? (h * safeBorder).floor().clamp(0, (h - 4) ~/ 2) : 0;
  final roiLeft = marginX;
  final roiTop = marginY;
  final roiRight = w - marginX;
  final roiBottom = h - marginY;
  final roiW = roiRight - roiLeft;
  final roiH = roiBottom - roiTop;

  // Global background estimate (p85) inside ROI (excluding ignored regions).
  final hist = Int32List(256);
  var roiCount = 0;
  for (var y = roiTop; y < roiBottom; y++) {
    final rowOff = y * w;
    for (var x = roiLeft; x < roiRight; x++) {
      if (ignoredMask != null && ignoredMask[rowOff + x] != 0) continue;
      hist[luma[rowOff + x]]++;
      roiCount++;
    }
  }
  final bgLuma = _histogramPercentile(hist, roiCount, 0.85);

  final Uint8List inkMask = Uint8List(w * h);
  var totalInk = 0;
  final int thresholdUsed;

  if (overrideThreshold != null) {
    thresholdUsed = overrideThreshold.clamp(0, 255);
    for (var y = roiTop; y < roiBottom; y++) {
      final rowOff = y * w;
      for (var x = roiLeft; x < roiRight; x++) {
        if (ignoredMask != null && ignoredMask[rowOff + x] != 0) continue;
        if (luma[rowOff + x] < thresholdUsed) {
          inkMask[rowOff + x] = 1;
          totalInk++;
        }
      }
    }
  } else {
    // Build smooth local paper-background field so shadows do not trigger false ink.
    final grid = _LocalBackgroundGrid.fromLuma(
      luma: luma,
      width: w,
      height: h,
      roiLeft: roiLeft,
      roiTop: roiTop,
      roiRight: roiRight,
      roiBottom: roiBottom,
      globalBgFloor: bgLuma,
      ignoredMask: ignoredMask,
    );

    final residualHist = Int32List(256);
    var maxDelta = 0;
    for (var y = roiTop; y < roiBottom; y++) {
      final rowOff = y * w;
      for (var x = roiLeft; x < roiRight; x++) {
        if (ignoredMask != null && ignoredMask[rowOff + x] != 0) continue;
        final localBg = grid.sampleLuma(x, y);
        final delta = (localBg - luma[rowOff + x]).round().clamp(0, 255);
        residualHist[delta]++;
        if (delta > maxDelta) maxDelta = delta;
      }
    }

    // Flat/blank page guard: no pixel significantly darker than local paper.
    if (maxDelta < 24) {
      return EduInkBoundsResult(
        hasInk: false,
        pixelLeft: 0,
        pixelTop: 0,
        pixelRight: 0,
        pixelBottom: 0,
        normalizedRect: EduNormalizedRect(left: 0, top: 0, width: 0, height: 0),
        thresholdUsed: math.max(0, bgLuma - 28),
        backgroundLuma: bgLuma,
        inkPixelCount: 0,
      );
    }

    final otsuDelta = _otsuThreshold(residualHist, roiCount);
    final deltaThreshold = otsuDelta.clamp(28, 110);
    thresholdUsed = (bgLuma - deltaThreshold).clamp(0, 255);

    for (var y = roiTop; y < roiBottom; y++) {
      final rowOff = y * w;
      for (var x = roiLeft; x < roiRight; x++) {
        if (ignoredMask != null && ignoredMask[rowOff + x] != 0) continue;
        final localBg = grid.sampleLuma(x, y);
        if (localBg - luma[rowOff + x] > deltaThreshold) {
          inkMask[rowOff + x] = 1;
          totalInk++;
        }
      }
    }
  }

  if (totalInk == 0) {
    return EduInkBoundsResult(
      hasInk: false,
      pixelLeft: 0,
      pixelTop: 0,
      pixelRight: 0,
      pixelBottom: 0,
      normalizedRect: EduNormalizedRect(left: 0, top: 0, width: 0, height: 0),
      thresholdUsed: thresholdUsed,
      backgroundLuma: bgLuma,
      inkPixelCount: 0,
    );
  }

  final safeMinRowFraction = minRowInkFraction.isFinite ? math.max(0.0, minRowInkFraction) : 0.002;
  final safeMinColFraction = minColInkFraction.isFinite ? math.max(0.0, minColInkFraction) : 0.002;
  final minRowPixels = math.max(1, (roiW * safeMinRowFraction).floor());
  final minColPixels = math.max(1, (roiH * safeMinColFraction).floor());

  var top = -1;
  var bottom = -1;
  for (var y = roiTop; y < roiBottom; y++) {
    final rowOff = y * w;
    var count = 0;
    for (var x = roiLeft; x < roiRight; x++) {
      count += inkMask[rowOff + x];
    }
    if (count >= minRowPixels) {
      if (top < 0) top = y;
      bottom = y + 1;
    }
  }

  if (top < 0 || bottom <= top) {
    return EduInkBoundsResult(
      hasInk: false,
      pixelLeft: 0,
      pixelTop: 0,
      pixelRight: 0,
      pixelBottom: 0,
      normalizedRect: EduNormalizedRect(left: 0, top: 0, width: 0, height: 0),
      thresholdUsed: thresholdUsed,
      backgroundLuma: bgLuma,
      inkPixelCount: totalInk,
    );
  }

  var left = -1;
  var right = -1;
  for (var x = roiLeft; x < roiRight; x++) {
    var count = 0;
    for (var y = top; y < bottom; y++) {
      count += inkMask[y * w + x];
    }
    if (count >= minColPixels) {
      if (left < 0) left = x;
      right = x + 1;
    }
  }

  if (left < 0 || right <= left) {
    return EduInkBoundsResult(
      hasInk: false,
      pixelLeft: 0,
      pixelTop: 0,
      pixelRight: 0,
      pixelBottom: 0,
      normalizedRect: EduNormalizedRect(left: 0, top: 0, width: 0, height: 0),
      thresholdUsed: thresholdUsed,
      backgroundLuma: bgLuma,
      inkPixelCount: totalInk,
    );
  }

  return EduInkBoundsResult(
    hasInk: true,
    pixelLeft: left,
    pixelTop: top,
    pixelRight: right,
    pixelBottom: bottom,
    normalizedRect: EduNormalizedRect.fromPixelBounds(
      left: left,
      top: top,
      right: right,
      bottom: bottom,
      imageWidth: w,
      imageHeight: h,
    ),
    thresholdUsed: thresholdUsed,
    backgroundLuma: bgLuma,
    inkPixelCount: totalInk,
  );
}

/// Crops excess white/gray margins around detected question ink with
/// configurable padding ([padRatio], [minPadPixels]), returning both the
/// cropped buffer and its resolution-independent [EduNormalizedRect].
EduTrimmedQuestionClip trimQuestionMargins(
  EduRasterImage image, {
  double padRatio = 0.04,
  int minPadPixels = 4,
  double borderIgnoreRatio = 0.02,
  double minRowInkFraction = 0.002,
  double minColInkFraction = 0.002,
  int? overrideThreshold,
  List<EduNormalizedRect> ignoreRegions = const [],
}) {
  final bounds = detectInkBounds(
    image,
    borderIgnoreRatio: borderIgnoreRatio,
    minRowInkFraction: minRowInkFraction,
    minColInkFraction: minColInkFraction,
    overrideThreshold: overrideThreshold,
    ignoreRegions: ignoreRegions,
  );
  if (!bounds.hasInk) {
    return EduTrimmedQuestionClip(
      image: image,
      normalizedRect: EduNormalizedRect.full,
      inkBounds: bounds,
      trimmed: false,
    );
  }

  final safePadRatio = padRatio.isFinite ? padRatio.clamp(0.0, 0.5) : 0.04;
  final safeMinPad = math.max(0, minPadPixels);
  final padX = math.max(safeMinPad, (bounds.pixelWidth * safePadRatio).round());
  final padY = math.max(safeMinPad, (bounds.pixelHeight * safePadRatio).round());

  final cropLeft = (bounds.pixelLeft - padX).clamp(0, image.width - 1);
  final cropTop = (bounds.pixelTop - padY).clamp(0, image.height - 1);
  final cropRight = (bounds.pixelRight + padX).clamp(cropLeft + 1, image.width);
  final cropBottom = (bounds.pixelBottom + padY).clamp(cropTop + 1, image.height);
  final cropW = cropRight - cropLeft;
  final cropH = cropBottom - cropTop;

  final normRect = EduNormalizedRect.fromPixelBounds(
    left: cropLeft,
    top: cropTop,
    right: cropRight,
    bottom: cropBottom,
    imageWidth: image.width,
    imageHeight: image.height,
  );
  final trimmed = cropLeft > 0 || cropTop > 0 || cropRight < image.width || cropBottom < image.height;
  final cropped = trimmed
      ? image.cropPixels(left: cropLeft, top: cropTop, width: cropW, height: cropH)
      : image;

  return EduTrimmedQuestionClip(
    image: cropped,
    normalizedRect: normRect,
    inkBounds: bounds,
    trimmed: trimmed,
  );
}

// ---------------------------------------------------------------------------
// 3. Gray-Paper Background Whitening & Contrast Normalization
// ---------------------------------------------------------------------------

/// Lifts uneven gray phone-photo paper background to crisp printable white
/// while stretching dark ink contrast and preserving faint pencil/diagram lines
/// and colored annotations.
EduRasterImage whitenPaperBackground(
  EduRasterImage image, {
  int targetPaperWhite = 252,
  double inkGamma = 1.15,
  double preserveFaintFloor = 0.14,
  bool monochrome = false,
  List<EduNormalizedRect> ignoreRegions = const [],
}) {
  final w = image.width;
  final h = image.height;
  final whiteTarget = targetPaperWhite.clamp(220, 255).toDouble();
  final gamma = inkGamma.isFinite ? inkGamma.clamp(0.5, 2.5) : 1.15;
  final whiteCut = (1.0 - (preserveFaintFloor.isFinite ? preserveFaintFloor.clamp(0.04, 0.35) : 0.14)).clamp(0.55, 0.96);

  final ignoredMask = _regionMask(w, h, ignoreRegions);
  final bgGrid = _LocalBackgroundGrid.fromRgba(
    rgba: image.rgba,
    width: w,
    height: h,
    ignoredMask: ignoredMask,
  );
  final out = Uint8List(image.rgba.length);

  int mapChannel(int value, double localBg) {
    final safeBg = math.max(64.0, localBg);
    final ratio = (value / safeBg).clamp(0.0, 1.0);
    if (ratio >= whiteCut) {
      // Smoothly lift paper tones right up to printable white.
      final t = ((ratio - whiteCut) / (1.0 - whiteCut)).clamp(0.0, 1.0);
      final lifted = whiteTarget + (255.0 - whiteTarget) * t;
      return lifted.round().clamp(0, 255);
    }
    final normalized = (ratio / whiteCut).clamp(0.0, 1.0);
    final stretched = math.pow(normalized, gamma).toDouble();
    return (stretched * whiteTarget).round().clamp(0, 255);
  }

  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final off = (y * w + x) * 4;
      final bg = bgGrid.sampleRgb(x, y);
      final r = mapChannel(image.rgba[off], bg.$1);
      final g = mapChannel(image.rgba[off + 1], bg.$2);
      final b = mapChannel(image.rgba[off + 2], bg.$3);
      if (monochrome) {
        final gray = (77 * r + 150 * g + 29 * b) >> 8;
        out[off] = gray;
        out[off + 1] = gray;
        out[off + 2] = gray;
      } else {
        out[off] = r;
        out[off + 1] = g;
        out[off + 2] = b;
      }
      out[off + 3] = image.rgba[off + 3];
    }
  }

  return EduRasterImage._owned(width: w, height: h, rgba: out);
}

// ---------------------------------------------------------------------------
// 4. 4-Corner Projective Perspective Deskew (Exact 8x8 DLT Solver)
// ---------------------------------------------------------------------------

/// Four document corners in clockwise order `(topLeft, topRight, bottomRight, bottomLeft)`.
final class EduPaperQuad {
  const EduPaperQuad({
    required this.topLeft,
    required this.topRight,
    required this.bottomRight,
    required this.bottomLeft,
  });

  final EduPoint2D topLeft;
  final EduPoint2D topRight;
  final EduPoint2D bottomRight;
  final EduPoint2D bottomLeft;

  List<EduPoint2D> get corners => [topLeft, topRight, bottomRight, bottomLeft];

  /// Signed shoelace area (positive for clockwise in image coordinates where +y is down).
  double get signedArea {
    final pts = corners;
    var sum = 0.0;
    for (var i = 0; i < 4; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % 4];
      sum += a.x * b.y - b.x * a.y;
    }
    return 0.5 * sum;
  }

  /// True iff all coordinates are finite, edges are non-zero, and the quad is
  /// strictly convex in clockwise image order (`+y` down, `signedArea > 0`),
  /// rejecting collinear, concave, counter-clockwise, duplicate-vertex, and
  /// bowtie quads.
  bool get isValid => _isStrictlyConvexQuad(corners, requireClockwise: true) && signedArea >= 1e-3;

  /// Estimates a natural target pixel rectangle `(width, height)` from opposing
  /// quad edge lengths, scaled proportionally within [maxDimension].
  ({int width, int height}) estimateOutputSize({int maxDimension = 2048}) {
    final topW = topLeft.distanceTo(topRight);
    final bottomW = bottomLeft.distanceTo(bottomRight);
    final leftH = topLeft.distanceTo(bottomLeft);
    final rightH = topRight.distanceTo(bottomRight);

    var estW = math.max(topW, bottomW);
    var estH = math.max(leftH, rightH);
    if (!estW.isFinite || estW < 1.0) estW = 1.0;
    if (!estH.isFinite || estH < 1.0) estH = 1.0;

    final cap = math.max(1, maxDimension).toDouble();
    final longest = math.max(estW, estH);
    if (longest > cap) {
      final scale = cap / longest;
      estW *= scale;
      estH *= scale;
    }
    return (
      width: math.max(1, estW.round()),
      height: math.max(1, estH.round()),
    );
  }

  Map<String, Object?> toJson() => {
    'topLeft': topLeft.toJson(),
    'topRight': topRight.toJson(),
    'bottomRight': bottomRight.toJson(),
    'bottomLeft': bottomLeft.toJson(),
  };

  static EduPaperQuad? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final tl = EduPoint2D.tryFromJson(raw['topLeft']);
    final tr = EduPoint2D.tryFromJson(raw['topRight']);
    final br = EduPoint2D.tryFromJson(raw['bottomRight']);
    final bl = EduPoint2D.tryFromJson(raw['bottomLeft']);
    if (tl == null || tr == null || br == null || bl == null) return null;
    return EduPaperQuad(topLeft: tl, topRight: tr, bottomRight: br, bottomLeft: bl);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduPaperQuad &&
          topLeft == other.topLeft &&
          topRight == other.topRight &&
          bottomRight == other.bottomRight &&
          bottomLeft == other.bottomLeft;

  @override
  int get hashCode => Object.hash(topLeft, topRight, bottomRight, bottomLeft);
}

/// 3×3 projective transformation matrix (row-major; normalized so `h22 = 1`
/// when `|h22| > 1e-6`, otherwise normalized to unit Frobenius norm).
final class EduHomography3x3 {
  const EduHomography3x3(this.values) : assert(values.length == 9);

  final List<double> values;

  /// Applies the projective transform `p -> (x'/w', y'/w')`, returning `null`
  /// if the homogeneous denominator vanishes.
  EduPoint2D? transform(EduPoint2D p) {
    final w = values[6] * p.x + values[7] * p.y + values[8];
    if (!w.isFinite || w.abs() < 1e-12) return null;
    final nx = (values[0] * p.x + values[1] * p.y + values[2]) / w;
    final ny = (values[3] * p.x + values[4] * p.y + values[5]) / w;
    if (!nx.isFinite || !ny.isFinite) return null;
    return EduPoint2D(nx, ny);
  }
}

/// Result of rectifying a photographed document quad via projective deskew.
final class EduDeskewResult {
  const EduDeskewResult({
    required this.image,
    required this.homographyDstToSrc,
    required this.sourceQuad,
    required this.outputWidth,
    required this.outputHeight,
  });

  final EduRasterImage image;
  final EduHomography3x3 homographyDstToSrc;
  final EduPaperQuad sourceQuad;
  final int outputWidth;
  final int outputHeight;
}

/// Solves the exact 3×3 projective homography mapping 4 source points [src]
/// to 4 destination points [dst] via Hartley isotropic point normalization
/// followed by 8×8 Gaussian elimination with partial pivoting.
///
/// Normalizing both point sets to centroid `(0, 0)` and mean radius `sqrt(2)`
/// guarantees `h_norm[8] != 0` for every strictly convex quad pair (even when
/// the unnormalized vanishing line passes through `(0, 0)`) and keeps matrix
/// conditioning O(1). Returns `null` for degenerate, collinear, concave, or
/// singular quads.
EduHomography3x3? solveHomography3x3(List<EduPoint2D> src, List<EduPoint2D> dst) {
  if (src.length != 4 || dst.length != 4) return null;
  if (!_isStrictlyConvexQuad(src) || !_isStrictlyConvexQuad(dst)) return null;

  final normSrc = _hartleyNormalize(src);
  final normDst = _hartleyNormalize(dst);
  if (normSrc == null || normDst == null) return null;

  final sPts = normSrc.points;
  final dPts = normDst.points;

  // Build augmented 8x9 linear system A*h = b in normalized coordinates (h22 = 1.0).
  final mat = List<List<double>>.generate(8, (_) => List<double>.filled(9, 0.0));
  for (var i = 0; i < 4; i++) {
    final x = sPts[i].x;
    final y = sPts[i].y;
    final u = dPts[i].x;
    final v = dPts[i].y;

    final r0 = mat[2 * i];
    r0[0] = x;
    r0[1] = y;
    r0[2] = 1.0;
    r0[6] = -u * x;
    r0[7] = -u * y;
    r0[8] = u;

    final r1 = mat[2 * i + 1];
    r1[3] = x;
    r1[4] = y;
    r1[5] = 1.0;
    r1[6] = -v * x;
    r1[7] = -v * y;
    r1[8] = v;
  }

  // Forward elimination with partial pivoting.
  for (var col = 0; col < 8; col++) {
    var pivotRow = col;
    var pivotAbs = mat[col][col].abs();
    for (var row = col + 1; row < 8; row++) {
      final candidate = mat[row][col].abs();
      if (candidate > pivotAbs) {
        pivotAbs = candidate;
        pivotRow = row;
      }
    }
    if (!pivotAbs.isFinite || pivotAbs < 1e-10) return null;
    if (pivotRow != col) {
      final tmp = mat[col];
      mat[col] = mat[pivotRow];
      mat[pivotRow] = tmp;
    }
    final pivotVal = mat[col][col];
    for (var row = col + 1; row < 8; row++) {
      final factor = mat[row][col] / pivotVal;
      if (factor == 0.0) continue;
      mat[row][col] = 0.0;
      for (var k = col + 1; k < 9; k++) {
        mat[row][k] -= factor * mat[col][k];
      }
    }
  }

  // Back substitution in normalized coordinates.
  final hNorm = List<double>.filled(9, 0.0);
  hNorm[8] = 1.0;
  for (var row = 7; row >= 0; row--) {
    var sum = mat[row][8];
    for (var col = row + 1; col < 8; col++) {
      sum -= mat[row][col] * hNorm[col];
    }
    final denom = mat[row][row];
    if (!denom.isFinite || denom.abs() < 1e-12) return null;
    final val = sum / denom;
    if (!val.isFinite) return null;
    hNorm[row] = val;
  }

  // Un-normalize: H = T_dst^-1 * H_norm * T_src.
  final rawH = _mulMat3(_mulMat3(normDst.inverseMatrix, hNorm), normSrc.matrix);
  for (final v in rawH) {
    if (!v.isFinite) return null;
  }

  final List<double> h;
  if (rawH[8].abs() > 1e-6) {
    final inv = 1.0 / rawH[8];
    h = [for (final v in rawH) v * inv];
    h[8] = 1.0;
  } else {
    var sqSum = 0.0;
    for (final v in rawH) {
      sqSum += v * v;
    }
    final norm = math.sqrt(sqSum);
    if (!norm.isFinite || norm < 1e-12) return null;
    final inv = 1.0 / norm;
    h = [for (final v in rawH) v * inv];
  }

  final homography = EduHomography3x3(List<double>.unmodifiable(h));
  // Verify numerical fidelity at all 4 correspondences.
  for (var i = 0; i < 4; i++) {
    final mapped = homography.transform(src[i]);
    if (mapped == null || mapped.distanceTo(dst[i]) > 1e-3) return null;
  }
  return homography;
}

/// Rectifies the 4-corner document region [quad] inside [image] into an
/// axis-aligned rectangle using exact inverse homography and bilinear pixel
/// interpolation. Returns `null` if [quad] is degenerate/non-convex or output
/// exceeds pixel limits.
EduDeskewResult? deskewPaperQuad(
  EduRasterImage image,
  EduPaperQuad quad, {
  int? outputWidth,
  int? outputHeight,
  int maxOutputDimension = 2048,
}) {
  if (!quad.isValid) return null;

  final estimated = quad.estimateOutputSize(maxDimension: maxOutputDimension);
  final outW = (outputWidth ?? estimated.width).clamp(2, math.max(2, maxOutputDimension)).toInt();
  final outH = (outputHeight ?? estimated.height).clamp(2, math.max(2, maxOutputDimension)).toInt();
  if (_exceedsMaxPixels(outW, outH)) return null;

  final dstCorners = <EduPoint2D>[
    const EduPoint2D(0.0, 0.0),
    EduPoint2D((outW - 1).toDouble(), 0.0),
    EduPoint2D((outW - 1).toDouble(), (outH - 1).toDouble()),
    EduPoint2D(0.0, (outH - 1).toDouble()),
  ];

  // Solve inverse mapping dst -> src for hole-free bilinear resampling.
  final invH = solveHomography3x3(dstCorners, quad.corners);
  if (invH == null) return null;

  final hv = invH.values;
  final h00 = hv[0], h01 = hv[1], h02 = hv[2];
  final h10 = hv[3], h11 = hv[4], h12 = hv[5];
  final h20 = hv[6], h21 = hv[7], h22 = hv[8];

  final srcW = image.width;
  final srcH = image.height;
  final srcRgba = image.rgba;
  final out = Uint8List(outW * outH * 4);

  for (var oy = 0; oy < outH; oy++) {
    final dy = oy.toDouble();
    final rowX0 = h01 * dy + h02;
    final rowY0 = h11 * dy + h12;
    final rowW0 = h21 * dy + h22;
    final outRowOff = oy * outW * 4;

    for (var ox = 0; ox < outW; ox++) {
      final dx = ox.toDouble();
      final denom = h20 * dx + rowW0;
      final outOff = outRowOff + ox * 4;

      if (!denom.isFinite || denom.abs() < 1e-12) {
        out[outOff] = 255;
        out[outOff + 1] = 255;
        out[outOff + 2] = 255;
        out[outOff + 3] = 255;
        continue;
      }

      final sx = (h00 * dx + rowX0) / denom;
      final sy = (h10 * dx + rowY0) / denom;

      // Reject clearly out-of-bounds or non-finite samples cleanly with white fill;
      // clamp tiny sub-pixel boundary jitter within [-0.5, src - 0.5].
      if (!sx.isFinite || !sy.isFinite || sx < -0.5 || sy < -0.5 || sx > srcW - 0.5 || sy > srcH - 0.5) {
        out[outOff] = 255;
        out[outOff + 1] = 255;
        out[outOff + 2] = 255;
        out[outOff + 3] = 255;
        continue;
      }

      final csx = sx.clamp(0.0, (srcW - 1).toDouble());
      final csy = sy.clamp(0.0, (srcH - 1).toDouble());
      final x0 = csx.floor();
      final y0 = csy.floor();
      final x1 = math.min(x0 + 1, srcW - 1);
      final y1 = math.min(y0 + 1, srcH - 1);
      final fx = csx - x0;
      final fy = csy - y0;
      final w00 = (1.0 - fx) * (1.0 - fy);
      final w10 = fx * (1.0 - fy);
      final w01 = (1.0 - fx) * fy;
      final w11 = fx * fy;

      final o00 = (y0 * srcW + x0) * 4;
      final o10 = (y0 * srcW + x1) * 4;
      final o01 = (y1 * srcW + x0) * 4;
      final o11 = (y1 * srcW + x1) * 4;

      for (var c = 0; c < 4; c++) {
        final v = w00 * srcRgba[o00 + c] + w10 * srcRgba[o10 + c] + w01 * srcRgba[o01 + c] + w11 * srcRgba[o11 + c];
        out[outOff + c] = v.round().clamp(0, 255);
      }
    }
  }

  return EduDeskewResult(
    image: EduRasterImage._owned(width: outW, height: outH, rgba: out),
    homographyDstToSrc: invH,
    sourceQuad: quad,
    outputWidth: outW,
    outputHeight: outH,
  );
}

// ---------------------------------------------------------------------------
// 5. Answer-Preserving Visual Question Clip Model & Pipeline
// ---------------------------------------------------------------------------

final RegExp _sha256HexPattern = RegExp(r'^[0-9a-fA-F]{64}$');

/// Resolution-independent visual question crop metadata linked to an
/// [EduParsedQuestion]. Strictly never stores `maskedAnswer` or explanations.
final class EduVisualQuestionClip {
  EduVisualQuestionClip({
    required String questionId,
    required this.pageNumber,
    required this.cropRect,
    String? cropAssetSha256,
    this.sourceDeskewQuad,
    this.whitened = false,
    this.answerRegionExcluded = false,
    List<EduNormalizedRect> excludedAnswerRects = const [],
    String? pageLabel,
  }) : questionId = questionId.trim(),
       cropAssetSha256 = _normalizeOptionalSha256(cropAssetSha256),
       pageLabel = _normalizeOptionalText(pageLabel),
       excludedAnswerRects = List<EduNormalizedRect>.unmodifiable(excludedAnswerRects) {
    if (this.questionId.isEmpty) {
      throw ArgumentError.value(questionId, 'questionId', 'Must not be empty');
    }
    if (pageNumber < 1) {
      throw ArgumentError.value(pageNumber, 'pageNumber', 'Must be >= 1');
    }
    if (cropRect.isEmpty) {
      throw ArgumentError.value(cropRect, 'cropRect', 'Must not be empty');
    }
    if (sourceDeskewQuad != null && !sourceDeskewQuad!.isValid) {
      throw ArgumentError.value(sourceDeskewQuad, 'sourceDeskewQuad', 'Must be a valid clockwise convex quad');
    }
  }

  static String? _normalizeOptionalSha256(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (!_sha256HexPattern.hasMatch(trimmed)) {
      throw ArgumentError.value(raw, 'cropAssetSha256', 'Must be a 64-character hex SHA-256 digest');
    }
    return trimmed.toLowerCase();
  }

  static String? _normalizeOptionalText(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  final String questionId;
  final int pageNumber;
  final EduNormalizedRect cropRect;
  final String? cropAssetSha256;
  final EduPaperQuad? sourceDeskewQuad;
  final bool whitened;

  /// Explicitly attests that any overlapping answer-key region has been
  /// excluded/masked from the student-facing visual crop.
  final bool answerRegionExcluded;

  /// Normalized source-page answer coordinates excluded from the student view
  /// (geometry only — never carries answer text).
  final List<EduNormalizedRect> excludedAnswerRects;

  final String? pageLabel;

  Map<String, Object?> toJson() => {
    'v': eduVisualClipSchemaVersion,
    'questionId': questionId,
    'pageNumber': pageNumber,
    'cropRect': cropRect.toJson(),
    if (cropAssetSha256 != null && cropAssetSha256!.trim().isNotEmpty) 'cropAssetSha256': cropAssetSha256!.trim(),
    if (sourceDeskewQuad != null) 'sourceDeskewQuad': sourceDeskewQuad!.toJson(),
    'whitened': whitened,
    'answerRegionExcluded': answerRegionExcluded,
    if (excludedAnswerRects.isNotEmpty)
      'excludedAnswerRects': [for (final r in excludedAnswerRects) r.toJson()],
    if (pageLabel != null && pageLabel!.trim().isNotEmpty) 'pageLabel': pageLabel!.trim(),
  };

  String toJsonString() => jsonEncode(toJson());

  static EduVisualQuestionClip? tryFromJson(Object? raw) {
    if (raw is! Map) return null;

    final rawVersion = raw['v'];
    if (rawVersion != null && rawVersion != eduVisualClipSchemaVersion) return null;

    final rawQid = raw['questionId'];
    final qid = rawQid is String ? rawQid.trim() : '';
    if (qid.isEmpty) return null;

    final rawPage = raw['pageNumber'];
    final pageNumber = rawPage is int
        ? rawPage
        : (rawPage is num && rawPage.isFinite ? rawPage.toInt() : 0);
    if (pageNumber < 1) return null;

    final rect = EduNormalizedRect.tryFromJson(raw['cropRect']);
    if (rect == null || rect.isEmpty) return null;

    String? sha;
    final rawSha = raw['cropAssetSha256'];
    if (rawSha != null) {
      if (rawSha is! String) return null;
      final trimmedSha = rawSha.trim();
      if (trimmedSha.isNotEmpty) {
        if (!_sha256HexPattern.hasMatch(trimmedSha)) return null;
        sha = trimmedSha.toLowerCase();
      }
    }

    final rawLabel = raw['pageLabel'];
    final label = rawLabel is String && rawLabel.trim().isNotEmpty ? rawLabel.trim() : null;

    final excluded = <EduNormalizedRect>[];
    if (raw['excludedAnswerRects'] case final List rawList) {
      for (final item in rawList) {
        final parsed = EduNormalizedRect.tryFromJson(item);
        if (parsed != null && !parsed.isEmpty) excluded.add(parsed);
      }
    }

    EduPaperQuad? parsedQuad;
    if (raw['sourceDeskewQuad'] != null) {
      parsedQuad = EduPaperQuad.tryFromJson(raw['sourceDeskewQuad']);
      if (parsedQuad == null || !parsedQuad.isValid) return null;
    }

    return EduVisualQuestionClip(
      questionId: qid,
      pageNumber: pageNumber,
      cropRect: rect,
      cropAssetSha256: sha,
      sourceDeskewQuad: parsedQuad,
      whitened: raw['whitened'] == true,
      answerRegionExcluded: raw['answerRegionExcluded'] == true,
      excludedAnswerRects: excluded,
      pageLabel: label,
    );
  }

  static EduVisualQuestionClip? tryFromJsonString(String raw) {
    try {
      return tryFromJson(jsonDecode(raw));
    } on FormatException {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduVisualQuestionClip &&
          questionId == other.questionId &&
          pageNumber == other.pageNumber &&
          cropRect == other.cropRect &&
          cropAssetSha256 == other.cropAssetSha256 &&
          sourceDeskewQuad == other.sourceDeskewQuad &&
          whitened == other.whitened &&
          answerRegionExcluded == other.answerRegionExcluded &&
          pageLabel == other.pageLabel &&
          _listEquals(excludedAnswerRects, other.excludedAnswerRects);

  @override
  int get hashCode => Object.hash(
    questionId,
    pageNumber,
    cropRect,
    cropAssetSha256,
    sourceDeskewQuad,
    whitened,
    answerRegionExcluded,
    pageLabel,
    Object.hashAll(excludedAnswerRects),
  );
}

/// Pairs an [EduParsedQuestion] (keeping its preserved `maskedAnswer`,
/// `maskedExplanation`, `EduAnswerStatus`, `correctOptionIndex`, and `points`)
/// with its optional spoiler-safe [EduVisualQuestionClip].
final class EduVisualQuestionBinding {
  const EduVisualQuestionBinding({
    required this.question,
    this.clip,
  });

  final EduParsedQuestion question;
  final EduVisualQuestionClip? clip;

  bool get hasVisualClip => clip != null;

  bool get preservesVerifiedAnswer => question.hasVerifiedAnswer;

  bool get isAnswerSafeForStudent => clip == null || clip!.answerRegionExcluded;

  /// Student-facing metadata strictly free of `maskedAnswer` and
  /// `maskedExplanation`. Omits `visualClip` unless [isAnswerSafeForStudent] is true.
  Map<String, Object?> toStudentSafeJson() => {
    'questionId': question.id,
    'numberLabel': question.numberLabel,
    'studentPrompt': question.buildStudentPrompt(),
    'sourceFile': question.sourceFile,
    'pageLabel': question.pageLabel,
    'topic': question.topic,
    'answerStatus': question.answerStatus.name,
    if (question.points != null) 'points': question.points,
    if (clip != null && isAnswerSafeForStudent) 'visualClip': clip!.toJson(),
  };
}

/// Deterministically binds visual clips to [questions] by [EduParsedQuestion.id]
/// while preserving every question's reference answer metadata for offline
/// mock grading and ensuring student-facing metadata never leaks answers.
List<EduVisualQuestionBinding> bindVisualClipsToQuestions({
  required List<EduParsedQuestion> questions,
  required Iterable<EduVisualQuestionClip> clips,
}) {
  final byQuestionId = <String, EduVisualQuestionClip>{};
  for (final clip in clips) {
    final id = clip.questionId.trim();
    if (id.isEmpty || clip.cropRect.isEmpty) continue;
    byQuestionId[id] = clip;
  }
  return List<EduVisualQuestionBinding>.unmodifiable([
    for (final q in questions)
      EduVisualQuestionBinding(
        question: q,
        clip: byQuestionId[q.id],
      ),
  ]);
}

/// Output of end-to-end visual question processing and SHA-256 clip metadata.
final class EduProcessedQuestionClipResult {
  const EduProcessedQuestionClipResult({
    required this.image,
    required this.clip,
    required this.deskewApplied,
    required this.trimmed,
    required this.inkBounds,
  });

  final EduRasterImage image;
  final EduVisualQuestionClip clip;
  final bool deskewApplied;
  final bool trimmed;
  final EduInkBoundsResult? inkBounds;
}

/// End-to-end pure-Dart visual question clip pipeline:
/// 1. Scrubs [excludedAnswerRects] in [pageImage] coordinates before any
///    perspective resampling (`deskewQuad`) or margin trimming.
/// 2. Optionally whitens gray paper and trims margins to the ink bounds.
/// 3. Emits a resolution-independent [EduVisualQuestionClip] with deterministic
///    `cropAssetSha256`.
EduProcessedQuestionClipResult processQuestionVisualClip({
  required EduRasterImage pageImage,
  required String questionId,
  required int pageNumber,
  EduPaperQuad? deskewQuad,
  bool whiten = true,
  bool trimMargins = true,
  double padRatio = 0.04,
  int minPadPixels = 4,
  List<EduNormalizedRect> excludedAnswerRects = const [],
  bool? answerRegionExcluded,
  String? pageLabel,
}) {
  final activeExclusions = [
    for (final rect in excludedAnswerRects)
      if (!rect.isEmpty) rect,
  ];
  var working = pageImage;
  var deskewApplied = false;
  EduPaperQuad? appliedQuad;

  if (deskewQuad != null && deskewQuad.isValid) {
    // Remove answer pixels in source coordinates before bilinear resampling can
    // blend them into the crop, restricting paper-color estimation to the sheet.
    final source = activeExclusions.isEmpty
        ? pageImage
        : _maskRegionsLocalPaper(pageImage, activeExclusions, insideQuad: deskewQuad);
    final deskewed = deskewPaperQuad(source, deskewQuad);
    if (deskewed != null) {
      working = deskewed.image;
      deskewApplied = true;
      appliedQuad = deskewQuad;
    }
  }

  // When no deskew occurred, scrub excluded answer regions BEFORE background
  // estimation and whitening so answer-box brightness cannot bleed into visible
  // question pixels or create false ink halos.
  if (!deskewApplied && activeExclusions.isNotEmpty) {
    working = _maskRegionsLocalPaper(working, activeExclusions);
  }

  if (whiten) {
    working = whitenPaperBackground(
      working,
      ignoreRegions: deskewApplied ? const [] : activeExclusions,
    );
    if (!deskewApplied && activeExclusions.isNotEmpty) {
      working = working.maskRegionsWhite(activeExclusions);
    }
  }

  EduNormalizedRect cropRect = EduNormalizedRect.full;
  var trimmed = false;
  EduInkBoundsResult? inkBounds;
  if (trimMargins) {
    final trim = trimQuestionMargins(
      working,
      padRatio: padRatio,
      minPadPixels: minPadPixels,
      ignoreRegions: deskewApplied ? const [] : activeExclusions,
    );
    working = trim.image;
    cropRect = trim.normalizedRect;
    trimmed = trim.trimmed;
    inkBounds = trim.inkBounds;
  }

  final clip = EduVisualQuestionClip(
    questionId: questionId,
    pageNumber: pageNumber,
    cropRect: cropRect,
    cropAssetSha256: working.sha256Hex(),
    sourceDeskewQuad: appliedQuad,
    whitened: whiten,
    answerRegionExcluded: answerRegionExcluded ?? activeExclusions.isNotEmpty,
    excludedAnswerRects: activeExclusions,
    pageLabel: pageLabel,
  );

  return EduProcessedQuestionClipResult(
    image: working,
    clip: clip,
    deskewApplied: deskewApplied,
    trimmed: trimmed,
    inkBounds: inkBounds,
  );
}

// ---------------------------------------------------------------------------
// Private Vision & Numerical Helpers
// ---------------------------------------------------------------------------

/// Coarse 2D bilinearly interpolated paper-background field computed from tile
/// 85th-percentile luminances/channels. Handles shadows in O(W*H).
final class _LocalBackgroundGrid {
  _LocalBackgroundGrid._({
    required this.gridW,
    required this.gridH,
    required this.originX,
    required this.originY,
    required this.spanW,
    required this.spanH,
    this.rGrid,
    this.gGrid,
    this.bGrid,
    this.lumaGrid,
  });

  factory _LocalBackgroundGrid.fromLuma({
    required Uint8List luma,
    required int width,
    required int height,
    int roiLeft = 0,
    int roiTop = 0,
    int? roiRight,
    int? roiBottom,
    int? globalBgFloor,
    Uint8List? ignoredMask,
  }) {
    final rRight = roiRight ?? width;
    final rBottom = roiBottom ?? height;
    final spanW = math.max(1, rRight - roiLeft);
    final spanH = math.max(1, rBottom - roiTop);
    final gw = (spanW ~/ 24).clamp(1, 8);
    final gh = (spanH ~/ 24).clamp(1, 8);
    final lumaGrid = Float64List(gw * gh);
    final hasData = Uint8List(gw * gh);
    final hist = Int32List(256);
    final floor = globalBgFloor != null ? math.max(64.0, globalBgFloor * 0.55) : 0.0;
    final fallbackBg = (globalBgFloor ?? 255).toDouble();

    for (var gy = 0; gy < gh; gy++) {
      final y0 = roiTop + (spanH * gy) ~/ gh;
      final y1 = roiTop + (spanH * (gy + 1)) ~/ gh;
      for (var gx = 0; gx < gw; gx++) {
        final x0 = roiLeft + (spanW * gx) ~/ gw;
        final x1 = roiLeft + (spanW * (gx + 1)) ~/ gw;
        hist.fillRange(0, 256, 0);
        var n = 0;
        for (var y = y0; y < y1; y++) {
          final rowOff = y * width;
          for (var x = x0; x < x1; x++) {
            if (ignoredMask != null && ignoredMask[rowOff + x] != 0) continue;
            hist[luma[rowOff + x]]++;
            n++;
          }
        }
        final idx = gy * gw + gx;
        if (n > 0) {
          lumaGrid[idx] = math.max(floor, _histogramPercentile(hist, n, 0.85).toDouble());
          hasData[idx] = 1;
        }
      }
    }
    _fillEmptyTiles(lumaGrid, hasData, gw, gh, fallbackBg);

    return _LocalBackgroundGrid._(
      gridW: gw,
      gridH: gh,
      originX: roiLeft,
      originY: roiTop,
      spanW: spanW,
      spanH: spanH,
      lumaGrid: lumaGrid,
    );
  }

  factory _LocalBackgroundGrid.fromRgba({
    required Uint8List rgba,
    required int width,
    required int height,
    Uint8List? ignoredMask,
  }) {
    final globalR = Int32List(256);
    final globalG = Int32List(256);
    final globalB = Int32List(256);
    var totalPixels = 0;
    for (var p = 0, off = 0; off < rgba.length; p++, off += 4) {
      if (ignoredMask != null && ignoredMask[p] != 0) continue;
      totalPixels++;
      globalR[rgba[off]]++;
      globalG[rgba[off + 1]]++;
      globalB[rgba[off + 2]]++;
    }
    // Fully masked tiles use visible paper color, never masked answer or desk pixels.
    final paperR = _histogramPercentile(globalR, totalPixels, 0.85).toDouble();
    final paperG = _histogramPercentile(globalG, totalPixels, 0.85).toDouble();
    final paperB = _histogramPercentile(globalB, totalPixels, 0.85).toDouble();
    // Prevent solid dark diagram tiles from pulling local paper background to black.
    final floorR = math.max(64.0, paperR * 0.55);
    final floorG = math.max(64.0, paperG * 0.55);
    final floorB = math.max(64.0, paperB * 0.55);

    final gw = (width ~/ 24).clamp(1, 8);
    final gh = (height ~/ 24).clamp(1, 8);
    final rGrid = Float64List(gw * gh);
    final gGrid = Float64List(gw * gh);
    final bGrid = Float64List(gw * gh);
    final hasData = Uint8List(gw * gh);
    final hR = Int32List(256);
    final hG = Int32List(256);
    final hB = Int32List(256);

    for (var gy = 0; gy < gh; gy++) {
      final y0 = (height * gy) ~/ gh;
      final y1 = (height * (gy + 1)) ~/ gh;
      for (var gx = 0; gx < gw; gx++) {
        final x0 = (width * gx) ~/ gw;
        final x1 = (width * (gx + 1)) ~/ gw;
        hR.fillRange(0, 256, 0);
        hG.fillRange(0, 256, 0);
        hB.fillRange(0, 256, 0);
        var n = 0;
        for (var y = y0; y < y1; y++) {
          for (var x = x0; x < x1; x++) {
            final pixel = y * width + x;
            if (ignoredMask != null && ignoredMask[pixel] != 0) continue;
            final off = pixel * 4;
            hR[rgba[off]]++;
            hG[rgba[off + 1]]++;
            hB[rgba[off + 2]]++;
            n++;
          }
        }
        final idx = gy * gw + gx;
        if (n > 0) {
          rGrid[idx] = math.max(floorR, _histogramPercentile(hR, n, 0.85).toDouble());
          gGrid[idx] = math.max(floorG, _histogramPercentile(hG, n, 0.85).toDouble());
          bGrid[idx] = math.max(floorB, _histogramPercentile(hB, n, 0.85).toDouble());
          hasData[idx] = 1;
        }
      }
    }
    _fillEmptyTiles(rGrid, hasData, gw, gh, paperR);
    _fillEmptyTiles(gGrid, hasData, gw, gh, paperG);
    _fillEmptyTiles(bGrid, hasData, gw, gh, paperB);

    return _LocalBackgroundGrid._(
      gridW: gw,
      gridH: gh,
      originX: 0,
      originY: 0,
      spanW: width,
      spanH: height,
      rGrid: rGrid,
      gGrid: gGrid,
      bGrid: bGrid,
    );
  }

  final int gridW;
  final int gridH;
  final int originX;
  final int originY;
  final int spanW;
  final int spanH;
  final Float64List? rGrid;
  final Float64List? gGrid;
  final Float64List? bGrid;
  final Float64List? lumaGrid;

  double sampleLuma(int x, int y) => _bilerp(lumaGrid!, _coords(x, y));

  (double, double, double) sampleRgb(int x, int y) {
    final coords = _coords(x, y);
    return (
      _bilerp(rGrid!, coords),
      _bilerp(gGrid!, coords),
      _bilerp(bGrid!, coords),
    );
  }

  ({int x0, int x1, int y0, int y1, double fx, double fy}) _coords(int x, int y) {
    final gx = gridW == 1
        ? 0.0
        : ((x - originX + 0.5) / spanW * gridW - 0.5).clamp(0.0, (gridW - 1).toDouble());
    final gy = gridH == 1
        ? 0.0
        : ((y - originY + 0.5) / spanH * gridH - 0.5).clamp(0.0, (gridH - 1).toDouble());
    final x0 = gx.floor();
    final y0 = gy.floor();
    final x1 = math.min(x0 + 1, gridW - 1);
    final y1 = math.min(y0 + 1, gridH - 1);
    return (x0: x0, x1: x1, y0: y0, y1: y1, fx: gx - x0, fy: gy - y0);
  }

  double _bilerp(Float64List field, ({int x0, int x1, int y0, int y1, double fx, double fy}) c) {
    final v00 = field[c.y0 * gridW + c.x0];
    final v10 = field[c.y0 * gridW + c.x1];
    final v01 = field[c.y1 * gridW + c.x0];
    final v11 = field[c.y1 * gridW + c.x1];
    final top = v00 + (v10 - v00) * c.fx;
    final bottom = v01 + (v11 - v01) * c.fx;
    return top + (bottom - top) * c.fy;
  }
}

void _fillEmptyTiles(Float64List grid, Uint8List hasData, int gw, int gh, double fallback) {
  var anyValid = false;
  var anyEmpty = false;
  for (var i = 0; i < hasData.length; i++) {
    if (hasData[i] != 0) {
      anyValid = true;
    } else {
      anyEmpty = true;
    }
  }
  if (!anyEmpty) return;
  if (!anyValid) {
    grid.fillRange(0, grid.length, fallback);
    return;
  }
  final valid = Uint8List.fromList(hasData);
  final nextValid = Uint8List.fromList(hasData);
  final nextGrid = Float64List.fromList(grid);
  for (var step = 0; step < gw + gh; step++) {
    var changed = false;
    for (var gy = 0; gy < gh; gy++) {
      for (var gx = 0; gx < gw; gx++) {
        final idx = gy * gw + gx;
        if (valid[idx] != 0) continue;
        var sum = 0.0;
        var count = 0;
        if (gx > 0 && valid[idx - 1] != 0) {
          sum += grid[idx - 1];
          count++;
        }
        if (gx + 1 < gw && valid[idx + 1] != 0) {
          sum += grid[idx + 1];
          count++;
        }
        if (gy > 0 && valid[idx - gw] != 0) {
          sum += grid[idx - gw];
          count++;
        }
        if (gy + 1 < gh && valid[idx + gw] != 0) {
          sum += grid[idx + gw];
          count++;
        }
        if (count > 0) {
          nextGrid[idx] = sum / count;
          nextValid[idx] = 1;
          changed = true;
        }
      }
    }
    if (!changed) break;
    grid.setRange(0, grid.length, nextGrid);
    valid.setRange(0, valid.length, nextValid);
  }
}

bool _pointInsideConvexQuad(double x, double y, List<EduPoint2D> pts, int sign) {
  for (var i = 0; i < 4; i++) {
    final a = pts[i];
    final b = pts[(i + 1) % 4];
    final cross = (b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x);
    if (cross * sign < -1e-6) return false;
  }
  return true;
}

EduRasterImage _maskRegionsLocalPaper(
  EduRasterImage image,
  List<EduNormalizedRect> regions, {
  EduPaperQuad? insideQuad,
}) {
  final mask = _regionMask(image.width, image.height, regions);
  if (mask == null) return image;
  if (insideQuad != null && insideQuad.isValid) {
    final pts = insideQuad.corners;
    final sign = insideQuad.signedArea >= 0 ? 1 : -1;
    final w = image.width;
    final h = image.height;
    for (var y = 0; y < h; y++) {
      final dy = y.toDouble();
      final rowOff = y * w;
      for (var x = 0; x < w; x++) {
        if (mask[rowOff + x] == 0 && !_pointInsideConvexQuad(x.toDouble(), dy, pts, sign)) {
          mask[rowOff + x] = 1;
        }
      }
    }
  }
  final bgGrid = _LocalBackgroundGrid.fromRgba(
    rgba: image.rgba,
    width: image.width,
    height: image.height,
    ignoredMask: mask,
  );
  final copy = Uint8List.fromList(image.rgba);
  for (final rect in regions) {
    if (rect.isEmpty) continue;
    final px = rect.toPixelRect(image.width, image.height);
    for (var y = px.top; y < px.top + px.height; y++) {
      for (var x = px.left; x < px.left + px.width; x++) {
        final bg = bgGrid.sampleRgb(x, y);
        final off = (y * image.width + x) * 4;
        copy[off] = bg.$1.round().clamp(0, 255);
        copy[off + 1] = bg.$2.round().clamp(0, 255);
        copy[off + 2] = bg.$3.round().clamp(0, 255);
        copy[off + 3] = 255;
      }
    }
  }
  return EduRasterImage._owned(width: image.width, height: image.height, rgba: copy);
}

int _histogramPercentile(Int32List hist, int total, double percentile) {
  if (total <= 0) return 255;
  final target = (total * percentile).ceil().clamp(1, total);
  var acc = 0;
  for (var v = 0; v < 256; v++) {
    acc += hist[v];
    if (acc >= target) return v;
  }
  return 255;
}

int _otsuThreshold(Int32List hist, int total) {
  if (total <= 0) return 64;
  var sumAll = 0.0;
  for (var i = 0; i < 256; i++) {
    sumAll += i * hist[i];
  }
  var sumBg = 0.0;
  var weightBg = 0;
  var maxBetween = -1.0;
  var firstBest = 64;
  var lastBest = 64;

  for (var t = 0; t < 255; t++) {
    weightBg += hist[t];
    if (weightBg == 0) continue;
    final weightFg = total - weightBg;
    if (weightFg == 0) break;
    sumBg += t * hist[t];
    final meanBg = sumBg / weightBg;
    final meanFg = (sumAll - sumBg) / weightFg;
    final diff = meanBg - meanFg;
    final between = weightBg.toDouble() * weightFg.toDouble() * diff * diff;
    if (between > maxBetween * (1.0 + 1e-12)) {
      maxBetween = between;
      firstBest = t;
      lastBest = t;
    } else if (maxBetween > 0 && (between - maxBetween).abs() <= maxBetween * 1e-12) {
      lastBest = t;
    }
  }
  return (firstBest + lastBest) ~/ 2;
}

({List<EduPoint2D> points, List<double> matrix, List<double> inverseMatrix})? _hartleyNormalize(
  List<EduPoint2D> pts,
) {
  var cx = 0.0;
  var cy = 0.0;
  for (final p in pts) {
    cx += p.x;
    cy += p.y;
  }
  cx /= pts.length;
  cy /= pts.length;

  var distSum = 0.0;
  for (final p in pts) {
    final dx = p.x - cx;
    final dy = p.y - cy;
    distSum += math.sqrt(dx * dx + dy * dy);
  }
  final meanDist = distSum / pts.length;
  if (!meanDist.isFinite || meanDist < 1e-9) return null;

  final s = math.sqrt2 / meanDist;
  final invS = 1.0 / s;
  final normalized = [
    for (final p in pts) EduPoint2D(s * (p.x - cx), s * (p.y - cy)),
  ];
  return (
    points: normalized,
    matrix: [s, 0.0, -s * cx, 0.0, s, -s * cy, 0.0, 0.0, 1.0],
    inverseMatrix: [invS, 0.0, cx, 0.0, invS, cy, 0.0, 0.0, 1.0],
  );
}

List<double> _mulMat3(List<double> a, List<double> b) {
  final out = List<double>.filled(9, 0.0);
  for (var r = 0; r < 3; r++) {
    for (var c = 0; c < 3; c++) {
      out[r * 3 + c] =
          a[r * 3] * b[c] + a[r * 3 + 1] * b[3 + c] + a[r * 3 + 2] * b[6 + c];
    }
  }
  return out;
}

bool _isStrictlyConvexQuad(List<EduPoint2D> pts, {bool requireClockwise = false}) {
  if (pts.length != 4) return false;
  for (final p in pts) {
    if (!p.isFinite) return false;
  }
  // Check non-zero edge lengths and consistent non-zero cross-product sign at every corner.
  var expectedSign = requireClockwise ? 1 : 0;
  var doubleArea = 0.0;
  for (var i = 0; i < 4; i++) {
    final a = pts[i];
    final b = pts[(i + 1) % 4];
    final c = pts[(i + 2) % 4];
    if (a.distanceTo(b) < 1e-3) return false;
    final abx = b.x - a.x;
    final aby = b.y - a.y;
    final bcx = c.x - b.x;
    final bcy = c.y - b.y;
    final cross = abx * bcy - aby * bcx;
    if (!cross.isFinite || cross.abs() < 1e-4) return false;
    final sign = cross > 0 ? 1 : -1;
    if (expectedSign == 0) {
      expectedSign = sign;
    } else if (sign != expectedSign) {
      return false;
    }
    doubleArea += a.x * b.y - b.x * a.y;
  }
  return (0.5 * doubleArea).abs() >= 1e-3;
}

double _cleanUnit(double value, double fallback) => (value.isFinite ? value : fallback).clamp(0.0, 1.0);

double _round6(double v) => (v * 1e6).roundToDouble() / 1e6;

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
