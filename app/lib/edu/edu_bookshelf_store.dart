// Offline atomic repository & Riverpod store for the DSH-EDU Personal Subject
// Bookshelf & Study Resource Repository.
// Kept outside lib/ui/ to obey test/arch/import_direction_test.dart.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'edu_bookshelf_model.dart';

/// Factory returning the root directory where bookshelf persistence files live.
typedef EduBookshelfRootDirProvider = Future<Directory> Function();

/// Default on-device storage root: `<ApplicationSupportDirectory>/edu_bookshelf/`.
Future<Directory> defaultEduBookshelfRootDir() async {
  final support = await getApplicationSupportDirectory();
  return Directory('${support.path}${Platform.pathSeparator}edu_bookshelf');
}

/// Atomic temp-file-and-rename JSON persistence for [EduBookshelfState].
class EduBookshelfRepository {
  EduBookshelfRepository({
    Future<Directory> Function()? rootDir,
    this.fileName = defaultFileName,
  }) : rootDir = rootDir ?? defaultEduBookshelfRootDir;

  static const String defaultFileName = 'bookshelf.json';

  final Future<Directory> Function() rootDir;
  final String fileName;

  Future<void> _writeQueue = Future.value();
  int _writeSequence = 0;

  /// Resolves the canonical bookshelf JSON file under [rootDir].
  Future<File> storageFile() async {
    final dir = await rootDir();
    return File('${dir.path}${Platform.pathSeparator}$fileName');
  }

  /// Missing and malformed files keep their existing empty-shelf behavior.
  /// Storage errors must reach callers before they can replace an unread shelf.
  Future<EduBookshelfState> load() async {
    // Drain any in-flight save from this repository instance before reading.
    try {
      await _writeQueue;
    } on Object {
      // Previous write error should not prevent attempting a read.
    }
    final file = await storageFile();
    try {
      return EduBookshelfState.parse(utf8.decode(await file.readAsBytes()));
    } on PathNotFoundException {
      return EduBookshelfState.empty;
    } on FormatException {
      return EduBookshelfState.empty;
    }
  }

  /// Persists [state] atomically via sibling temp-file write + flush + rename.
  /// Concurrent calls are serialized to preserve write ordering.
  Future<void> save(EduBookshelfState state) {
    return _enqueue(() async {
      final dir = await rootDir();
      await dir.create(recursive: true);
      final target = File('${dir.path}${Platform.pathSeparator}$fileName');
      final stamp = DateTime.now().microsecondsSinceEpoch;
      final seq = ++_writeSequence;
      final temp = File('${target.path}.tmp.$stamp.$seq');
      final encoded = state.toJsonString();
      try {
        await temp.writeAsString(encoded, flush: true);
        await temp.rename(target.path);
      } catch (_) {
        try {
          if (await temp.exists()) await temp.delete();
        } on FileSystemException {
          // Best-effort cleanup of failed temp artifact.
        }
        rethrow;
      }
    });
  }

  /// Removes the persisted bookshelf file if present.
  Future<void> clear() {
    return _enqueue(() async {
      final file = await storageFile();
      if (await file.exists()) {
        await file.delete();
      }
    });
  }

  Future<void> _enqueue(Future<void> Function() action) {
    final run = _writeQueue.then((_) => action(), onError: (_) => action());
    _writeQueue = run.then((_) {}, onError: (_) {});
    return run;
  }
}

/// Clock source for bookshelf timestamps; overridable in tests.
final eduBookshelfClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Repository provider for bookshelf persistence; overridable in tests.
final eduBookshelfRepoProvider = Provider<EduBookshelfRepository>(
  (ref) => EduBookshelfRepository(),
);

final class EduBookshelfReadException implements Exception {
  const EduBookshelfReadException(this.cause);

  final Object cause;
}

/// Riverpod notifier managing offline personal subject books, imported
/// materials, whiteboard links, exam countdowns, and provenance lookup.
class EduBookshelfNotifier extends Notifier<EduBookshelfState> {
  Future<void> _loading = Future.value();
  int _idCounter = 0;

  EduBookshelfRepository get _repo => ref.read(eduBookshelfRepoProvider);

  String _nowIso() => ref.read(eduBookshelfClockProvider)().toUtc().toIso8601String();

  /// Concurrent writers must share the same read before deriving new state.
  Future<void> get ready async {
    final pending = _loading;
    try {
      await pending;
    } on EduBookshelfReadException {
      if (!ref.mounted) rethrow;
      if (identical(pending, _loading)) _loading = _hydrate(_repo);
      await _loading;
    }
  }

  @override
  EduBookshelfState build() {
    final repo = ref.watch(eduBookshelfRepoProvider);
    // Background hydration can fail before anyone awaits ready.
    _loading = _hydrate(repo)..ignore();
    return EduBookshelfState.empty;
  }

