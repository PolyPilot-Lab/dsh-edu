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

typedef EduBookshelfTransform = EduBookshelfState Function(EduBookshelfState current);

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
  final _pendingRollbacks = <({EduBookshelfTransform undo, bool clearIfEmpty})>[];

  bool get hasPendingRollback => _pendingRollbacks.isNotEmpty;

  /// Resolves the canonical bookshelf JSON file under [rootDir].
  Future<File> storageFile() async {
    final dir = await rootDir();
    return File('${dir.path}${Platform.pathSeparator}$fileName');
  }

  /// Missing and malformed files keep their existing empty-shelf behavior.
  /// Storage errors must reach callers before they can replace an unread shelf.
  Future<EduBookshelfState> load() => _enqueue(_readCurrent);

  /// Persists [state] atomically via sibling temp-file write + flush + rename.
  /// Concurrent calls are serialized to preserve write ordering.
  Future<void> save(EduBookshelfState state) => _enqueue(() => _writeToDisk(state));

  /// Atomically reads, transforms, and persists [EduBookshelfState] within a
  /// single serialized [_writeQueue] turn so no concurrent [save], [clear], or
  /// [update] can interleave between reading and writing.
  ///
  /// A failed ordinary update is never replayed on the next load.
  Future<EduBookshelfState> update(
    EduBookshelfTransform transform, {
    bool clearIfEmpty = false,
  }) => _enqueue(() async => _apply(await _readCurrent(), transform, clearIfEmpty));

  /// Retain the undo operation, never a replacement shelf. Even after the
  /// notifier is disposed, recovery must rebase it on the latest disk contents.
  Future<EduBookshelfState> rollback(
    EduBookshelfTransform undo, {
    bool clearIfEmpty = false,
  }) => _enqueue(() {
    _pendingRollbacks.add((undo: undo, clearIfEmpty: clearIfEmpty));
    return _readCurrent();
  });

  Future<EduBookshelfState> _readCurrent() async {
    var current = await _readFromDisk();
    while (_pendingRollbacks.isNotEmpty) {
      final pending = _pendingRollbacks.first;
      current = await _apply(current, pending.undo, pending.clearIfEmpty);
      _pendingRollbacks.removeAt(0);
    }
    return current;
  }

  Future<EduBookshelfState> _apply(
    EduBookshelfState current,
    EduBookshelfTransform transform,
    bool clearIfEmpty,
  ) async {
    final next = transform(current);
    if (clearIfEmpty && next.books.isEmpty && next.activeSubjectId == null) {
      await _deleteFromDisk();
    } else if (next != current) {
      await _writeToDisk(next);
    }
    return next;
  }

  /// Removes the persisted bookshelf file if present.
  Future<void> clear() => _enqueue(_deleteFromDisk);

  Future<EduBookshelfState> _readFromDisk() async {
    final file = await storageFile();
    try {
      return EduBookshelfState.parse(utf8.decode(await file.readAsBytes()));
    } on PathNotFoundException {
      return EduBookshelfState.empty;
    } on FormatException {
      return EduBookshelfState.empty;
    }
  }

  Future<void> _writeToDisk(EduBookshelfState state) async {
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
  }

  Future<void> _deleteFromDisk() async {
    final file = await storageFile();
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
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

/// Snapshots taken in the same queue turn as the subject lookup and write.
typedef EduSubjectChange = ({EduBookshelfState before, EduBookshelfState after, EduSubjectBook book});

/// Riverpod notifier managing offline personal subject books, imported
/// materials, whiteboard links, exam countdowns, and provenance lookup.
class EduBookshelfNotifier extends Notifier<EduBookshelfState> {
  Future<void> _operations = Future.value();
  bool _needsReload = false;
  int _idCounter = 0;

  EduBookshelfRepository get _repo => ref.read(eduBookshelfRepoProvider);

  String _nowIso() => ref.read(eduBookshelfClockProvider)().toUtc().toIso8601String();

  // Queue the state read as well as the save. A writer that merely awaits a
  // shared load can otherwise resume with a stale snapshot during rollback.
  Future<T> _enqueue<T>(Future<T> Function() action) {
    final run = _operations.then<T>((_) => action());
    _operations = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  Future<void> get ready => _enqueue(_ensureReady);

  Future<void> _ensureReady() async {
    if (!ref.mounted) throw StateError('EduBookshelfNotifier disposed');
    if (_needsReload || _repo.hasPendingRollback) await _read(_repo.load);
  }

  Future<T> _mutate<T>(Future<T> Function() action) => _enqueue(() async {
    await _ensureReady();
    if (!ref.mounted) throw StateError('EduBookshelfNotifier disposed');
    return action();
  });

  @override
  EduBookshelfState build() {
    final repo = ref.watch(eduBookshelfRepoProvider);
    _enqueue(() => _read(repo.load)).ignore();
    return EduBookshelfState.empty;
  }

  Future<EduBookshelfState> _read(Future<EduBookshelfState> Function() read) async {
    final EduBookshelfState loaded;
    try {
      loaded = await read();
    } on Object catch (error) {
      _needsReload = true;
      throw EduBookshelfReadException(error);
    }
    _needsReload = false;
    if (ref.mounted) state = loaded;
    return loaded;
  }

  /// Keep the last known state visible while a reload is in flight or fails.
  Future<EduBookshelfState> reload() {
    final repo = _repo;
    return _enqueue(() => _read(repo.load));
  }

  /// Capture the repository before enqueuing so disposal cannot cancel a
  /// rollback. Only compensating edits should be retained across I/O failures.
  Future<EduBookshelfState> updateAtomic(
    EduBookshelfTransform transform, {
    bool clearIfEmpty = false,
    bool rollback = false,
  }) {
    final repo = _repo;
    final update = rollback ? repo.rollback : repo.update;
    return _enqueue(() => _read(() => update(transform, clearIfEmpty: clearIfEmpty)));
  }

  /// Unlike normal edits, callers requiring durability must see save failures.
  Future<void> persistCurrent() => _mutate(() => _repo.save(state));

  /// Returns an existing subject book matching [name] (case- and whitespace-
  /// normalized), or creates and persists a new one.
  ///
  /// When [examDateIso] is provided for an existing book whose exam date differs,
  /// the exam date is updated atomically.
  Future<EduSubjectBook> ensureSubject(String name, {String? examDateIso}) async =>
      (await ensureSubjectWithSnapshot(name, examDateIso: examDateIso)).book;

  /// By default only a new book becomes active on an unselected shelf.
  /// Onboarding can request that behavior for the primary subject alone.
  Future<EduSubjectChange> ensureSubjectWithSnapshot(
    String name, {
    String? examDateIso,
    bool? activateIfNone,
  }) => _mutate(() async {
    final cleanName = normalizeEduSubjectDisplayName(name);
    if (cleanName.isEmpty) {
      throw ArgumentError.value(name, 'name', 'Subject name must not be empty');
    }

    final before = state;
    final normalizedExamDate = _normalizeOptionalString(examDateIso);
    final existing = before.bookByName(cleanName);
    var after = before;
    final EduSubjectBook book;
    if (existing == null) {
      final now = ref.read(eduBookshelfClockProvider)().toUtc();
      book = EduSubjectBook(
        id: _nextSubjectId(now),
        name: cleanName,
        accentIndex: before.books.length % eduBookshelfAccentCount,
        examDateIso: normalizedExamDate,
        updatedAt: now.toIso8601String(),
      );
      after = before.copyWith(books: [...before.books, book]);
    } else if (normalizedExamDate != null && existing.examDateIso != normalizedExamDate) {
      book = existing.copyWith(examDateIso: normalizedExamDate, updatedAt: _nowIso());
      after = _replaceBook(before, book);
    } else {
      book = existing;
    }
    if (before.activeSubjectId == null && (activateIfNone ?? (existing == null))) {
      after = after.copyWith(activeSubjectId: book.id);
    }
    if (!identical(before, after)) await _commit(after);
    return (before: before, after: after, book: book);
  });

  /// Sets the active subject selection, or clears it when [subjectId] is `null`.
  Future<void> setActiveSubject(String? subjectId) => _mutate(() async {
    if (subjectId == null) {
      if (state.activeSubjectId == null) return;
      await _commit(state.copyWith(clearActiveSubjectId: true));
      return;
    }
    if (state.bookById(subjectId) == null) return;
    if (state.activeSubjectId == subjectId) return;
    await _commit(state.copyWith(activeSubjectId: subjectId));
  });

  /// Sets or clears (`null`/blank) the exam countdown date for [subjectId].
  Future<void> setExamDate(String subjectId, String? examDateIso) => _mutate(() async {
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
  });

  /// Adds [material] to [subjectId], or replaces an existing material with the
  /// same [EduMaterialRecord.id].
  ///
  /// Throws [StateError] if [subjectId] does not exist (for example if a
  /// concurrent rollback removed an empty temporary subject) so callers never
  /// silently drop an imported material and report false success.
  Future<void> addMaterial(String subjectId, EduMaterialRecord material) => _mutate(() async {
    final book = state.bookById(subjectId);
    if (book == null) {
      throw StateError('Bookshelf subject "$subjectId" not found');
    }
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
  });

  /// Atomically ensures a subject named [subjectName] exists and attaches the
  /// material built by [buildMaterial] after a single [ready] barrier, leaving
  /// no suspension gap where a concurrent rollback can delete an empty subject
  /// between subject lookup/creation and material insertion.
  Future<({EduSubjectBook book, EduMaterialRecord material})> ensureSubjectAndAddMaterial(
    String subjectName,
    EduMaterialRecord Function(EduSubjectBook? existingBook) buildMaterial, {
    String? examDateIso,
  }) => _mutate(() async {
    final cleanName = normalizeEduSubjectDisplayName(subjectName);
    if (cleanName.isEmpty) {
      throw ArgumentError.value(subjectName, 'subjectName', 'Subject name must not be empty');
    }
    final normalizedExamDate = _normalizeOptionalString(examDateIso);
    final existing = state.bookByName(cleanName);
    final material = buildMaterial(existing);
    final now = ref.read(eduBookshelfClockProvider)().toUtc();
    final nowIso = now.toIso8601String();
    final EduSubjectBook target;
    final EduBookshelfState next;
    if (existing != null) {
      final idx = existing.materials.indexWhere((m) => m.id == material.id);
      final updatedMaterials = [...existing.materials];
      if (idx >= 0) {
        updatedMaterials[idx] = material;
      } else {
        updatedMaterials.add(material);
      }
      target = existing.copyWith(
        examDateIso: normalizedExamDate ?? existing.examDateIso,
        materials: updatedMaterials,
        updatedAt: nowIso,
      );
      next = _replaceBook(state, target);
    } else {
      target = EduSubjectBook(
        id: _nextSubjectId(now),
        name: cleanName,
        accentIndex: state.books.length % eduBookshelfAccentCount,
        examDateIso: normalizedExamDate,
        materials: [material],
        updatedAt: nowIso,
      );
      next = state.copyWith(
        books: [...state.books, target],
        activeSubjectId: state.activeSubjectId ?? target.id,
      );
    }
    await _commit(next);
    return (book: target, material: material);
  });

  /// Removes the material matching [materialId] from [subjectId].
  Future<void> removeMaterial(String subjectId, String materialId) => _mutate(() async {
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
  });

  /// Links a whiteboard snapshot [boardId] to [subjectId] (deduplicated).
  Future<void> linkBoard(String subjectId, String boardId) => _mutate(() async {
    final trimmed = boardId.trim();
    if (trimmed.isEmpty) return;
    final book = state.bookById(subjectId);
    if (book == null) return;
    if (book.boardIds.contains(trimmed)) return;
    final updated = book.copyWith(
      boardIds: [...book.boardIds, trimmed],
      updatedAt: _nowIso(),
    );
    await _commit(_replaceBook(state, updated));
  });

  /// Unlinks a whiteboard snapshot [boardId] from [subjectId].
  Future<void> unlinkBoard(String subjectId, String boardId) => _mutate(() async {
    final trimmed = boardId.trim();
    if (trimmed.isEmpty) return;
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
  });

  /// Renames [subjectId] to [newName] (whitespace-normalized). Ignores blank
  /// names and collisions with a different subject book's normalized name.
  Future<void> renameSubject(String subjectId, String newName) => _mutate(() async {
    final cleanName = normalizeEduSubjectDisplayName(newName);
    if (cleanName.isEmpty) return;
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
  });

  /// Archives or unarchives [subjectId]. Archiving the currently active subject
  /// automatically shifts [EduBookshelfState.activeSubjectId] to the first
  /// remaining active book (or `null` if none remain).
  Future<void> archiveSubject(String subjectId, bool archived) => _mutate(() async {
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
  });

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
