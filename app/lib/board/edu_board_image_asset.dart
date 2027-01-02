// Pure-Dart board image asset descriptor and letterbox-free normalized
// spotlight geometry for DSH-EDU infinite whiteboards.
// Kept outside lib/ui/ to obey test/arch/import_direction_test.dart.

import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

final _safeAssetIdRe = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$');
const _allowedImageMimeTypes = <String>{'image/jpeg', 'image/png', 'image/webp'};

/// Returns true iff [raw] is a host-allocated asset ID free of path separators,
/// traversal sequences, or control characters.
bool isValidEduBoardAssetId(String? raw) {
  if (raw == null || raw.isEmpty || raw.contains('..')) return false;
  return _safeAssetIdRe.hasMatch(raw);
}

/// Normalized `[x, y, width, height]` spotlight region in `[0.0, 1.0]` over the
/// orientation-corrected displayed image (excluding letterboxing).
final class EduBoardImageSpotlight {
  const EduBoardImageSpotlight({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.label,
    this.color = 'amber',
    this.atPhrase,
  });

  final double x;
  final double y;
  final double width;
  final double height;
  final String? label;
  final String color;
  final String? atPhrase;

  double get right => x + width;
  double get bottom => y + height;

  /// Converts `[x, y, width, height]` into normalized LTRB `[0, 1]` coordinates.
  Rect toLeftTopRightBottom() => Rect.fromLTRB(x, y, right, bottom);

  Map<String, Object?> toJson() => {
    'region': [x, y, width, height],
    if (label != null && label!.trim().isNotEmpty) 'label': label!.trim(),
    if (color != 'amber') 'color': color,
    if (atPhrase != null && atPhrase!.trim().isNotEmpty) 'atPhrase': atPhrase!.trim(),
  };

