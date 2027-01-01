// Sequential, streaming offline batch-import pipeline for the DSH-EDU
// Personal Subject Bookshelf.
//
// Processes one file at a time under a strict per-file byte budget:
// read stream -> analyze ONCE -> persist via EduMaterialIntakePipeline -> release bytes.
// Never buffers multiple large files in memory simultaneously and NEVER
// implicitly stages or sends chat messages to any model.
//
// Kept outside lib/ui/ with ZERO lib/ui/ imports to obey
// test/arch/import_direction_test.dart.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/attachment_files_ohos.dart';
import '../state/attachments.dart' show maxAttachments, maxFileBytes, maxImageBytes, maxMessageBytes;
import 'edu_bookshelf_model.dart';
import 'edu_bookshelf_store.dart';
import 'edu_material_parser.dart';
import 'edu_workspace_bridge.dart';

/// Maximum bytes read into memory for any single file during bookshelf batch
/// import (48 MiB, aligned with [edu_material_parser.dart]'s offline archive cap).
const int kEduBatchImportMaxFileBytes = 48 * 1024 * 1024;

/// Native OHOS batch limits aligned with `AttachmentFileStore.ets`.
const int kEduBatchImportOhosMaxFiles = maxAttachments;
const int kEduBatchImportOhosMaxImageBytes = maxImageBytes;
const int kEduBatchImportOhosMaxTotalBytes = maxMessageBytes;

/// Lazy single-file byte source for sequential bookshelf batch import.
///
/// Raw bytes are only opened while importing this specific entry, bounded chunk
/// by chunk against [kEduBatchImportMaxFileBytes], and eligible for GC as soon
/// as this file is analyzed and persisted.
final class EduBatchImportSource {
  const EduBatchImportSource({
    required this.fileName,
    required this.openRead,
    this.declaredSizeBytes,
    this.preFlightError,
  });

  /// Convenience source for already-in-memory bytes (e.g. unit/widget tests).
  factory EduBatchImportSource.fromBytes({
    required String fileName,
    required Uint8List bytes,
    int? declaredSizeBytes,
    String? preFlightError,
  }) => EduBatchImportSource(
    fileName: fileName,
    declaredSizeBytes: declaredSizeBytes ?? bytes.length,
    preFlightError: preFlightError,
    openRead: () => Stream<Uint8List>.value(bytes),
  );

  final String fileName;
  final int? declaredSizeBytes;
  final Stream<Uint8List> Function() openRead;

  /// Optional platform-reported failure discovered before opening the stream.
  final String? preFlightError;
}

/// One successfully analyzed and persisted material inside a batch import.
final class EduBatchImportSuccess {
  const EduBatchImportSuccess({
    required this.fileName,
    required this.record,
    this.warning,
  });

  final String fileName;
  final EduMaterialRecord record;
  final String? warning;
}

/// One rejected or unreadable entry inside a batch import with an explicit reason.
final class EduBatchImportFailure {
  const EduBatchImportFailure({
    required this.fileName,
    required this.reason,
  });

  final String fileName;
  final String reason;
}

/// Summary report produced by [EduBookshelfBatchImporter.importSources].
final class EduBatchImportReport {
  const EduBatchImportReport({
    required this.subjectName,
    required this.succeeded,
    required this.failed,
  });

  final String subjectName;
  final List<EduBatchImportSuccess> succeeded;
  final List<EduBatchImportFailure> failed;

  int get total => succeeded.length + failed.length;
  bool get hasSuccess => succeeded.isNotEmpty;
  bool get hasFailure => failed.isNotEmpty;

  /// Formats a concise Chinese user-facing summary of the batch outcome.
  String formatSummary() {
    if (total == 0) return '未选择可导入的文件';
    if (succeeded.isNotEmpty && failed.isEmpty) {
      return '已导入 ${succeeded.length} 份到「$subjectName」';
    }
    final detail = failed
        .take(2)
        .map((f) => '${f.fileName}（${f.reason}）')
        .join('；');
    final overflow = failed.length > 2 ? ' 等 ${failed.length} 份' : '';
    if (succeeded.isEmpty) {
      return '导入「$subjectName」失败（${failed.length} 份）：$detail$overflow';
    }
    return '已导入 ${succeeded.length} 份到「$subjectName」，${failed.length} 份失败：$detail$overflow';
  }
}

/// Signature matching [EduMaterialIntakePipeline.analyze] for test observation.
typedef EduBatchAnalyzeFn = EduAnalyzedIntake Function({
  required String fileName,
  required Uint8List bytes,
  required int maxChars,
});

/// Optional progress hook fired before each file in the batch starts.
typedef EduBatchProgressCallback = void Function({
  required int completed,
  required int total,
  required String currentFileName,
});

