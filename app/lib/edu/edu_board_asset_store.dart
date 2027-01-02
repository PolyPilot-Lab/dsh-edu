// Offline scoped local image asset store for DSH-EDU whiteboards.
//
// Allocates immutable content-addressed `assetId`s, normalizes EXIF orientation
// and strips metadata via `edu_image_crop.dart`, and serializes atomic writes
// through `EduPersistenceQueue`. Kept outside lib/ui/ to obey
// test/arch/import_direction_test.dart.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:path_provider/path_provider.dart';

import '../board/edu_board_image_asset.dart';
import '../state/attachments.dart' show maxImageBytes;
import 'edu_bookshelf_store.dart' show EduPersistenceQueue;
import 'edu_image_crop.dart';

/// Factory returning the root directory where board image assets are persisted.
typedef EduBoardAssetRootDirProvider = Future<Directory> Function();

/// Default on-device storage root: `<ApplicationSupportDirectory>/edu_board_assets/`.
Future<Directory> defaultEduBoardAssetRootDir() async {
  final support = await getApplicationSupportDirectory();
  return Directory('${support.path}${Platform.pathSeparator}edu_board_assets');
}

/// Scoped, offline, atomic local repository for host-allocated board images.
class EduBoardAssetStore {
  EduBoardAssetStore({EduBoardAssetRootDirProvider? rootDir}) : _rootDir = rootDir ?? defaultEduBoardAssetRootDir;

  final EduBoardAssetRootDirProvider _rootDir;
  // Store instances can overlap during a workspace change. Register the
  // import before decoding so a later delete/clear always runs after it.
  static final _queue = EduPersistenceQueue();

  /// Use the complete, case-sensitive identity, including Unicode and separators.
  /// A scope must never become the root directory or alias a different board.
  static String sanitizeScope(String rawScope) => sha256.convert(utf8.encode(rawScope)).toString();

  /// Validates, EXIF-normalizes, downscales, strips metadata from [bytes], and
  /// stores the resulting bitmap atomically under [scope].
  ///
  /// Returns an immutable [EduBoardImageAsset] with content-addressed `assetId`
  /// and orientation-corrected pixel dimensions, or `null` if [bytes] is
  /// unsupported, corrupt, animated, or exceeds safety budgets.
  Future<EduBoardImageAsset?> ingestBytes({
    required String scope,
    required Uint8List bytes,
    String sourceName = 'board_image.jpg',
    EduCropRect cropRect = EduCropRect.full,
    int quarterTurns = 0,
    int maxDimension = kEduImageCropDefaultMaxDimension,
    String? caption,
    String? sourceLabel,
    String? altText,
  }) async {
    if (bytes.isEmpty || bytes.length > maxImageBytes) return null;
    final snapshot = Uint8List.fromList(bytes);
    return _queue.run(() async {
      final cropped = await cropEduImage(
        bytes: snapshot,
        name: sourceName,
        rect: cropRect,
        quarterTurns: quarterTurns,
        maxDimension: maxDimension,
      );
      if (!cropped.ok ||
          cropped.bytes == null ||
          cropped.mediaType == null ||
          cropped.croppedWidth == null ||
          cropped.croppedHeight == null) {
        return null;
      }

      final normalizedBytes = cropped.bytes!;
      final digest = sha256.convert(normalizedBytes).toString();
      final assetId = 'img_${digest.substring(0, 16)}';
      final asset = EduBoardImageAsset.tryParse({
        'assetId': assetId,
        'width': cropped.croppedWidth!,
        'height': cropped.croppedHeight!,
        'mimeType': cropped.mediaType!,
        'caption': caption,
        'sourceLabel': sourceLabel,
        'altText': altText,
        'sha256': digest,
      });
      if (asset == null) return null;

      final scopeDir = await _scopeDir(scope, create: true);
      final target = File('${scopeDir.path}${Platform.pathSeparator}${asset.assetId}.${asset.fileExtension}');
      if (await target.exists() &&
          await target.length() == normalizedBytes.length &&
          (await sha256.bind(target.openRead()).first).toString() == digest) {
        return asset;
      }
      final staging = await scopeDir.createTemp('.import-');
      try {
        final tmp = File('${staging.path}${Platform.pathSeparator}image');
        await tmp.writeAsBytes(normalizedBytes, flush: true);
        await tmp.rename(target.path);
      } finally {
        await staging.delete(recursive: true);
      }
      return asset;
    });
  }

  /// Resolves the on-device file for [assetId] within [scope], or `null` when
  /// [assetId] is invalid or the file is absent (never throws on missing asset).
  Future<File?> resolveFile({required String scope, required String assetId, String? preferredExtension}) async {
    if (!isValidEduBoardAssetId(assetId)) return null;
    return _queue.run(() => _find(scope, assetId, preferredExtension));
  }

  Future<File?> _find(String scope, String assetId, String? preferredExtension) async {
    final scopeDir = await _scopeDir(scope, create: false);
    if (!await scopeDir.exists()) return null;
    final exts = <String>[
      if (preferredExtension != null && const ['jpg', 'png', 'webp'].contains(preferredExtension)) preferredExtension,
      'jpg',
      'png',
      'webp',
    ];
    final checked = <String>{};
    for (final ext in exts) {
      if (!checked.add(ext)) continue;
      final candidate = File('${scopeDir.path}${Platform.pathSeparator}$assetId.$ext');
      if (await candidate.exists()) return candidate;
    }
    return null;
  }

  /// Reads raw bytes for [assetId] in [scope], returning `null` if missing or unreadable.
  Future<Uint8List?> readBytes({required String scope, required String assetId, String? preferredExtension}) async {
    if (!isValidEduBoardAssetId(assetId)) return null;
    return _queue.run(() async {
      try {
        final file = await _find(scope, assetId, preferredExtension);
        if (file == null || await file.length() > maxImageBytes) return null;
        final data = await file.readAsBytes();
        if (data.isEmpty) return null;
        // A case-insensitive volume can resolve an uppercase alias of the same file.
        final canonical = assetId.toLowerCase();
        if (RegExp(r'^img_[0-9a-f]{16}$').hasMatch(canonical) &&
            !sha256.convert(data).toString().startsWith(canonical.substring(4))) {
          return null;
        }
        return data;
      } on FileSystemException {
        return null;
      }
    });
  }

  /// Deletes a single stored asset inside [scope]. Returns true if removed.
  Future<bool> deleteAsset({required String scope, required String assetId}) async {
    if (!isValidEduBoardAssetId(assetId)) return false;
    return _queue.run(() async {
      final scopeDir = await _scopeDir(scope, create: false);
      if (!await scopeDir.exists()) return false;
      var removed = false;
      for (final ext in const ['jpg', 'png', 'webp']) {
        final candidate = File('${scopeDir.path}${Platform.pathSeparator}$assetId.$ext');
        if (await candidate.exists()) {
          await candidate.delete();
          removed = true;
        }
      }
      return removed;
    });
  }

  /// Removes every persisted asset stored under [scope].
  Future<void> clearScope(String scope) => _queue.run(() async {
    final scopeDir = await _scopeDir(scope, create: false);
    if (await scopeDir.exists()) {
      await scopeDir.delete(recursive: true);
    }
  });

  Future<Directory> _scopeDir(String scope, {required bool create}) async {
    final root = await _rootDir();
    final dir = Directory('${root.path}${Platform.pathSeparator}${sanitizeScope(scope)}');
    if (create && !await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }
}
