// Pure-Dart board image asset descriptor and letterbox-free normalized
// spotlight geometry for DSH-EDU infinite whiteboards.
// Kept outside lib/ui/ to obey test/arch/import_direction_test.dart.

import 'dart:math' as math;
import 'dart:ui' show Rect;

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