/// Pure-Dart sequential bookshelf batch importer.
///
/// Reads, extracts, and persists one file at a time so multi-file selection
/// never accumulates multiple raw buffers in memory and never triggers an
/// implicit model/chat send.
abstract final class EduBookshelfBatchImporter {
  static final RegExp _kControlCharsRe = RegExp(r'[\u0000-\u001F\u007F\u202A-\u202E\u2066-\u2069]');

  /// Streams [sources] one by one into [subjectName] on [bookshelf].
  ///
  /// Each file is read under [maxFileBytes], analyzed strictly once, persisted
  /// via [EduMaterialIntakePipeline.persistToBookshelf], and immediately
  /// released before moving to the next source. A failure in one file never
  /// aborts or corrupts other files in the batch.
  static Future<EduBatchImportReport> importSources({
    required EduBookshelfNotifier bookshelf,
    required String subjectName,
    required Iterable<EduBatchImportSource> sources,
    int maxFileBytes = kEduBatchImportMaxFileBytes,
    int maxChars = kEduDefaultMaxMaterialChars,
    DateTime Function()? clock,
    EduBatchAnalyzeFn? analyze,
    EduBatchProgressCallback? onProgress,
  }) async {
    final normalizedSubject = normalizeEduSubjectDisplayName(subjectName);
    final effectiveSubject = normalizedSubject.isEmpty ? '未分科' : normalizedSubject;
    final effectiveMaxBytes = maxFileBytes < 1 ? 1 : maxFileBytes;
    final effectiveAnalyze =
        analyze ??
        (({required String fileName, required Uint8List bytes, required int maxChars}) =>
            EduMaterialIntakePipeline.analyze(
              fileName: fileName,
              bytes: bytes,
              maxChars: maxChars,
            ));

    final succeeded = <EduBatchImportSuccess>[];
    final failed = <EduBatchImportFailure>[];
    final totalKnown = sources is List<EduBatchImportSource> ? sources.length : -1;
    var index = 0;

    for (final source in sources) {
      final displayName = _safeFileName(source.fileName);
      onProgress?.call(
        completed: index,
        total: totalKnown,
        currentFileName: displayName,
      );

      try {
        final preFlight = source.preFlightError?.trim();
        if (preFlight != null && preFlight.isNotEmpty) {
          failed.add(EduBatchImportFailure(fileName: displayName, reason: preFlight));
          continue;
        }

        final read = await _readSingleFileBounded(source, maxFileBytes: effectiveMaxBytes);
        if (read.error != null) {
          failed.add(EduBatchImportFailure(fileName: displayName, reason: read.error!));
          continue;
        }

        final analyzed = effectiveAnalyze(
          fileName: displayName,
          bytes: read.bytes!,
          maxChars: maxChars,
        );
        if (!analyzed.hasText) {
          failed.add(
            EduBatchImportFailure(
              fileName: displayName,
              reason: _emptyExtractionReason(analyzed),
            ),
          );
          continue;
        }

        final EduMaterialRecord record;
        try {
          record = await EduMaterialIntakePipeline.persistToBookshelf(
            bookshelf: bookshelf,
            subjectName: effectiveSubject,
            analyzed: analyzed,
            now: clock?.call(),
            strictPersist: true,
          );
        } on EduBookshelfReadException {
          rethrow;
        } on Object {
          failed.add(EduBatchImportFailure(fileName: displayName, reason: '写入本地书架失败'));
          continue;
        }
        succeeded.add(
          EduBatchImportSuccess(
            fileName: record.fileName,
            record: record,
            warning: record.warning,
          ),
        );
      } on Object catch (error) {
        failed.add(
          EduBatchImportFailure(
            fileName: displayName,
            reason: _formatRuntimeError(error),
          ),
        );
      } finally {
        index++;
      }
    }

    return EduBatchImportReport(
      subjectName: effectiveSubject,
      succeeded: List.unmodifiable(succeeded),
      failed: List.unmodifiable(failed),
    );
  }

  static Future<({Uint8List? bytes, String? error})> _readSingleFileBounded(
    EduBatchImportSource source, {
    required int maxFileBytes,
  }) async {
    final declared = source.declaredSizeBytes;
    if (declared != null) {
      if (declared == 0) {
        return (bytes: null, error: '文件内容为空');
      }
      if (declared > maxFileBytes) {
        return (bytes: null, error: '超过单份大小上限（${_formatByteLimit(maxFileBytes)}）');
      }
    }

    final builder = BytesBuilder(copy: false);
    var tooLarge = false;
    try {
      await for (final chunk in source.openRead()) {
        if (chunk.isEmpty) continue;
        if (chunk.length > maxFileBytes - builder.length) {
          tooLarge = true;
          break; // Cancels upstream subscription without retaining excess chunk.
        }
        builder.add(chunk);
      }
    } on Object {
      return (bytes: null, error: '读取文件失败');
    }

    if (tooLarge) {
      return (bytes: null, error: '超过单份大小上限（${_formatByteLimit(maxFileBytes)}）');
    }

    final bytes = builder.takeBytes();
    if (bytes.isEmpty) {
      return (bytes: null, error: '文件内容为空');
    }
    return (bytes: bytes, error: null);
  }

