// Pure-Dart cross-platform image crop and rotation engine for DSH-EDU.
//
// Reuses the existing `package:image/image.dart` dependency without adding any
// native plugins or touching `lib/ui/`. Supports header-only inspection for
// low-memory preview setup, EXIF orientation normalization, clockwise 90°
// rotation, normalized crop mapping, downscaling to keep vision token and heap
// cost bounded, and full EXIF/GPS/text metadata stripping on output.

import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../state/attachments.dart' show inlineImageType, maxImageBytes;

/// Default maximum long-edge pixels for cropped output.
const int kEduImageCropDefaultMaxDimension = 2048;

/// Maximum decoded pixel budget (`width * height`) allowed before allocating a
/// full RGBA buffer in Dart (~100 MiB RGBA ceiling, preventing OOM on huge
/// decompression-bomb images while comfortably covering mobile/tablet photos).
const int kEduImageCropMaxSourcePixels = 25 * 1000 * 1000;

/// Maximum single-axis dimension allowed for source images before decoding.
const int kEduImageCropMaxSourceDimension = 12000;

/// Default JPEG output quality for cropped study photos.
const int kEduImageCropDefaultJpegQuality = 88;

/// Default minimum normalized side length of a crop box (`[0.0, 1.0]`).
const double kEduCropMinSide = 0.05;

/// Interactive crop box drag handle.
enum EduCropHandle {
  topLeft,
  top,
  topRight,
  right,
  bottomRight,
  bottom,
  bottomLeft,
  left,
  move,
}

