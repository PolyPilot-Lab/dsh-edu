// Offline atomic repository & Riverpod store for the DSH-EDU Personal Subject
// Bookshelf & Study Resource Repository.
// Kept outside lib/ui/ to obey test/arch/import_direction_test.dart.

import 'dart:async';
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

  /// Loads and parses [EduBookshelfState] from disk. Missing, unreadable, or
  /// corrupt files degrade cleanly to [EduBookshelfState.empty].
  Future<EduBookshelfState> load() async {
    // Drain any in-flight save from this repository instance before reading.
    try {
      await _writeQueue;
    } on Object {
      // Previous write error should not prevent attempting a read.
    }
    try {
      final file = await storageFile();
      if (!await file.exists()) return EduBookshelfState.empty;
      final raw = await file.readAsString();
      return EduBookshelfState.parse(raw);
    } on FileSystemException {
      return EduBookshelfState.empty;
    } on Object {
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

/// Riverpod notifier managing offline personal subject books, imported
/// materials, whiteboard links, exam countdowns, and provenance lookup.
class EduBookshelfNotifier extends Notifier<EduBookshelfState> {
  Future<void> _loading = Future.value();
  Future<void> _mutationQueue = Future.value();
  int _idCounter = 0;

  EduBookshelfRepository get _repo => ref.read(eduBookshelfRepoProvider);

  String _nowIso() => ref.read(eduBookshelfClockProvider)().toUtc().toIso8601String();

  /// Completes once the initial disk hydration started in [build] has finished.
  Future<void> get ready => _loading;

  @override
  EduBookshelfState build() {
    final repo = ref.watch(eduBookshelfRepoProvider);
    _mutationQueue = Future.value();
    _loading = _hydrate(repo);
    return EduBookshelfState.empty;
  }

  Future<void> _hydrate(EduBookshelfRepository repo) async {
    final loaded = await repo.load();
    if (!ref.mounted) return;
    state = loaded;
  }

  /// Explicitly reloads the bookshelf state from disk.
  Future<EduBookshelfState> reload() => _enqueueMutation(() async {
    if (!ref.mounted) return EduBookshelfState.empty;
    final loaded = await _repo.load();
    if (!ref.mounted) return loaded;
    state = loaded;
    return loaded;
  });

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

    return _enqueueMutation(() async {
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
    });
  }

  /// Sets the active subject selection, or clears it when [subjectId] is `null`.
  Future<void> setActiveSubject(String? subjectId) => _enqueueMutation(() async {
    if (!ref.mounted) return;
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
  Future<void> setExamDate(String subjectId, String? examDateIso) => _enqueueMutation(() async {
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
  });

  /// Adds [material] to [subjectId], or replaces an existing material with the
  /// same [EduMaterialRecord.id].
  Future<void> addMaterial(String subjectId, EduMaterialRecord material) => _enqueueMutation(() async {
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
  });

  /// Removes only the bookshelf record matching [materialId] from [subjectId].
  /// Never touches user files, chat attachments, or the study ledger.
  ///
  /// Persists to disk before updating in-memory [state]; throws on persistence
  /// failure while keeping [state] untouched so deleted items never resurrect.
  Future<bool> removeMaterial(String subjectId, String materialId) async {
    final removed = await removeMaterials(subjectId, {materialId});
    return removed.isNotEmpty;
  }

  /// Atomically removes all bookshelf records in [subjectId] whose ID is in
  /// [materialIds] in a single calculation and single repository write.
  /// Returns the removed records (in original order) for surgical undo.
  ///
  /// Never touches user files, chat attachments, or the study ledger.
  /// Persists to disk before updating in-memory [state]; throws on persistence
  /// failure while keeping [state] untouched.
  Future<List<EduMaterialRecord>> removeMaterials(
    String subjectId,
    Set<String> materialIds,
  ) async {
    if (materialIds.isEmpty) return const [];
    final removedBySubject = await removeMaterialsBySubject({subjectId: materialIds});
    return removedBySubject[subjectId] ?? const [];
  }

  /// Atomically removes bookshelf material records across one or more subjects
  /// in a single calculation and single repository write.
  ///
  /// Persists to disk before updating in-memory [state]; throws on persistence
  /// failure while keeping [state] untouched.
  Future<Map<String, List<EduMaterialRecord>>> removeMaterialsBySubject(
    Map<String, Set<String>> materialIdsBySubject,
  ) => _enqueueMutation(() async {
    if (!ref.mounted || materialIdsBySubject.isEmpty) return const {};

    final removedBySubject = <String, List<EduMaterialRecord>>{};
    final nextBooks = <EduSubjectBook>[];
    String? nowIso;
    var changed = false;

    for (final book in state.books) {
      final targetIds = materialIdsBySubject[book.id];
      if (targetIds == null || targetIds.isEmpty) {
        nextBooks.add(book);
        continue;
      }
      final removed = <EduMaterialRecord>[];
      final remaining = <EduMaterialRecord>[];
      for (final material in book.materials) {
        if (targetIds.contains(material.id)) {
          removed.add(material);
        } else {
          remaining.add(material);
        }
      }
      if (removed.isEmpty) {
        nextBooks.add(book);
        continue;
      }
      changed = true;
      nowIso ??= _nowIso();
      removedBySubject[book.id] = List.unmodifiable(removed);
      nextBooks.add(book.copyWith(materials: remaining, updatedAt: nowIso));
    }

    if (!changed) return const {};
    final committed = await _commitPersisted(state.copyWith(books: nextBooks));
    if (!committed) return const {};
    return Map.unmodifiable(removedBySubject);
  });

  /// Surgically re-inserts [materials] into [subjectId] for undo: only records
  /// whose [EduMaterialRecord.id] is not already present are added, preserving
  /// any other materials imported during the undo window.
  ///
  /// Persists to disk before updating in-memory [state]; throws on persistence
  /// failure while keeping [state] untouched.
  Future<bool> restoreMaterials(
    String subjectId,
    List<EduMaterialRecord> materials,
  ) {
    if (materials.isEmpty) return Future.value(false);
    return restoreMaterialsBySubject({subjectId: materials});
  }

  /// Surgically re-inserts removed material records across one or more subjects
  /// in a single repository write without overwriting materials added since.
  ///
  /// Persists to disk before updating in-memory [state]; throws on persistence
  /// failure while keeping [state] untouched.
  Future<bool> restoreMaterialsBySubject(
    Map<String, List<EduMaterialRecord>> materialsBySubject,
  ) => _enqueueMutation(() async {
    if (!ref.mounted || materialsBySubject.isEmpty) return false;

    final nextBooks = <EduSubjectBook>[];
    String? nowIso;
    var changed = false;

    for (final book in state.books) {
      final incoming = materialsBySubject[book.id];
      if (incoming == null || incoming.isEmpty) {
        nextBooks.add(book);
        continue;
      }
      final seenIds = {for (final m in book.materials) m.id};
      final toInsert = <EduMaterialRecord>[];
      for (final material in incoming) {
        if (seenIds.add(material.id)) {
          toInsert.add(material);
        }
      }
      if (toInsert.isEmpty) {
        nextBooks.add(book);
        continue;
      }
      changed = true;
      nowIso ??= _nowIso();
      nextBooks.add(
        book.copyWith(
          materials: [...book.materials, ...toInsert],
          updatedAt: nowIso,
        ),
      );
    }

    if (!changed) return false;
    return _commitPersisted(state.copyWith(books: nextBooks));
  });

  /// Links a whiteboard snapshot [boardId] to [subjectId] (deduplicated).
  Future<void> linkBoard(String subjectId, String boardId) => _enqueueMutation(() async {
    final trimmed = boardId.trim();
    if (trimmed.isEmpty || !ref.mounted) return;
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
  Future<void> unlinkBoard(String subjectId, String boardId) => _enqueueMutation(() async {
    final trimmed = boardId.trim();
    if (trimmed.isEmpty || !ref.mounted) return;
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
  ///
  /// Only updates the bookshelf display name; material IDs, filenames, cached
  /// pages, and paper identities stay untouched. Persists to disk before
  /// updating in-memory [state]; throws on persistence failure.
  Future<bool> renameSubject(String subjectId, String newName) => _enqueueMutation(() async {
    final cleanName = normalizeEduSubjectDisplayName(newName);
    if (cleanName.isEmpty || !ref.mounted) return false;
    final book = state.bookById(subjectId);
    if (book == null) return false;
    if (book.name == cleanName) return false;
    final normalizedNew = normalizeEduSubjectName(cleanName);
    final collision = state.books.any(
      (other) => other.id != subjectId && other.normalizedName == normalizedNew,
    );
    if (collision) return false;
    final updated = book.copyWith(
      name: cleanName,
      updatedAt: _nowIso(),
    );
    return _commitPersisted(_replaceBook(state, updated));
  });

  /// Archives or unarchives [subjectId]. Archiving the currently active subject
  /// automatically shifts [EduBookshelfState.activeSubjectId] to the first
  /// remaining active book (or `null` if none remain).
  ///
  /// Persists to disk before updating in-memory [state]; throws on persistence
  /// failure so archived subjects never resurrect or lose state silently.
  Future<bool> archiveSubject(String subjectId, bool archived) => _enqueueMutation(() async {
    if (!ref.mounted) return false;
    final book = state.bookById(subjectId);
    if (book == null || book.archived == archived) return false;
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
    return _commitPersisted(next);
  });

  /// Archives or unarchives a subject matched by display [name]. When archiving
  /// a subject that currently exists only in the study ledger or board archive
  /// (not yet in [EduBookshelfState]), atomically creates an archived book
  /// marker so it cannot be resurrected by historical ledger records.
  ///
  /// Persists to disk before updating in-memory [state]; throws on persistence
  /// failure.
  Future<bool> archiveSubjectByName(String name, bool archived) => _enqueueMutation(() async {
    final cleanName = normalizeEduSubjectDisplayName(name);
    if (cleanName.isEmpty || !ref.mounted) return false;
    final existing = state.bookByName(cleanName);
    if (existing != null) {
      if (existing.archived == archived) return false;
      final updated = existing.copyWith(
        archived: archived,
        updatedAt: _nowIso(),
      );
      var next = _replaceBook(state, updated);
      if (archived && next.activeSubjectId == existing.id) {
        final fallback = next.activeBooks.firstOrNull?.id;
        next = fallback == null
            ? next.copyWith(clearActiveSubjectId: true)
            : next.copyWith(activeSubjectId: fallback);
      } else if (!archived && next.activeSubjectId == null) {
        next = next.copyWith(activeSubjectId: existing.id);
      }
      return _commitPersisted(next);
    }
    if (!archived) return false;
    final now = ref.read(eduBookshelfClockProvider)().toUtc();
    final book = EduSubjectBook(
      id: _nextSubjectId(now),
      name: cleanName,
      accentIndex: state.books.length % eduBookshelfAccentCount,
      updatedAt: now.toIso8601String(),
      archived: true,
    );
    return _commitPersisted(state.copyWith(books: [...state.books, book]));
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

  /// Serializes state mutations after initial disk hydration so concurrent
  /// operations never read stale state or clobber each other's writes.
  Future<T> _enqueueMutation<T>(Future<T> Function() action) {
    final run = _mutationQueue.then((_) async {
      await _loading;
      return action();
    });
    _mutationQueue = run.then((_) {}, onError: (_) {});
    return run;
  }

  /// Persists [next] to disk before mutating in-memory [state]. Never swallows
  /// storage failures so memory and disk cannot diverge across restarts.
  Future<bool> _commitPersisted(EduBookshelfState next) async {
    if (!ref.mounted) return false;
    await _repo.save(next);
    if (!ref.mounted) return false;
    state = next;
    return true;
  }

  Future<void> _commit(EduBookshelfState next) async {
    if (!ref.mounted) return;
    try {
      await _repo.save(next);
    } on Object {
      // Keep non-delete session mutations available in memory if local storage
      // is unavailable in constrained environments.
    }
    if (!ref.mounted) return;
    state = next;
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