  static String _emptyExtractionReason(EduAnalyzedIntake analyzed) {
    final warning = analyzed.warning?.trim();
    if (warning != null && warning.isNotEmpty) return warning;
    return '未能提取到可读文字内容';
  }

  static String _formatRuntimeError(Object error) {
    if (error is EduBookshelfReadException) return '书架暂时无法读取，请稍后重试';
    if (error is FileSystemException) return '写入本地书架失败';
    if (error is FormatException) {
      final msg = error.message.trim();
      return msg.isEmpty ? '文件格式异常' : msg;
    }
    return '处理文件时出错';
  }

  static String _safeFileName(String raw) {
    final cleaned = raw.replaceAll(_kControlCharsRe, '').trim();
    if (cleaned.isEmpty) return '未命名资料';
    return cleaned.length > 255 ? cleaned.substring(0, 255) : cleaned;
  }

  static String _formatByteLimit(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
    final mib = bytes / (1024 * 1024);
    return mib == mib.roundToDouble() ? '${mib.round()} MiB' : '${mib.toStringAsFixed(1)} MiB';
  }
}

/// Platform picker runner that selects one or more files lazily and passes them
/// to [consumeSources]. Returns `null` when the user cancels selection.
///
/// Overridable in tests via [eduBatchImportRunnerProvider] to supply synthetic
/// lazy sources without invoking platform file dialogs.
typedef EduBatchImportSourceRunner = Future<EduBatchImportReport?> Function(
  Future<EduBatchImportReport> Function(Iterable<EduBatchImportSource> sources) consumeSources,
);

/// Default multi-file picker runner for bookshelf batch import.
///
/// Uses [FilePicker.pickFiles] (lazy [PlatformFile.readAsByteStream]) on
/// mobile/desktop and [OhosAttachmentFiles.consume] on HarmonyOS so raw file
/// bytes are only ever read one file at a time inside [consumeSources].
EduBatchImportSourceRunner createEduBatchImportRunner({String? operatingSystem}) {
  final os = operatingSystem ?? (kIsWeb ? 'web' : Platform.operatingSystem);
  if (os == 'ohos') {
    const ohosFiles = OhosAttachmentFiles();
    final ohosPerFileLimit = math.min(kEduBatchImportMaxFileBytes, maxFileBytes);
    final ohosTotalLimit = math.min(ohosPerFileLimit * kEduBatchImportOhosMaxFiles, kEduBatchImportOhosMaxTotalBytes);
    return (consumeSources) => ohosFiles.consume<EduBatchImportReport?>(
      limit: kEduBatchImportOhosMaxFiles,
      maxFileBytes: ohosPerFileLimit,
      maxTotalBytes: ohosTotalLimit,
      maxImageBytes: kEduBatchImportOhosMaxImageBytes,
      allowEmpty: false,
      use: (entries) async {
        if (entries.isEmpty) return null;
        final sources = entries.map(
          (entry) => EduBatchImportSource(
            fileName: entry.name,
            declaredSizeBytes: entry.size,
            preFlightError: _ohosProblemToReason(entry.problem),
            openRead: entry.readAsByteStream,
          ),
        );
        return consumeSources(sources);
      },
    );
  }
  return (consumeSources) async {
    final picked = await FilePicker.pickFiles();
    if (picked.isEmpty) return null;
    // Iterable.map is lazy: bytes are never read until importSources reaches each file.
    final sources = picked.map(
      (file) => EduBatchImportSource(
        fileName: file.name,
        declaredSizeBytes: file.lengthSync(),
        openRead: file.readAsByteStream,
      ),
    );
    return consumeSources(sources);
  };
}

String? _ohosProblemToReason(String? problem) => switch (problem) {
  null => null,
  'file_too_large' || 'image_too_large' || 'total_too_large' => '超过单份大小上限',
  'empty' => '文件内容为空',
  'too_many' => '超出单次选择数量上限',
  _ => '无法读取所选文件',
};

/// Injectable Riverpod provider for platform multi-file bookshelf batch import.
final eduBatchImportRunnerProvider = Provider<EduBatchImportSourceRunner>(
  (ref) => createEduBatchImportRunner(),
);
