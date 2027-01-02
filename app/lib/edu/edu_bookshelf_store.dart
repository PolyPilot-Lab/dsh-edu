// Offline atomic repository & Riverpod store for the DSH-EDU Personal Subject
// Bookshelf & Study Resource Repository.
// Kept outside lib/ui/ to obey test/arch/import_direction_test.dart.

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../state/edu_host_scope.dart';
import 'edu_bookshelf_model.dart';

/// Factory returning the root directory where bookshelf persistence files live.
typedef EduBookshelfRootDirProvider = Future<Directory> Function();

/// Default on-device storage root: `<ApplicationSupportDirectory>/edu_bookshelf/`.
Future<Directory> defaultEduBookshelfRootDir() async {
  final support = await getApplicationSupportDirectory();
  return Directory('${support.path}${Platform.pathSeparator}edu_bookshelf');
}

typedef EduBookshelfTransform = EduBookshelfState Function(EduBookshelfState current);

/// FIFO for a shared persistence target. Retain only pending work: a completed
/// future would schedule the next idle operation in a previous caller's zone.
final class EduPersistenceQueue {
  Future<void>? _tail;

  Future<T> run<T>(Future<T> Function() action) {
    final previous = _tail ?? Future<void>.value();
    final turn = Completer<void>();
    _tail = turn.future;
    return previous.then((_) async {
      try {
        return await action();
      } finally {
        if (identical(_tail, turn.future)) _tail = null;
        turn.complete();
      }
    });
  }
}

/// Provider containers can overlap while an earlier onboarding write unwinds.
/// Serialize disk transactions per file and notifier edits from lookup to save.
final class _ShelfFile {
  final io = EduPersistenceQueue();
  final edits = EduPersistenceQueue();
  final pending = <({EduBookshelfTransform undo, bool clearIfEmpty})>[];
  int revision = 0;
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

  static final _files = <String, _ShelfFile>{};
  final _requests = EduPersistenceQueue();
  _ShelfFile _file = _ShelfFile();
  bool _bound = false;
  int? _revision;
  int _writeSequence = 0;
  ({EduBookshelfState state, int? revision})? _edit;

  bool get hasPendingRollback => _file.pending.isNotEmpty;

  /// Skip can precede the first shelf read in a rebuilt container.
  bool get mayNeedRollback => _bound ? hasPendingRollback : _files.values.any((file) => file.pending.isNotEmpty);

  /// Resolves the canonical bookshelf JSON file under [rootDir].
  Future<File> storageFile() async {
    final dir = await rootDir();
    return File('${dir.path}${Platform.pathSeparator}$fileName');
  }

  /// Missing and malformed files keep their existing empty-shelf behavior.
  /// Storage errors must reach callers before they can replace an unread shelf.
  Future<EduBookshelfState> load() => _enqueue(_readFromDisk);

  /// A plain disk inspection does not consume another controller's journal.
  Future<EduBookshelfState> _loadForEdit() async {
    final loaded = await load();
    return hasPendingRollback ? retryRollback() : loaded;
  }

  Future<EduBookshelfState> retryRollback() => _enqueue(_readCurrent);

  /// Persists [state] atomically via sibling temp-file write + flush + rename.
  /// Concurrent calls are serialized to preserve write ordering.
  Future<void> save(EduBookshelfState state) {
    final edit = _edit;
    return _enqueue(() async {
      if (edit != null && identical(edit.state, state) && edit.revision != _file.revision) {
        throw StateError('The bookshelf changed since it was read');
      }
      await _writeToDisk(state);
    });
  }

  // Only notifier-derived edits have an expected base revision. Direct saves
  // can provide a newer snapshot loaded through a different repository.
  Future<void> _saveEdit(EduBookshelfState next, int? revision) async {
    _edit = (state: next, revision: revision);
    try {
      await save(next);
    } finally {
      _edit = null;
    }
  }