  Future<EduBookshelfState> _hydrate(EduBookshelfRepository repo) async {
    final EduBookshelfState loaded;
    try {
      loaded = await repo.load();
    } on Object catch (error) {
      throw EduBookshelfReadException(error);
    }
    if (ref.mounted) state = loaded;
    return loaded;
  }

  /// Keep the last known state visible while a reload is in flight or fails.
  Future<EduBookshelfState> reload() {
    final repo = _repo;
    final next = _loading.then((_) => _hydrate(repo), onError: (_) => _hydrate(repo));
    _loading = next;
    return next;
  }

  /// Returns an existing subject book matching [name] (case- and whitespace-
  /// normalized), or creates and persists a new one.
  ///
  /// When [examDateIso] is provided for an existing book whose exam date differs,
  /// the exam date is updated atomically.
  Future<EduSubjectBook> ensureSubject(String name, {String? examDateIso}) async {
    final cleanName = normalizeEduSubjectDisplayName(name);
    if (cleanName.isEmpty) {
      throw ArgumentError.value(name, 'name', 'Subject name must not be empty');
    }

    await ready;
    final normalizedExamDate = _normalizeOptionalString(examDateIso);
    final existing = state.bookByName(cleanName);
    if (existing != null) {
      if (normalizedExamDate != null && existing.examDateIso != normalizedExamDate) {
        final updated = existing.copyWith(
          examDateIso: normalizedExamDate,
          updatedAt: _nowIso(),
        );
        final next = _replaceBook(state, updated);
        await _commit(next);
        return updated;
      }
      return existing;
    }

    final now = ref.read(eduBookshelfClockProvider)().toUtc();
    final id = _nextSubjectId(now);
    final book = EduSubjectBook(
      id: id,
      name: cleanName,
      accentIndex: state.books.length % eduBookshelfAccentCount,
      examDateIso: normalizedExamDate,
      updatedAt: now.toIso8601String(),
    );
    final next = state.copyWith(
      books: [...state.books, book],
      activeSubjectId: state.activeSubjectId ?? book.id,
    );
    await _commit(next);
    return book;
  }

  /// Sets the active subject selection, or clears it when [subjectId] is `null`.
  Future<void> setActiveSubject(String? subjectId) async {
    await ready;
    if (!ref.mounted) return;
    if (subjectId == null) {
      if (state.activeSubjectId == null) return;
      await _commit(state.copyWith(clearActiveSubjectId: true));
      return;
    }
    if (state.bookById(subjectId) == null) return;
    if (state.activeSubjectId == subjectId) return;
    await _commit(state.copyWith(activeSubjectId: subjectId));
  }

  /// Sets or clears (`null`/blank) the exam countdown date for [subjectId].
  Future<void> setExamDate(String subjectId, String? examDateIso) async {
    await ready;
    if (!ref.mounted) return;
    final book = state.bookById(subjectId);
    if (book == null) return;
    final normalized = _normalizeOptionalString(examDateIso);
    if (book.examDateIso == normalized) return;
    final updated = book.copyWith(
      examDateIso: normalized,
      clearExamDate: normalized == null,
      updatedAt: _nowIso(),
    );
    await _commit(_replaceBook(state, updated));
  }

  /// Adds [material] to [subjectId], or replaces an existing material with the
  /// same [EduMaterialRecord.id].
  Future<void> addMaterial(String subjectId, EduMaterialRecord material) async {
    await ready;
    if (!ref.mounted) return;
    final book = state.bookById(subjectId);
    if (book == null) return;
    final idx = book.materials.indexWhere((m) => m.id == material.id);
    final updatedMaterials = [...book.materials];
    if (idx >= 0) {
      updatedMaterials[idx] = material;
    } else {
      updatedMaterials.add(material);
    }
    final updated = book.copyWith(
      materials: updatedMaterials,
      updatedAt: _nowIso(),
    );
    await _commit(_replaceBook(state, updated));
  }

  /// Removes the material matching [materialId] from [subjectId].
  Future<void> removeMaterial(String subjectId, String materialId) async {
    await ready;
    if (!ref.mounted) return;
    final book = state.bookById(subjectId);
    if (book == null) return;
    final remaining = [
      for (final material in book.materials)
        if (material.id != materialId) material,
    ];
    if (remaining.length == book.materials.length) return;
    final updated = book.copyWith(
      materials: remaining,
      updatedAt: _nowIso(),
    );
    await _commit(_replaceBook(state, updated));
  }