/// Normalized `[0.0, 1.0]` crop rectangle with bounds and minimum-side guards.
final class EduCropRect {
  const EduCropRect({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  /// Full uncropped image region.
  static const EduCropRect full = EduCropRect(left: 0, top: 0, right: 1, bottom: 1);

  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => right - left;
  double get height => bottom - top;

  /// True when the selection covers essentially the full image.
  bool get isFull => left <= 0.0001 && top <= 0.0001 && right >= 0.9999 && bottom >= 0.9999;

  /// Clamps arbitrary coordinates into `[0.0, 1.0]`, repairs inverted edges,
  /// and enforces a minimum box side length of [minSide].
  factory EduCropRect.clamped({
    required double left,
    required double top,
    required double right,
    required double bottom,
    double minSide = kEduCropMinSide,
  }) {
    double clean(double value, double fallback) => value.isFinite ? value : fallback;
    var l = clean(left, 0.0).clamp(0.0, 1.0);
    var t = clean(top, 0.0).clamp(0.0, 1.0);
    var r = clean(right, 1.0).clamp(0.0, 1.0);
    var b = clean(bottom, 1.0).clamp(0.0, 1.0);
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
    final minS = clean(minSide, kEduCropMinSide).clamp(0.001, 1.0);
    if (r - l < minS) {
      final center = (l + r) * 0.5;
      l = (center - minS * 0.5).clamp(0.0, 1.0 - minS);
      r = (l + minS).clamp(0.0, 1.0);
    }
    if (b - t < minS) {
      final center = (t + b) * 0.5;
      t = (center - minS * 0.5).clamp(0.0, 1.0 - minS);
      b = (t + minS).clamp(0.0, 1.0);
    }
    return EduCropRect(left: l, top: t, right: r, bottom: b);
  }

  /// Translates the selection inside `[0.0, 1.0]` while preserving its size.
  EduCropRect translate(double dx, double dy) {
    final w = width.clamp(0.0, 1.0);
    final h = height.clamp(0.0, 1.0);
    final nextLeft = (left + (dx.isFinite ? dx : 0.0)).clamp(0.0, math.max(0.0, 1.0 - w)).toDouble();
    final nextTop = (top + (dy.isFinite ? dy : 0.0)).clamp(0.0, math.max(0.0, 1.0 - h)).toDouble();
    return EduCropRect(
      left: nextLeft,
      top: nextTop,
      right: (nextLeft + w).clamp(0.0, 1.0),
      bottom: (nextTop + h).clamp(0.0, 1.0),
    );
  }

  /// Applies a normalized drag delta `(dx, dy)` to [handle] without inverting
  /// edges or shrinking below [minSide].
  EduCropRect resize(EduCropHandle handle, double dx, double dy, {double minSide = kEduCropMinSide}) {
    if (handle == EduCropHandle.move) return translate(dx, dy);
    final safeDx = dx.isFinite ? dx : 0.0;
    final safeDy = dy.isFinite ? dy : 0.0;
    final minS = minSide.isFinite ? minSide.clamp(0.001, 1.0) : kEduCropMinSide;

    var l = left.clamp(0.0, 1.0);
    var t = top.clamp(0.0, 1.0);
    var r = right.clamp(0.0, 1.0);
    var b = bottom.clamp(0.0, 1.0);

    switch (handle) {
      case EduCropHandle.topLeft:
        l = (l + safeDx).clamp(0.0, math.max(0.0, r - minS));
        t = (t + safeDy).clamp(0.0, math.max(0.0, b - minS));
      case EduCropHandle.top:
        t = (t + safeDy).clamp(0.0, math.max(0.0, b - minS));
      case EduCropHandle.topRight:
        r = (r + safeDx).clamp(math.min(1.0, l + minS), 1.0);
        t = (t + safeDy).clamp(0.0, math.max(0.0, b - minS));
      case EduCropHandle.right:
        r = (r + safeDx).clamp(math.min(1.0, l + minS), 1.0);
      case EduCropHandle.bottomRight:
        r = (r + safeDx).clamp(math.min(1.0, l + minS), 1.0);
        b = (b + safeDy).clamp(math.min(1.0, t + minS), 1.0);
      case EduCropHandle.bottom:
        b = (b + safeDy).clamp(math.min(1.0, t + minS), 1.0);
      case EduCropHandle.bottomLeft:
        l = (l + safeDx).clamp(0.0, math.max(0.0, r - minS));
        b = (b + safeDy).clamp(math.min(1.0, t + minS), 1.0);
      case EduCropHandle.left:
        l = (l + safeDx).clamp(0.0, math.max(0.0, r - minS));
      case EduCropHandle.move:
        return translate(safeDx, safeDy);
    }

    return EduCropRect(left: l, top: t, right: r, bottom: b);
  }

  /// Rotates this normalized rectangle 90° clockwise along with the image.
  EduCropRect rotateClockwise() => EduCropRect(
    left: (1.0 - bottom).clamp(0.0, 1.0),
    top: left.clamp(0.0, 1.0),
    right: (1.0 - top).clamp(0.0, 1.0),
    bottom: right.clamp(0.0, 1.0),
  );

  /// Maps this normalized rectangle to concrete pixel coordinates on an image
  /// of [imageWidth] × [imageHeight], always yielding at least 1×1 inside bounds.
  ({int x, int y, int width, int height}) toPixelRect(int imageWidth, int imageHeight) {
    assert(imageWidth > 0 && imageHeight > 0);
    final x = (left * imageWidth).round().clamp(0, imageWidth - 1);
    final y = (top * imageHeight).round().clamp(0, imageHeight - 1);
    final rightPx = (right * imageWidth).round().clamp(x + 1, imageWidth);
    final bottomPx = (bottom * imageHeight).round().clamp(y + 1, imageHeight);
    return (
      x: x,
      y: y,
      width: (rightPx - x).clamp(1, imageWidth - x),
      height: (bottomPx - y).clamp(1, imageHeight - y),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduCropRect &&
          left == other.left &&
          top == other.top &&
          right == other.right &&
          bottom == other.bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);

  @override
  String toString() =>
      'EduCropRect(left: ${left.toStringAsFixed(3)}, top: ${top.toStringAsFixed(3)}, '
      'right: ${right.toStringAsFixed(3)}, bottom: ${bottom.toStringAsFixed(3)})';
}

/// Explicit failure reasons returned by [inspectEduCropImage] and [cropEduImage].
enum EduCropFailureReason {
  emptyInput,
  unsupportedFormat,
  animatedImage,
  imageTooLarge,
  decodeFailed,
  outputTooLarge,
}

/// Header-only inspection metadata used to configure the crop preview without
/// allocating a full uncompressed pixel buffer in the Dart heap.
final class EduCropImageInfo {
  const EduCropImageInfo._({
    required this.supported,
    this.mediaType,
    this.width,
    this.height,
    this.isAnimated = false,
    this.failureReason,
    this.errorMessage,
  });

  const EduCropImageInfo.supported({
    required String mediaType,
    required int width,
    required int height,
  }) : this._(
         supported: true,
         mediaType: mediaType,
         width: width,
         height: height,
       );

  const EduCropImageInfo.unsupported({
    required EduCropFailureReason failureReason,
    required String errorMessage,
    String? mediaType,
    bool isAnimated = false,
  }) : this._(
         supported: false,
         mediaType: mediaType,
         isAnimated: isAnimated,
         failureReason: failureReason,
         errorMessage: errorMessage,
       );

  final bool supported;
  final String? mediaType;

  /// EXIF-oriented visual width in pixels when [supported] is true.
  final int? width;

  /// EXIF-oriented visual height in pixels when [supported] is true.
  final int? height;

  final bool isAnimated;
  final EduCropFailureReason? failureReason;
  final String? errorMessage;
}

/// Outcome of cropping/rotating an image.
final class EduCropResult {
  const EduCropResult._({
    required this.ok,
    this.bytes,
    this.suggestedName,
    this.mediaType,
    this.originalWidth,
    this.originalHeight,
    this.croppedWidth,
    this.croppedHeight,
    this.failureReason,
    this.errorMessage,
  });

  const EduCropResult.success({
    required Uint8List bytes,
    required String suggestedName,
    required String mediaType,
    required int originalWidth,
    required int originalHeight,
    required int croppedWidth,
    required int croppedHeight,
  }) : this._(
         ok: true,
         bytes: bytes,
         suggestedName: suggestedName,
         mediaType: mediaType,
         originalWidth: originalWidth,
         originalHeight: originalHeight,
         croppedWidth: croppedWidth,
         croppedHeight: croppedHeight,
       );

  const EduCropResult.failure({
    required EduCropFailureReason failureReason,
    required String errorMessage,
  }) : this._(
         ok: false,
         failureReason: failureReason,
         errorMessage: errorMessage,
       );

  final bool ok;
  final Uint8List? bytes;
  final String? suggestedName;
  final String? mediaType;

  /// EXIF-baked source dimensions before user rotation and cropping.
  final int? originalWidth;
  final int? originalHeight;

  /// Final output pixel dimensions after rotation, crop, and max-dimension cap.
  final int? croppedWidth;
  final int? croppedHeight;

  final EduCropFailureReason? failureReason;
  final String? errorMessage;
}

const String _msgEmptyInput = '图片内容为空，无法裁剪，可保留原图或重新选择。';
const String _msgUnsupportedFormat = '当前仅支持裁剪静态 JPG、PNG、WebP 或单帧 GIF 图片，可保留原图直接使用。';
const String _msgAnimatedImage = '暂不支持裁剪动图（多帧 GIF / 动图 WebP / APNG），可保留原图直接使用。';
const String _msgImageTooLarge = '图片分辨率过高（超过裁剪内存上限），可保留原图直接使用或先截图缩小后再裁剪。';
const String _msgDecodeFailed = '无法识别或解析该图片内容，可保留原图直接使用。';
const String _msgOutputTooLarge = '裁剪后的图片超过大小限制，请缩小裁剪范围后重试。';

/// Inspects image headers without decoding full pixel buffers.
///
/// Rejects unsupported formats and animated containers (multi-frame GIF,
/// animated WebP, APNG) upfront so callers never silently drop frames or
/// allocate large RGBA buffers for unsupported inputs.
EduCropImageInfo inspectEduCropImage(
  Uint8List bytes, {
  int maxSourcePixels = kEduImageCropMaxSourcePixels,
  int maxSourceDimension = kEduImageCropMaxSourceDimension,
}) {
  if (bytes.isEmpty) {
    return const EduCropImageInfo.unsupported(
      failureReason: EduCropFailureReason.emptyInput,
      errorMessage: _msgEmptyInput,
    );
  }
  final mediaType = inlineImageType(bytes);
  if (mediaType == null) {
    return const EduCropImageInfo.unsupported(
      failureReason: EduCropFailureReason.unsupportedFormat,
      errorMessage: _msgUnsupportedFormat,
    );
  }

  EduCropImageInfo validateBudget(int width, int height) {
    if (width <= 0 || height <= 0) {
      return EduCropImageInfo.unsupported(
        mediaType: mediaType,
        failureReason: EduCropFailureReason.decodeFailed,
        errorMessage: _msgDecodeFailed,
      );
    }
    if ((maxSourceDimension > 0 && (width > maxSourceDimension || height > maxSourceDimension)) ||
        (maxSourcePixels > 0 && width > maxSourcePixels ~/ height)) {
      return EduCropImageInfo.unsupported(
        mediaType: mediaType,
        failureReason: EduCropFailureReason.imageTooLarge,
        errorMessage: _msgImageTooLarge,
      );
    }
    return EduCropImageInfo.supported(mediaType: mediaType, width: width, height: height);
  }

  try {
    switch (mediaType) {
      case 'image/gif':
        final info = img.GifDecoder().startDecode(bytes);
        if (info == null || info.width <= 0 || info.height <= 0 || info.numFrames <= 0) {
          return EduCropImageInfo.unsupported(
            mediaType: mediaType,
            failureReason: EduCropFailureReason.decodeFailed,
            errorMessage: _msgDecodeFailed,
          );
        }
        if (info.numFrames > 1) {
          return EduCropImageInfo.unsupported(
            mediaType: mediaType,
            isAnimated: true,
            failureReason: EduCropFailureReason.animatedImage,
            errorMessage: _msgAnimatedImage,
          );
        }
        return validateBudget(info.width, info.height);

      case 'image/webp':
        if (_hasAnimatedWebpChunks(bytes)) {
          return EduCropImageInfo.unsupported(
            mediaType: mediaType,
            isAnimated: true,
            failureReason: EduCropFailureReason.animatedImage,
            errorMessage: _msgAnimatedImage,
          );
        }
        final info = img.WebPDecoder().startDecode(bytes);
        if (info == null || info.width <= 0 || info.height <= 0) {
          return EduCropImageInfo.unsupported(
            mediaType: mediaType,
            failureReason: EduCropFailureReason.decodeFailed,
            errorMessage: _msgDecodeFailed,
          );
        }
        if (info.hasAnimation || info.numFrames > 1) {
          return EduCropImageInfo.unsupported(
            mediaType: mediaType,
            isAnimated: true,
            failureReason: EduCropFailureReason.animatedImage,
            errorMessage: _msgAnimatedImage,
          );
        }
        return validateBudget(info.width, info.height);

      case 'image/png':
        if (_hasAnimatedPngChunk(bytes)) {
          return EduCropImageInfo.unsupported(
            mediaType: mediaType,
            isAnimated: true,
            failureReason: EduCropFailureReason.animatedImage,
            errorMessage: _msgAnimatedImage,
          );
        }
        final info = img.PngDecoder().startDecode(bytes);
        if (info == null || info.width <= 0 || info.height <= 0) {
          return EduCropImageInfo.unsupported(
            mediaType: mediaType,
            failureReason: EduCropFailureReason.decodeFailed,
            errorMessage: _msgDecodeFailed,
          );
        }
        if (info.numFrames > 1) {
          return EduCropImageInfo.unsupported(
            mediaType: mediaType,
            isAnimated: true,
            failureReason: EduCropFailureReason.animatedImage,
            errorMessage: _msgAnimatedImage,
          );
        }
        return validateBudget(info.width, info.height);

      case 'image/jpeg':
        final info = img.JpegDecoder().startDecode(bytes);
        if (info == null || info.width <= 0 || info.height <= 0) {
          return EduCropImageInfo.unsupported(
            mediaType: mediaType,
            failureReason: EduCropFailureReason.decodeFailed,
            errorMessage: _msgDecodeFailed,
          );
        }
        final orientation = img.decodeJpgExif(bytes)?.imageIfd.orientation;
        final swap = orientation != null && orientation >= 5 && orientation <= 8;
        return validateBudget(swap ? info.height : info.width, swap ? info.width : info.height);

      default:
        return EduCropImageInfo.unsupported(
          mediaType: mediaType,
          failureReason: EduCropFailureReason.unsupportedFormat,
          errorMessage: _msgUnsupportedFormat,
        );
    }
  } catch (_) {
    return EduCropImageInfo.unsupported(
      mediaType: mediaType,
      failureReason: EduCropFailureReason.decodeFailed,
      errorMessage: _msgDecodeFailed,
    );
  }
}

/// Suggests an output filename matching [outputMediaType] while keeping the base name.
String suggestCroppedImageName(String originalName, String outputMediaType) {
  final trimmed = originalName.trim();
  final targetExt = outputMediaType == 'image/png' ? '.png' : '.jpg';
  if (trimmed.isEmpty) return 'cropped_image$targetExt';

  final lower = trimmed.toLowerCase();
  if (outputMediaType == 'image/png' && lower.endsWith('.png')) return trimmed;
  if (outputMediaType == 'image/jpeg' && (lower.endsWith('.jpg') || lower.endsWith('.jpeg'))) {
    return trimmed;
  }

  final dot = trimmed.lastIndexOf('.');
  final slash = math.max(trimmed.lastIndexOf('/'), trimmed.lastIndexOf('\\'));
  if (dot > slash + 1 && trimmed.length - dot <= 6) {
    return '${trimmed.substring(0, dot)}$targetExt';
  }
  return '$trimmed$targetExt';
}

/// Synchronous pure-Dart crop & rotate pipeline.
///
/// For UI callers, prefer [cropEduImage] which runs this inside [Isolate.run].
EduCropResult cropEduImageSync({
  required Uint8List bytes,
  String name = 'image.jpg',
  EduCropRect rect = EduCropRect.full,
  int quarterTurns = 0,
  int maxDimension = kEduImageCropDefaultMaxDimension,
  int jpegQuality = kEduImageCropDefaultJpegQuality,
  int maxBytes = maxImageBytes,
  int maxSourcePixels = kEduImageCropMaxSourcePixels,
  int maxSourceDimension = kEduImageCropMaxSourceDimension,
}) {
  final info = inspectEduCropImage(
    bytes,
    maxSourcePixels: maxSourcePixels,
    maxSourceDimension: maxSourceDimension,
  );
  if (!info.supported) {
    return EduCropResult.failure(
      failureReason: info.failureReason ?? EduCropFailureReason.decodeFailed,
      errorMessage: info.errorMessage ?? _msgDecodeFailed,
    );
  }

  final img.Image? decoded;
  try {
    decoded = switch (info.mediaType) {
      'image/jpeg' => img.JpegDecoder().decode(bytes),
      'image/png' => img.PngDecoder().decode(bytes),
      'image/webp' => img.WebPDecoder().decode(bytes),
      'image/gif' => img.GifDecoder().decode(bytes),
      _ => null,
    };
  } catch (_) {
    return const EduCropResult.failure(
      failureReason: EduCropFailureReason.decodeFailed,
      errorMessage: _msgDecodeFailed,
    );
  }

  if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
    return const EduCropResult.failure(
      failureReason: EduCropFailureReason.decodeFailed,
      errorMessage: _msgDecodeFailed,
    );
  }
  if (decoded.numFrames > 1) {
    return const EduCropResult.failure(
      failureReason: EduCropFailureReason.animatedImage,
      errorMessage: _msgAnimatedImage,
    );
  }

  try {
    // Normalize EXIF orientation before applying user rotation so coordinates
    // match the visual preview identically on every platform.
    final baked = img.bakeOrientation(decoded);
    final originalWidth = baked.width;
    final originalHeight = baked.height;

    final normalizedTurns = ((quarterTurns % 4) + 4) % 4;
    final oriented = normalizedTurns == 0 ? baked : img.copyRotate(baked, angle: normalizedTurns * 90);

    final clampedRect = EduCropRect.clamped(
      left: rect.left,
      top: rect.top,
      right: rect.right,
      bottom: rect.bottom,
      minSide: kEduCropMinSide,
    );
    final px = clampedRect.toPixelRect(oriented.width, oriented.height);
    var processed = img.copyCrop(oriented, x: px.x, y: px.y, width: px.width, height: px.height);

    final longest = math.max(processed.width, processed.height);
    if (maxDimension > 0 && longest > maxDimension) {
      final int targetWidth;
      final int targetHeight;
      if (processed.width >= processed.height) {
        targetWidth = maxDimension;
        targetHeight = math.max(1, (processed.height * maxDimension / processed.width).round());
      } else {
        targetHeight = maxDimension;
        targetWidth = math.max(1, (processed.width * maxDimension / processed.height).round());
      }
      processed = img.copyResize(
        processed,
        width: targetWidth,
        height: targetHeight,
        interpolation: img.Interpolation.average,
      );
    }

    // `bakeOrientation` / `copyCrop` / `copyResize` clone source EXIF and PNG
    // text chunks; clear them explicitly so GPS/device metadata never leaks.
    processed.exif = img.ExifData();
    processed.textData = null;

    final keepPng = info.mediaType == 'image/png' && _hasTransparencyChannel(processed);
    final Uint8List encoded;
    if (keepPng) {
      encoded = img.encodePng(processed, singleFrame: true);
    } else {
      encoded = img.encodeJpg(processed, quality: jpegQuality.clamp(1, 100));
    }

    final outputType = inlineImageType(encoded);
    if (outputType == null) {
      return const EduCropResult.failure(
        failureReason: EduCropFailureReason.decodeFailed,
        errorMessage: _msgDecodeFailed,
      );
    }
    if (encoded.length > maxBytes) {
      return const EduCropResult.failure(
        failureReason: EduCropFailureReason.outputTooLarge,
        errorMessage: _msgOutputTooLarge,
      );
    }

    return EduCropResult.success(
      bytes: encoded,
      suggestedName: suggestCroppedImageName(name, outputType),
      mediaType: outputType,
      originalWidth: originalWidth,
      originalHeight: originalHeight,
      croppedWidth: processed.width,
      croppedHeight: processed.height,
    );
  } catch (_) {
    return const EduCropResult.failure(
      failureReason: EduCropFailureReason.decodeFailed,
      errorMessage: _msgDecodeFailed,
    );
  }
}

/// Runs [cropEduImageSync] in a background isolate via [Isolate.run].
Future<EduCropResult> cropEduImage({
  required Uint8List bytes,
  String name = 'image.jpg',
  EduCropRect rect = EduCropRect.full,
  int quarterTurns = 0,
  int maxDimension = kEduImageCropDefaultMaxDimension,
  int jpegQuality = kEduImageCropDefaultJpegQuality,
  int maxBytes = maxImageBytes,
}) {
  final request = _EduCropRequest(
    bytes: bytes,
    name: name,
    rect: rect,
    quarterTurns: quarterTurns,
    maxDimension: maxDimension,
    jpegQuality: jpegQuality,
    maxBytes: maxBytes,
  );
  return Isolate.run(() => _runCropRequest(request));
}

final class _EduCropRequest {
  const _EduCropRequest({
    required this.bytes,
    required this.name,
    required this.rect,
    required this.quarterTurns,
    required this.maxDimension,
    required this.jpegQuality,
    required this.maxBytes,
  });

  final Uint8List bytes;
  final String name;
  final EduCropRect rect;
  final int quarterTurns;
  final int maxDimension;
  final int jpegQuality;
  final int maxBytes;
}

EduCropResult _runCropRequest(_EduCropRequest request) => cropEduImageSync(
  bytes: request.bytes,
  name: request.name,
  rect: request.rect,
  quarterTurns: request.quarterTurns,
  maxDimension: request.maxDimension,
  jpegQuality: request.jpegQuality,
  maxBytes: request.maxBytes,
);

bool _hasTransparencyChannel(img.Image image) =>
    image.hasAlpha || (image.hasPalette && (image.palette?.numChannels ?? 0) >= 4);

bool _hasAnimatedWebpChunks(Uint8List bytes) {
  if (bytes.length < 20) return false;
  final data = ByteData.sublistView(bytes);
  var at = 12;
  while (at + 8 <= bytes.length) {
    final type = String.fromCharCodes(bytes, at, at + 4);
    final size = data.getUint32(at + 4, Endian.little);
    final start = at + 8;
    if (type == 'ANIM' || type == 'ANMF') return true;
    if (type == 'VP8X' && size >= 10 && start < bytes.length && (bytes[start] & 0x02) != 0) {
      return true;
    }
    final padded = size + (size & 1);
    if (padded < 0 || start + padded > bytes.length) break;
    at = start + padded;
  }
  return false;
}

bool _hasAnimatedPngChunk(Uint8List bytes) {
  if (bytes.length < 24) return false;
  final data = ByteData.sublistView(bytes);
  var at = 8;
  while (at + 12 <= bytes.length) {
    final length = data.getUint32(at);
    final kind = String.fromCharCodes(bytes, at + 4, at + 8);
    if (length > bytes.length - at - 12) break;
    if (kind == 'acTL' && length >= 4) {
      return data.getUint32(at + 8) > 1;
    }
    if (kind == 'IDAT' || kind == 'IEND') break;
    at += 12 + length;
  }
  return false;
}