  /// Atomically reads, transforms, and persists [EduBookshelfState] within a
  /// single per-file queue turn so no concurrent [save], [clear], or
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
    _file.pending.add((undo: undo, clearIfEmpty: clearIfEmpty));
    return _readCurrent();
  });

  Future<EduBookshelfState> _readCurrent() async {
    var current = await _readFromDisk();
    while (_file.pending.isNotEmpty) {
      final pending = _file.pending.first;
      current = await _apply(current, pending.undo, pending.clearIfEmpty);
      _file.pending.removeAt(0);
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
      _file.revision++;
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
    try {
      await file.delete();
      _file.revision++;
    } on PathNotFoundException {
      // An absent shelf is already clear.
    }
  }

  Future<T> _enqueue<T>(Future<T> Function() action) => _requests.run(() async {
    if (!_bound) {
      final path = (await storageFile()).absolute.uri.normalizePath().toFilePath();
      _file = _files.putIfAbsent(path, _ShelfFile.new);
      _bound = true;
    }
    return _file.io.run(() async {
      final result = await action();
      _revision = _file.revision;
      return result;
    });
  });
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

/// The undo action keeps this list alive. Only IDs are needed for the original
/// order, so it doesn't hold on to any other materials or persist a snapshot.
final class _RemovedMaterials extends UnmodifiableListView<EduMaterialRecord> {
  _RemovedMaterials(super.removed, this.originalIds);

  final List<String> originalIds;
}

/// Riverpod notifier managing offline personal subject books, imported
/// materials, whiteboard links, exam countdowns, and provenance lookup.
class EduBookshelfNotifier extends Notifier<EduBookshelfState> {
  final _operations = EduPersistenceQueue();
  int? _revision;
  bool _needsReload = false;
  bool _hydratedInBuild = false;
  int _idCounter = 0;

  EduBookshelfRepository get _repo => ref.read(eduBookshelfRepoProvider);

  String _nowIso() => ref.read(eduBookshelfClockProvider)().toUtc().toIso8601String();

  Future<void> get ready => _hydratedInBuild ? _mutate(() async {}) : Future<void>.value();

  Future<T> _mutate<T>(Future<T> Function() action) => _operations.run(() async {
    if (!ref.mounted) throw StateError('EduBookshelfNotifier disposed');
    final repo = _repo;
    // A failed path lookup has not yet associated this instance with a file.
    if (_needsReload && !repo._bound) await _read(repo, repo._loadForEdit);
    return repo._file.edits.run(() async {
      if (_needsReload || repo.hasPendingRollback || _revision != repo._file.revision) {
        await _read(repo, repo._loadForEdit);
      }
      if (!ref.mounted) throw StateError('EduBookshelfNotifier disposed');
      return action();
    });
  });

  @override
  EduBookshelfState build() {
    _hydratedInBuild = true;
    final repo = ref.watch(eduBookshelfRepoProvider);
    _operations.run(() => _read(repo, repo._loadForEdit)).ignore();
    return EduBookshelfState.empty;
  }

  Future<EduBookshelfState> _read(EduBookshelfRepository repo, Future<EduBookshelfState> Function() read) async {
    final EduBookshelfState loaded;
    try {
      loaded = await read();
    } on Object catch (error) {
      _needsReload = true;
      throw EduBookshelfReadException(error);
    }
    _needsReload = false;
    _revision = repo._revision ?? repo._file.revision;
    if (ref.mounted) state = loaded;
    return loaded;
  }

  /// Keep the last known state visible while a reload is in flight or fails.
  Future<EduBookshelfState> reload() {
    final repo = _repo;
    return _operations.run(() => _read(repo, repo._loadForEdit));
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
    return _operations.run(() => repo._file.edits.run(
      () => _read(repo, () => update(transform, clearIfEmpty: clearIfEmpty)),
    ));
  }

  /// Take the durable snapshot inside the same queue turn as its save.
  Future<void> persistCurrent() => _mutate(() async {
    await _commitPersisted(state);
  });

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
    final existing = before.bookByNameOrLedgerSubject(cleanName);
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
    if (!identical(before, after)) await _commitPersisted(after);
    return (before: before, after: after, book: book);
  });

  /// Sets the active subject selection, or clears it when [subjectId] is `null`.
  Future<void> setActiveSubject(String? subjectId) => _mutate(() async {
    if (subjectId == null) {
      if (state.activeSubjectId == null) return;
      await _commitPersisted(state.copyWith(clearActiveSubjectId: true));
      return;
    }
    if (state.bookById(subjectId) == null) return;
    if (state.activeSubjectId == subjectId) return;
    await _commitPersisted(state.copyWith(activeSubjectId: subjectId));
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
    await _commitPersisted(_replaceBook(state, updated));
  });

  /// Adds [material] to [subjectId], or replaces an existing material with the
  /// same [EduMaterialRecord.id].
  ///
  /// Throws [StateError] if [subjectId] does not exist (for example if a
  /// concurrent rollback removed an empty temporary subject) so callers never
  /// silently drop an imported material and report false success.
  Future<void> addMaterial(String subjectId, EduMaterialRecord material) => _mutate(() async {
    if (!ref.mounted) return;
    final book = state.bookById(subjectId);
    if (book == null) {
      throw StateError('Bookshelf subject "$subjectId" not found');
    }
    await _commitPersisted(_replaceBook(state, _upsertMaterial(book, material, _nowIso())));
  });

  EduSubjectBook _upsertMaterial(EduSubjectBook book, EduMaterialRecord material, String nowIso) {
    final idx = book.materials.indexWhere((m) => m.id == material.id);
    final updated = [...book.materials];
    if (idx >= 0) {
      updated[idx] = material;
    } else {
      updated.add(material);
    }
    return _withMaterials(book, updated, nowIso, added: [material]);
  }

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
    if (!ref.mounted) {
      throw StateError('EduBookshelfNotifier disposed');
    }
    final normalizedExamDate = _normalizeOptionalString(examDateIso);
    final existing = state.bookByNameOrLedgerSubject(cleanName);
    final material = buildMaterial(existing);
    final now = ref.read(eduBookshelfClockProvider)().toUtc();
    final nowIso = now.toIso8601String();
    final EduSubjectBook target;
    final EduBookshelfState next;
    if (existing != null) {
      target = _upsertMaterial(existing, material, nowIso).copyWith(examDateIso: normalizedExamDate);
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
    await _commitPersisted(next);
    return (book: target, material: material);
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
  ) => _mutate(() async {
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
      removedBySubject[book.id] = _RemovedMaterials(removed, [for (final m in book.materials) m.id]);
      nextBooks.add(_withMaterials(book, remaining, nowIso, removed: removed));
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
  ) => _mutate(() async {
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
      final current = {for (final m in book.materials) m.id: m};
      final toInsert = <String, EduMaterialRecord>{};
      for (final material in incoming) {
        if (!current.containsKey(material.id)) {
          toInsert.putIfAbsent(material.id, () => material);
        }
      }
      if (toInsert.isEmpty) {
        nextBooks.add(book);
        continue;
      }
      changed = true;
      nowIso ??= _nowIso();
      final restored = <EduMaterialRecord>[];
      if (incoming is _RemovedMaterials) {
        // Same-ID replacements belong with the new imports, in their current order.
        final removedIds = {for (final m in incoming) m.id};
        for (final id in incoming.originalIds) {
          final material = removedIds.contains(id) ? toInsert[id] : current.remove(id);
          if (material != null) restored.add(material);
        }
        restored.addAll(current.values);
      } else {
        restored.addAll(book.materials);
        restored.addAll(toInsert.values);
      }
      nextBooks.add(_withMaterials(book, restored, nowIso, added: toInsert.values));
    }

    if (!changed) return false;
    return _commitPersisted(state.copyWith(books: nextBooks));
  });

  EduSubjectBook _withMaterials(
    EduSubjectBook book,
    List<EduMaterialRecord> materials,
    String updatedAt, {
    Iterable<EduMaterialRecord> added = const [],
    Iterable<EduMaterialRecord> removed = const [],
  }) {
    final legacy = {...book.removedLegacyNumbers};
    for (final material in removed) {
      if (!material.hasLegacyKeys) continue;
      final tag = material.paperTag;
      if (legacy.containsKey(tag)) continue;
      final numbers = material.untaggedNumbers;
      if (numbers != null) legacy[tag] = numbers;
    }
    // A surviving copy, reimport or undo already carries the legacy keys.
    final candidates = removed.isEmpty ? added : materials;
    for (final material in candidates) {
      if (legacy.isEmpty) break;
      if (material.hasLegacyKeys) legacy.remove(material.paperTag);
    }
    return book.copyWith(materials: materials, removedLegacyNumbers: legacy, updatedAt: updatedAt);
  }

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
    await _commitPersisted(_replaceBook(state, updated));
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
    await _commitPersisted(_replaceBook(state, updated));
  });

  /// Renames [subjectId] to [newName] (whitespace-normalized). Ignores blank
  /// names and collisions with a different subject book's normalized name or
  /// pre-rename ledger alias.
  ///
  /// Only updates the bookshelf display name; material IDs, filenames, cached
  /// pages, and paper identities stay untouched. Persists to disk before
  /// updating in-memory [state]; throws on persistence failure.
  Future<bool> renameSubject(String subjectId, String newName) => _mutate(() async {
    final cleanName = normalizeEduSubjectDisplayName(newName);
    if (cleanName.isEmpty || !ref.mounted) return false;
    final book = state.bookById(subjectId);
    if (book == null) return false;
    if (book.name == cleanName) return false;
    final normalizedNew = normalizeEduSubjectName(cleanName);
    final collision = state.books.any(
      (other) =>
          other.id != subjectId &&
          (other.normalizedName == normalizedNew ||
              (other.ledgerSubject != null && normalizeEduSubjectName(other.effectiveLedgerSubject) == normalizedNew)),
    );
    if (collision) return false;
    final updated = book.copyWith(
      name: cleanName,
      ledgerSubject: book.effectiveLedgerSubject,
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
  Future<bool> archiveSubject(String subjectId, bool archived) => _mutate(() async {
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

  /// Archives or unarchives a subject matched by display [name] or pre-rename
  /// ledger alias. When archiving a subject that currently exists only in the
  /// study ledger or board archive (not yet in [EduBookshelfState]), atomically
  /// creates an archived book marker so it cannot be resurrected by historical
  /// ledger records.
  ///
  /// Persists to disk before updating in-memory [state]; throws on persistence
  /// failure.
  Future<bool> archiveSubjectByName(String name, bool archived) => _mutate(() async {
    final cleanName = normalizeEduSubjectDisplayName(name);
    if (cleanName.isEmpty || !ref.mounted) return false;
    final existing = state.bookByNameOrLedgerSubject(cleanName);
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

  /// Only publish durable changes. Rollback reads storage and would otherwise
  /// discard an import that had just reported success from memory alone.
  Future<bool> _commitPersisted(EduBookshelfState next) async {
    if (!ref.mounted) throw StateError('EduBookshelfNotifier disposed');
    final repo = _repo;
    await repo._saveEdit(next, _revision);
    _revision = repo._revision ?? repo._file.revision;
    if (!ref.mounted) return false;
    state = next;
    return true;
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

/// Request sent by the Home Desk to focus and expand a specific subject inside
/// the Bookshelf drawer without injecting any chat prompt text.
final class EduBookshelfSubjectFocus {
  const EduBookshelfSubjectFocus({
    required this.subjectId,
    required this.seq,
    this.consumed = false,
  });

  final String subjectId;
  final int seq;
  final bool consumed;
}

class EduBookshelfFocusSubjectNotifier extends Notifier<EduBookshelfSubjectFocus?> {
  int _seq = 0;

  @override
  EduBookshelfSubjectFocus? build() {
    // Ledger-only subject IDs belong to the active host; switching hosts
    // must clear any pending focus request.
    ref.watch(eduHostScopeProvider);
    return null;
  }

  void focus(String subjectId) {
    final trimmed = subjectId.trim();
    if (trimmed.isEmpty) return;
    state = EduBookshelfSubjectFocus(subjectId: trimmed, seq: ++_seq);
  }

  void markConsumed(int seq) {
    final current = state;
    if (current == null || current.seq != seq || current.consumed) return;
    state = EduBookshelfSubjectFocus(subjectId: current.subjectId, seq: current.seq, consumed: true);
  }

  void clear() => state = null;
}

/// Ephemeral navigation signal for focusing a subject card in the Bookshelf drawer.
final eduBookshelfFocusSubjectProvider =
    NotifierProvider<EduBookshelfFocusSubjectNotifier, EduBookshelfSubjectFocus?>(
      EduBookshelfFocusSubjectNotifier.new,
    );