  /// Parses either a 4-element `[x, y, w, h]` list or a map containing
  /// `region: [x, y, w, h]` or `{x, y, w|width, h|height}` (plus optional
  /// `label`, `color`, `atPhrase`). Rejects non-finite, empty, or out-of-range
  /// rectangles cleanly.
  static EduBoardImageSpotlight? tryParse(Object? raw) {
    List<Object?>? tuple;
    String? label;
    String color = 'amber';
    String? atPhrase;

    if (raw is List) {
      tuple = raw;
    } else if (raw is Map) {
      if (raw['region'] is List) {
        tuple = raw['region'] as List<Object?>;
      } else {
        tuple = [raw['x'], raw['y'], raw['w'] ?? raw['width'], raw['h'] ?? raw['height']];
      }
      label = _nonEmptyStr(raw['label'] ?? raw['note']);
      color = _nonEmptyStr(raw['color']) ?? 'amber';
      atPhrase = _nonEmptyStr(raw['atPhrase'] ?? raw['at_phrase'] ?? raw['word']);
    } else {
      return null;
    }

    if (tuple.length != 4) return null;
    final x = _finiteDouble(tuple[0]);
    final y = _finiteDouble(tuple[1]);
    final w = _finiteDouble(tuple[2]);
    final h = _finiteDouble(tuple[3]);
    if (x == null || y == null || w == null || h == null) return null;

    const eps = 1e-6;
    if (x < -eps || y < -eps || w <= eps || h <= eps) return null;
    if (x + w > 1.0 + eps || y + h > 1.0 + eps) return null;

    final cx = x.clamp(0.0, 1.0);
    final cy = y.clamp(0.0, 1.0);
    final cw = math.min(w, 1.0 - cx);
    final ch = math.min(h, 1.0 - cy);
    if (cw <= eps || ch <= eps) return null;

    return EduBoardImageSpotlight(
      x: cx,
      y: cy,
      width: cw,
      height: ch,
      label: label,
      color: color,
      atPhrase: atPhrase,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduBoardImageSpotlight &&
          x == other.x &&
          y == other.y &&
          width == other.width &&
          height == other.height &&
          label == other.label &&
          color == other.color &&
          atPhrase == other.atPhrase;

  @override
  int get hashCode => Object.hash(x, y, width, height, label, color, atPhrase);
}

/// Immutable host-allocated descriptor for an offline whiteboard image asset.
///
/// Storing orientation-corrected [width] and [height] lets cards reserve exact
/// aspect-ratio geometry before bytes decode or when an asset is missing.
final class EduBoardImageAsset {
  const EduBoardImageAsset({
    required this.assetId,
    required this.width,
    required this.height,
    required this.mimeType,
    this.caption,
    this.sourceLabel,
    this.altText,
    this.sha256,
  });

  final String assetId;
  final int width;
  final int height;
  final String mimeType;
  final String? caption;
  final String? sourceLabel;
  final String? altText;
  final String? sha256;

  /// Intrinsic orientation-corrected aspect ratio (`width / height`).
  double get aspectRatio => width / height;

  /// Bounded aspect ratio for card framing so extreme panoramas/strips never
  /// collapse or explode vertical whiteboard layout.
  double get displayAspectRatio => aspectRatio.clamp(0.45, 2.6).toDouble();

  String get fileExtension => switch (mimeType) {
    'image/png' => 'png',
    'image/webp' => 'webp',
    _ => 'jpg',
  };

  Map<String, Object?> toJson() => {
    'assetId': assetId,
    'width': width,
    'height': height,
    'mimeType': mimeType,
    if (caption != null && caption!.trim().isNotEmpty) 'caption': caption!.trim(),
    if (sourceLabel != null && sourceLabel!.trim().isNotEmpty) 'sourceLabel': sourceLabel!.trim(),
    if (altText != null && altText!.trim().isNotEmpty) 'altText': altText!.trim(),
    if (sha256 != null && sha256!.trim().isNotEmpty) 'sha256': sha256!.trim(),
  };

  static EduBoardImageAsset? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final assetId = _nonEmptyStr(raw['assetId'] ?? raw['asset_id']);
    if (!isValidEduBoardAssetId(assetId)) return null;

    final width = _positiveBoundedInt(raw['width']);
    final height = _positiveBoundedInt(raw['height']);
    if (width == null || height == null) return null;

    final rawMime = _nonEmptyStr(raw['mimeType'] ?? raw['mime_type'])?.toLowerCase();
    if (rawMime == null || !_allowedImageMimeTypes.contains(rawMime)) return null;

    return EduBoardImageAsset(
      assetId: assetId!,
      width: width,
      height: height,
      mimeType: rawMime,
      caption: _nonEmptyStr(raw['caption']),
      sourceLabel: _nonEmptyStr(raw['sourceLabel'] ?? raw['source_label']),
      altText: _nonEmptyStr(raw['altText'] ?? raw['alt_text']),
      sha256: _nonEmptyStr(raw['sha256']),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduBoardImageAsset &&
          assetId == other.assetId &&
          width == other.width &&
          height == other.height &&
          mimeType == other.mimeType &&
          caption == other.caption &&
          sourceLabel == other.sourceLabel &&
          altText == other.altText &&
          sha256 == other.sha256;

  @override
  int get hashCode => Object.hash(assetId, width, height, mimeType, caption, sourceLabel, altText, sha256);
}

/// Computes the exact fitted image content rectangle inside [containerRect]
/// under `BoxFit.contain`, excluding any top/bottom or left/right letterboxing.
Rect computeFittedImageRect({
  required Rect containerRect,
  required double imageWidth,
  required double imageHeight,
}) {
  if (!containerRect.isFinite || containerRect.isEmpty) return Rect.zero;
  if (!imageWidth.isFinite || !imageHeight.isFinite || imageWidth <= 0 || imageHeight <= 0) {
    return containerRect;
  }
  final scale = math.min(containerRect.width / imageWidth, containerRect.height / imageHeight);
  final drawnW = imageWidth * scale;
  final drawnH = imageHeight * scale;
  final left = containerRect.left + (containerRect.width - drawnW) * 0.5;
  final top = containerRect.top + (containerRect.height - drawnH) * 0.5;
  return Rect.fromLTWH(left, top, drawnW, drawnH);
}

/// Maps a normalized [spotlight] (`[0, 1]` over orientation-corrected image
/// pixels) into [containerRect] coordinates through the actual `BoxFit.contain`
/// image content rectangle, guaranteeing no drift into letterbox margins.
Rect resolveImageSpotlightRect({
  required Rect containerRect,
  required double imageWidth,
  required double imageHeight,
  required EduBoardImageSpotlight spotlight,
}) {
  final fitted = computeFittedImageRect(
    containerRect: containerRect,
    imageWidth: imageWidth,
    imageHeight: imageHeight,
  );
  if (fitted.isEmpty) return Rect.zero;
  final norm = spotlight.toLeftTopRightBottom();
  return Rect.fromLTRB(
    fitted.left + norm.left * fitted.width,
    fitted.top + norm.top * fitted.height,
    fitted.left + norm.right * fitted.width,
    fitted.top + norm.bottom * fitted.height,
  );
}

/// Immutable 2D pan/zoom transform (`scale`, `translation`) in viewport space
/// matching Flutter's `Matrix4` layout `screen = scale * child + translation`.
final class EduBoardImageViewportTransform {
  const EduBoardImageViewportTransform({this.scale = 1.0, this.translation = Offset.zero});

  static const identity = EduBoardImageViewportTransform();

  final double scale;
  final Offset translation;

  /// True whenever the viewport is meaningfully magnified beyond `1.0x`.
  bool get isZoomed => scale > 1.01;

  static EduBoardImageViewportTransform lerp(
    EduBoardImageViewportTransform a,
    EduBoardImageViewportTransform b,
    double t,
  ) {
    final clampedT = t.isFinite ? t.clamp(0.0, 1.0).toDouble() : (t == double.infinity ? 1.0 : 0.0);
    final aScale = a.scale.isFinite && a.scale > 0 ? a.scale : 1.0;
    final bScale = b.scale.isFinite && b.scale > 0 ? b.scale : 1.0;
    final aDx = a.translation.dx.isFinite ? a.translation.dx : 0.0;
    final bDx = b.translation.dx.isFinite ? b.translation.dx : 0.0;
    final aDy = a.translation.dy.isFinite ? a.translation.dy : 0.0;
    final bDy = b.translation.dy.isFinite ? b.translation.dy : 0.0;
    return EduBoardImageViewportTransform(
      scale: aScale + (bScale - aScale) * clampedT,
      translation: Offset(aDx + (bDx - aDx) * clampedT, aDy + (bDy - aDy) * clampedT),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduBoardImageViewportTransform && scale == other.scale && translation == other.translation;

  @override
  int get hashCode => Object.hash(scale, translation);

  @override
  String toString() => 'EduBoardImageViewportTransform(scale: $scale, translation: $translation)';
}

/// Clamps [scale] and [translation] so the scaled child strictly covers
/// [viewportSize] without exposing blank margin outside the image frame.
EduBoardImageViewportTransform clampEduImageViewportTransform({
  required Size viewportSize,
  required double scale,
  required Offset translation,
  double minScale = 1.0,
  double maxScale = 5.0,
}) {
  if (!viewportSize.width.isFinite ||
      !viewportSize.height.isFinite ||
      viewportSize.width <= 0 ||
      viewportSize.height <= 0) {
    return EduBoardImageViewportTransform.identity;
  }
  final safeMin = minScale.isFinite && minScale > 0 ? minScale : 1.0;
  final safeMax = maxScale.isFinite && maxScale >= safeMin ? maxScale : safeMin;
  final safeScale = scale.isFinite ? scale.clamp(safeMin, safeMax).toDouble() : safeMin;
  final minTx = math.min(0.0, viewportSize.width - viewportSize.width * safeScale);
  final minTy = math.min(0.0, viewportSize.height - viewportSize.height * safeScale);
  final tx = translation.dx.isFinite ? translation.dx.clamp(minTx, 0.0).toDouble() : 0.0;
  final ty = translation.dy.isFinite ? translation.dy.clamp(minTy, 0.0).toDouble() : 0.0;
  return EduBoardImageViewportTransform(scale: safeScale, translation: Offset(tx, ty));
}

/// Computes an automatic pan/zoom transform that frames [spotlight] at a
/// comfortable reading scale inside [viewportSize] when new content or a new
/// highlight is written onto a dense PDF page or diagram.
///
/// Uses tighter horizontal padding (`5%` per side) than vertical padding
/// (`14%` per side) so even full-column lines on an A4 page zoom past paper
/// margins while keeping surrounding context lines visible above and below.
EduBoardImageViewportTransform computeEduImageAutoFocusTransform({
  required Size viewportSize,
  required double imageWidth,
  required double imageHeight,
  EduBoardImageSpotlight? spotlight,
  double minScale = 1.0,
  double maxScale = 3.2,
  double horizontalPaddingFraction = 0.05,
  double verticalPaddingFraction = 0.14,
  double minEffectiveZoom = 1.08,
}) {
  if (spotlight == null) return EduBoardImageViewportTransform.identity;
  if (!viewportSize.width.isFinite ||
      !viewportSize.height.isFinite ||
      viewportSize.width <= 0 ||
      viewportSize.height <= 0) {
    return EduBoardImageViewportTransform.identity;
  }
  final container = Offset.zero & viewportSize;
  final fitted = computeFittedImageRect(
    containerRect: container,
    imageWidth: imageWidth,
    imageHeight: imageHeight,
  );
  if (fitted.isEmpty || !fitted.isFinite) return EduBoardImageViewportTransform.identity;

  final spotRect = resolveImageSpotlightRect(
    containerRect: container,
    imageWidth: imageWidth,
    imageHeight: imageHeight,
    spotlight: spotlight,
  ).intersect(fitted);
  if (spotRect.isEmpty || !spotRect.isFinite || spotRect.width <= 0 || spotRect.height <= 0) {
    return EduBoardImageViewportTransform.identity;
  }

  final hPad = horizontalPaddingFraction.isFinite ? horizontalPaddingFraction.clamp(0.0, 0.4).toDouble() : 0.05;
  final vPad = verticalPaddingFraction.isFinite ? verticalPaddingFraction.clamp(0.0, 0.4).toDouble() : 0.14;
  final usableW = viewportSize.width * (1.0 - 2.0 * hPad);
  final usableH = viewportSize.height * (1.0 - 2.0 * vPad);
  if (usableW <= 0 || usableH <= 0) return EduBoardImageViewportTransform.identity;

  final safeMinEffective = minEffectiveZoom.isFinite && minEffectiveZoom >= 1.0 ? minEffectiveZoom : 1.08;
  final rawScale = math.min(usableW / spotRect.width, usableH / spotRect.height);
  if (!rawScale.isFinite || rawScale < safeMinEffective) {
    return EduBoardImageViewportTransform.identity;
  }

  final safeMin = minScale.isFinite && minScale > 0 ? minScale : 1.0;
  final safeMax = maxScale.isFinite && maxScale >= safeMin ? maxScale : safeMin;
  final targetScale = rawScale.clamp(safeMin, safeMax).toDouble();
  final tx = viewportSize.width * 0.5 - spotRect.center.dx * targetScale;
  final ty = viewportSize.height * 0.5 - spotRect.center.dy * targetScale;
  return clampEduImageViewportTransform(
    viewportSize: viewportSize,
    scale: targetScale,
    translation: Offset(tx, ty),
    minScale: safeMin,
    maxScale: safeMax,
  );
}

/// Computes a clamped viewport transform when zooming from [current] to
/// [targetScale] while anchoring [focalPoint] (in viewport coordinates) under
/// the user's tap or cursor.
EduBoardImageViewportTransform computeEduImageFocalZoomTransform({
  required Size viewportSize,
  required EduBoardImageViewportTransform current,
  required double targetScale,
  required Offset focalPoint,
  double minScale = 1.0,
  double maxScale = 5.0,
}) {
  if (!viewportSize.width.isFinite ||
      !viewportSize.height.isFinite ||
      viewportSize.width <= 0 ||
      viewportSize.height <= 0) {
    return EduBoardImageViewportTransform.identity;
  }
  final safeMin = minScale.isFinite && minScale > 0 ? minScale : 1.0;
  final safeMax = maxScale.isFinite && maxScale >= safeMin ? maxScale : safeMin;
  final clampedTarget = targetScale.isFinite ? targetScale.clamp(safeMin, safeMax).toDouble() : safeMin;
  if (safeMin <= 1.001 && clampedTarget <= 1.001) {
    return EduBoardImageViewportTransform.identity;
  }

  final curScale = current.scale.isFinite && current.scale > 0 ? current.scale : 1.0;
  final curTx = current.translation.dx.isFinite ? current.translation.dx : 0.0;
  final curTy = current.translation.dy.isFinite ? current.translation.dy : 0.0;
  final focalX = focalPoint.dx.isFinite ? focalPoint.dx.clamp(0.0, viewportSize.width).toDouble() : viewportSize.width * 0.5;
  final focalY = focalPoint.dy.isFinite ? focalPoint.dy.clamp(0.0, viewportSize.height).toDouble() : viewportSize.height * 0.5;

  final childX = (focalX - curTx) / curScale;
  final childY = (focalY - curTy) / curScale;
  final newTx = focalX - childX * clampedTarget;
  final newTy = focalY - childY * clampedTarget;

  return clampEduImageViewportTransform(
    viewportSize: viewportSize,
    scale: clampedTarget,
    translation: Offset(newTx, newTy),
    minScale: safeMin,
    maxScale: safeMax,
  );
}

double? _finiteDouble(Object? raw) => raw is num && raw.isFinite ? raw.toDouble() : null;

int? _positiveBoundedInt(Object? raw) {
  if (raw is! num || !raw.isFinite) return null;
  final value = raw.round();
  if (value <= 0 || value > 16384 || (raw.toDouble() - value).abs() > 1e-6) return null;
  return value;
}

String? _nonEmptyStr(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}