  /// Links a whiteboard snapshot [boardId] to [subjectId] (deduplicated).
  Future<void> linkBoard(String subjectId, String boardId) async {
    final trimmed = boardId.trim();
    if (trimmed.isEmpty) return;
    await ready;
    if (!ref.mounted) return;
    final book = state.bookById(subjectId);
    if (book == null) return;
    if (book.boardIds.contains(trimmed)) return;
    final updated = book.copyWith(
      boardIds: [...book.boardIds, trimmed],
      updatedAt: _nowIso(),
    );
    await _commit(_replaceBook(state, updated));
  }

  /// Unlinks a whiteboard snapshot [boardId] from [subjectId].
  Future<void> unlinkBoard(String subjectId, String boardId) async {
    final trimmed = boardId.trim();
    if (trimmed.isEmpty) return;
    await ready;
    if (!ref.mounted) return;
    final book = state.bookById(subjectId);
    if (book == null) return;
    final remaining = [
      for (final id in book.boardIds)
        if (id != trimmed) id,
    ];
    if (remaining.length == book.boardIds.length) return;
    final updated = book.copyWith(
      boardIds: remaining,
      updatedAt: _nowIso(),
    );
    await _commit(_replaceBook(state, updated));
  }

  /// Renames [subjectId] to [newName] (whitespace-normalized). Ignores blank
  /// names and collisions with a different subject book's normalized name.
  Future<void> renameSubject(String subjectId, String newName) async {
    final cleanName = normalizeEduSubjectDisplayName(newName);
    if (cleanName.isEmpty) return;
    await ready;
    if (!ref.mounted) return;
    final book = state.bookById(subjectId);
    if (book == null) return;
    if (book.name == cleanName) return;
    final normalizedNew = normalizeEduSubjectName(cleanName);
    final collision = state.books.any(
      (other) => other.id != subjectId && other.normalizedName == normalizedNew,
    );
    if (collision) return;
    final updated = book.copyWith(
      name: cleanName,
      updatedAt: _nowIso(),
    );
    await _commit(_replaceBook(state, updated));
  }

  /// Archives or unarchives [subjectId]. Archiving the currently active subject
  /// automatically shifts [EduBookshelfState.activeSubjectId] to the first
  /// remaining active book (or `null` if none remain).
  Future<void> archiveSubject(String subjectId, bool archived) async {
    await ready;
    if (!ref.mounted) return;
    final book = state.bookById(subjectId);
    if (book == null || book.archived == archived) return;
    final updated = book.copyWith(
      archived: archived,
      updatedAt: _nowIso(),
    );
    var next = _replaceBook(state, updated);
    if (archived && next.activeSubjectId == subjectId) {
      final fallback = next.activeBooks.firstOrNull?.id;
      next = fallback == null
          ? next.copyWith(clearActiveSubjectId: true)
          : next.copyWith(activeSubjectId: fallback);
    } else if (!archived && next.activeSubjectId == null) {
      next = next.copyWith(activeSubjectId: subjectId);
    }
    await _commit(next);
  }

  /// Locates the exact [EduSourcePageRecord] for instant provenance jumping
  /// (e.g. `[P.14 原页]`).
  EduSourcePageRecord? findSourcePage({
    String? subjectName,
    String? fileName,
    int? pageNumber,
  }) => state.findSourcePage(
    subjectName: subjectName,
    fileName: fileName,
    pageNumber: pageNumber,
  );

  /// Locates the full [EduSourcePageMatch] (book + material + page) for
  /// provenance jumping.
  EduSourcePageMatch? findSourcePageMatch({
    String? subjectName,
    String? fileName,
    int? pageNumber,
  }) => state.findSourcePageMatch(
    subjectName: subjectName,
    fileName: fileName,
    pageNumber: pageNumber,
  );

  Future<void> _commit(EduBookshelfState next) async {
    if (!ref.mounted) return;
    state = next;
    try {
      await _repo.save(next);
    } on Object {
      // Keep the updated state in memory for this session if storage is unavailable.
    }
  }

  EduBookshelfState _replaceBook(EduBookshelfState current, EduSubjectBook replacement) {
    final nextBooks = [
      for (final book in current.books)
        if (book.id == replacement.id) replacement else book,
    ];
    return current.copyWith(books: nextBooks);
  }

  String _nextSubjectId(DateTime nowUtc) {
    var candidate = 'subj_${nowUtc.microsecondsSinceEpoch.toRadixString(36)}_${++_idCounter}';
    while (state.bookById(candidate) != null) {
      candidate = 'subj_${nowUtc.microsecondsSinceEpoch.toRadixString(36)}_${++_idCounter}';
    }
    return candidate;
  }

  String? _normalizeOptionalString(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}

/// Primary Riverpod provider for the student's offline personal subject bookshelf.
final eduBookshelfProvider = NotifierProvider<EduBookshelfNotifier, EduBookshelfState>(
  EduBookshelfNotifier.new,
);
