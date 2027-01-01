// Pure Dart data models for the DSH-EDU Personal Subject Bookshelf & Study
// Resource Repository.
// Kept outside lib/ui/ to obey test/arch/import_direction_test.dart.

import 'dart:convert';

import 'edu_exam_splitter.dart';
import 'edu_material_parser.dart';
import 'edu_paper_identity.dart';

/// Current persisted schema version for [EduBookshelfState].
const int eduBookshelfSchemaVersion = 1;

/// Number of accent color slots cycled when creating new subject books.
const int eduBookshelfAccentCount = 8;

final _whitespaceRunRe = RegExp(r'[\s\u3000]+');
final _isoDatePrefixRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})(?:$|[T ])');

/// Trims and collapses internal whitespace (including full-width CJK spaces)
/// for display subject names.
String normalizeEduSubjectDisplayName(String raw) => raw.trim().replaceAll(_whitespaceRunRe, ' ');

/// Normalizes a subject name for case- and whitespace-insensitive matching.
String normalizeEduSubjectName(String raw) => normalizeEduSubjectDisplayName(raw).toLowerCase();

/// Lightweight JSON-serializable source page cached for instant provenance
/// jumps such as `[P.14 原页]`.
final class EduSourcePageRecord {
  const EduSourcePageRecord({
    required this.pageNumber,
    this.label = '',
    required this.text,
  });

  final int pageNumber;
  final String label;
  final String text;

  /// Human-readable page label, falling back to `P.<pageNumber>`.
  String get displayLabel {
    final trimmed = label.trim();
    return trimmed.isNotEmpty ? trimmed : 'P.$pageNumber';
  }

  /// Standard DSH-EDU provenance tag for this page.
  String get provenanceTag => '[P.$pageNumber 原页]';

  EduSourcePageRecord copyWith({
    int? pageNumber,
    String? label,
    String? text,
  }) => EduSourcePageRecord(
    pageNumber: pageNumber ?? this.pageNumber,
    label: label ?? this.label,
    text: text ?? this.text,
  );

  Map<String, Object?> toJson() => {
    'pageNumber': pageNumber,
    'label': label,
    'text': text,
  };

  /// Parses [raw] into an [EduSourcePageRecord], or returns `null` if malformed.
  static EduSourcePageRecord? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final pageNumber = _parsePositiveInt(raw['pageNumber']);
    if (pageNumber == null) return null;
    final rawLabel = raw['label'];
    final label = rawLabel is String ? rawLabel : 'P.$pageNumber';
    final rawText = raw['text'];
    final text = rawText is String ? rawText : '';
    return EduSourcePageRecord(
      pageNumber: pageNumber,
      label: label,
      text: text,
    );
  }

  factory EduSourcePageRecord.fromJson(Map<String, Object?> json) {
    final parsed = tryFromJson(json);
    if (parsed == null) {
      throw const FormatException('Invalid EduSourcePageRecord JSON');
    }
    return parsed;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduSourcePageRecord &&
          pageNumber == other.pageNumber &&
          label == other.label &&
          text == other.text;

  @override
  int get hashCode => Object.hash(pageNumber, label, text);

  @override
  String toString() => 'EduSourcePageRecord(pageNumber: $pageNumber, label: $label, textLength: ${text.length})';
}

/// An imported study material (PDF, slides, exam paper, notes) attached to a
/// subject book, carrying its cached source pages and extracted question count.
final class EduMaterialRecord {
  const EduMaterialRecord({
    required this.id,
    required this.fileName,
    required this.format,
    required this.importedAt,
    this.pages = const [],
    this.questionCount = 0,
    this.scopedKeys = false,
    this.legacyNumbers = const [],
    this.warning,
  });

  final String id;
  final String fileName;
  final String format;
  final String importedAt;
  final List<EduSourcePageRecord> pages;
  final int questionCount;

  /// Absent on older shelves whose unambiguous history uses filename and number.
  final bool scopedKeys;

  /// After resolving namesakes, only these numbers still own an untagged key.
  final List<String> legacyNumbers;
  bool get hasLegacyKeys => !scopedKeys || legacyNumbers.isNotEmpty;
  String get paperTag => eduPaperTag(fileName, pages.map((page) => page.text));
  final String? warning;

  /// An empty list owns the file-level key. A paper with only repeated
  /// labels already used tagged keys, so it has no ownership to remember.
  List<String>? get untaggedNumbers {
    if (scopedKeys) return legacyNumbers.isEmpty ? null : legacyNumbers;
    final questions = eduQuestionsFromRecord(this);
    if (questions.isEmpty) return const [];
    final numbers = [for (final q in questions) if (q.ledgerTag == null) q.numberLabel];
    return numbers.isEmpty ? null : List.unmodifiable(numbers);
  }

  int get pageCount => pages.length;

  /// Returns the cached page with exact [pageNumber], or `null` if absent.
  EduSourcePageRecord? pageByNumber(int pageNumber) {
    for (final page in pages) {
      if (page.pageNumber == pageNumber) return page;
    }
    return null;
  }

  EduMaterialRecord copyWith({
    String? id,
    String? fileName,
    String? format,
    String? importedAt,
    List<EduSourcePageRecord>? pages,
    int? questionCount,
    bool? scopedKeys,
    List<String>? legacyNumbers,
    String? warning,
    bool clearWarning = false,
  }) => EduMaterialRecord(
    id: id ?? this.id,
    fileName: fileName ?? this.fileName,
    format: format ?? this.format,
    importedAt: importedAt ?? this.importedAt,
    pages: pages == null ? this.pages : List.unmodifiable(pages),
    questionCount: questionCount ?? this.questionCount,
    scopedKeys: scopedKeys ?? this.scopedKeys,
    legacyNumbers: legacyNumbers == null ? this.legacyNumbers : List.unmodifiable(legacyNumbers),
    warning: clearWarning ? null : (warning ?? this.warning),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'fileName': fileName,
    'format': format,
    'importedAt': importedAt,
    'pages': [for (final page in pages) page.toJson()],
    'questionCount': questionCount,
    if (scopedKeys) 'scopedKeys': true,
    if (legacyNumbers.isNotEmpty) 'legacyNumbers': legacyNumbers,
    if (warning != null) 'warning': warning,
  };

  /// Parses [raw] into an [EduMaterialRecord], or returns `null` if malformed.
  static EduMaterialRecord? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = _nonEmptyString(raw['id']);
    final fileName = _nonEmptyString(raw['fileName']);
    if (id == null || fileName == null) return null;
    final format = _nonEmptyString(raw['format']) ?? 'unknown';
    final rawImportedAt = raw['importedAt'];
    final importedAt = rawImportedAt is String ? rawImportedAt : '';
    final pages = <EduSourcePageRecord>[];
    final rawPages = raw['pages'];
    if (rawPages is List) {
      for (final entry in rawPages) {
        final parsed = EduSourcePageRecord.tryFromJson(entry);
        if (parsed != null) pages.add(parsed);
      }
    }
    final questionCount = _parseNonNegativeInt(raw['questionCount']) ?? 0;
    final warning = _nonEmptyString(raw['warning']);
    return EduMaterialRecord(
      id: id,
      fileName: fileName,
      format: format,
      importedAt: importedAt,
      pages: List.unmodifiable(pages),
      questionCount: questionCount,
      scopedKeys: raw['scopedKeys'] == true,
      legacyNumbers: switch (raw['legacyNumbers']) {
        final List numbers => List.unmodifiable(numbers.whereType<String>()),
        _ => const [],
      },
      warning: warning,
    );
  }

  factory EduMaterialRecord.fromJson(Map<String, Object?> json) {
    final parsed = tryFromJson(json);
    if (parsed == null) {
      throw const FormatException('Invalid EduMaterialRecord JSON');
    }
    return parsed;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduMaterialRecord &&
          id == other.id &&
          fileName == other.fileName &&
          format == other.format &&
          importedAt == other.importedAt &&
          questionCount == other.questionCount &&
          scopedKeys == other.scopedKeys &&
          _listEquals(legacyNumbers, other.legacyNumbers) &&
          warning == other.warning &&
          _listEquals(pages, other.pages);

  @override
  int get hashCode => Object.hash(
    id,
    fileName,
    format,
    importedAt,
    questionCount,
    scopedKeys,
    Object.hashAll(legacyNumbers),
    warning,
    Object.hashAll(pages),
  );

  @override
  String toString() =>
      'EduMaterialRecord(id: $id, fileName: $fileName, format: $format, '
      'pages: ${pages.length}, questionCount: $questionCount)';
}

/// Reopening and sprint planning must agree on the same paper and position.
List<EduParsedQuestion> eduQuestionsFromRecord(EduMaterialRecord record) {
  if (record.pages.isEmpty) return const [];
  return splitExamQuestions(
    EduExtractedMaterial(
      fileName: record.fileName,
      format: record.format,
      pages: [
        for (final p in record.pages) EduMaterialPage(pageNumber: p.pageNumber, label: p.displayLabel, text: p.text),
      ],
      truncated: false,
      warning: record.warning,
    ),
    legacyKeys: record.hasLegacyKeys,
    legacyNumbers: record.scopedKeys ? record.legacyNumbers.toSet() : null,
  );
}

/// One course/subject book on the student's personal offline bookshelf.
final class EduSubjectBook {
  const EduSubjectBook({
    required this.id,
    required this.name,
    this.ledgerSubject,
    this.accentIndex = 0,
    this.examDateIso,
    this.materials = const [],
    this.removedLegacyNumbers = const {},
    this.boardIds = const [],
    required this.updatedAt,
    this.archived = false,
  });

  final String id;
  final String name;

  /// Stable subject name pinned on first rename so study-ledger keys survive
  /// renames, delete+undo, and re-imports without losing viewed/assisted state.
  final String? ledgerSubject;
  final int accentIndex;
  final String? examDateIso;
  final List<EduMaterialRecord> materials;

  /// Only the fingerprint and untagged numbers survive the last copy's
  /// deletion. An empty list means the old ledger used the filename alone.
  final Map<String, List<String>> removedLegacyNumbers;
  final List<String> boardIds;
  final String updatedAt;
  final bool archived;

  /// Case- and whitespace-normalized subject name for deduplication and lookup.
  String get normalizedName => normalizeEduSubjectName(name);

  /// Stable subject identity used when constructing study-ledger keys.
  String get effectiveLedgerSubject {
    final pinned = ledgerSubject?.trim();
    if (pinned != null && pinned.isNotEmpty) return pinned;
    return name;
  }

  /// Total cached source pages across all imported materials in this subject.
  int get totalPages {
    var sum = 0;
    for (final material in materials) {
      sum += material.pages.length;
    }
    return sum;
  }

  /// Total imported materials in this subject.
  int get totalMaterials => materials.length;

  /// Total extracted questions across all imported materials in this subject.
  int get totalQuestions {
    var sum = 0;
    for (final material in materials) {
      sum += material.questionCount;
    }
    return sum;
  }

  /// Whole calendar days from [now] until [examDateIso], or `null` if no valid
  /// exam date is set. Returns `0` on exam day and negative values after it.
  int? daysUntilExam(DateTime now) {
    final examDayUtc = _parseExamCalendarDateUtc(examDateIso);
    if (examDayUtc == null) return null;
    final todayUtc = DateTime.utc(now.year, now.month, now.day);
    return examDayUtc.difference(todayUtc).inDays;
  }

  EduSubjectBook copyWith({
    String? id,
    String? name,
    String? ledgerSubject,
    int? accentIndex,
    String? examDateIso,
    bool clearExamDate = false,
    List<EduMaterialRecord>? materials,
    Map<String, List<String>>? removedLegacyNumbers,
    List<String>? boardIds,
    String? updatedAt,
    bool? archived,
  }) => EduSubjectBook(
    id: id ?? this.id,
    name: name ?? this.name,
    ledgerSubject: ledgerSubject ?? this.ledgerSubject,
    accentIndex: accentIndex ?? this.accentIndex,
    examDateIso: clearExamDate ? null : (examDateIso ?? this.examDateIso),
    materials: materials == null ? this.materials : List.unmodifiable(materials),
    removedLegacyNumbers: removedLegacyNumbers == null
        ? this.removedLegacyNumbers
        : Map.unmodifiable(removedLegacyNumbers),
    boardIds: boardIds == null ? this.boardIds : List.unmodifiable(boardIds),
    updatedAt: updatedAt ?? this.updatedAt,
    archived: archived ?? this.archived,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    if (ledgerSubject != null && ledgerSubject!.trim().isNotEmpty) 'ledgerSubject': ledgerSubject,
    'accentIndex': accentIndex,
    if (examDateIso != null) 'examDateIso': examDateIso,
    'materials': [for (final material in materials) material.toJson()],
    if (removedLegacyNumbers.isNotEmpty) 'removedLegacyNumbers': removedLegacyNumbers,
    'boardIds': boardIds,
    'updatedAt': updatedAt,
    'archived': archived,
  };

  /// Parses [raw] into an [EduSubjectBook], or returns `null` if malformed.
  static EduSubjectBook? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = _nonEmptyString(raw['id']);
    final rawName = _nonEmptyString(raw['name']);
    if (id == null || rawName == null) return null;
    final name = normalizeEduSubjectDisplayName(rawName);
    if (name.isEmpty) return null;
    final rawLedgerSubject = _nonEmptyString(raw['ledgerSubject']);
    final normalizedLedger = rawLedgerSubject == null ? null : normalizeEduSubjectDisplayName(rawLedgerSubject);
    final ledgerSubject = (normalizedLedger != null && normalizedLedger.isNotEmpty) ? normalizedLedger : null;
    final accentIndex = _parseNonNegativeInt(raw['accentIndex']) ?? 0;
    final examDateIso = _nonEmptyString(raw['examDateIso']);

    final materials = <EduMaterialRecord>[];
    final seenMaterialIds = <String>{};
    final rawMaterials = raw['materials'];
    if (rawMaterials is List) {
      for (final entry in rawMaterials) {
        final parsed = EduMaterialRecord.tryFromJson(entry);
        if (parsed != null && seenMaterialIds.add(parsed.id)) {
          materials.add(parsed);
        }
      }
    }

    // A legacy key uses both filename and number. Count each paper once,
    // then persist ownership so removing a sibling cannot reassign a collision.
    final legacy = <String, List<int>>{};
    for (final (index, material) in materials.indexed) {
      if (!material.scopedKeys) (legacy[material.fileName.trim()] ??= []).add(index);
    }
    for (final group in legacy.values) {
      if (group.length < 2) continue;
      final papers = <String, List<int>>{};
      for (final i in group) {
        (papers[materials[i].paperTag] ??= []).add(i);
      }
      if (papers.length < 2) continue;
      final counts = <String, int>{};
      final numbers = {
        for (final copies in papers.values) copies: materials[copies.first].untaggedNumbers ?? const <String>[],
      };
      for (final number in numbers.values.expand((labels) => labels)) {
        counts[number] = (counts[number] ?? 0) + 1;
      }
      for (final entry in numbers.entries) {
        final unique = entry.value.where((n) => counts[n] == 1).toList();
        for (final i in entry.key) {
          materials[i] = materials[i].copyWith(scopedKeys: true, legacyNumbers: unique);
        }
      }
    }

    final removedLegacyNumbers = <String, List<String>>{};
    if (raw['removedLegacyNumbers'] case final Map saved) {
      for (final MapEntry(:key, :value) in saved.entries) {
        if (key is! String || value is! List) continue;
        final numbers = List<String>.unmodifiable(value.whereType<String>());
        if (value.isEmpty || numbers.isNotEmpty) removedLegacyNumbers[key] = numbers;
      }
    }

    final boardIds = <String>[];
    final seenBoardIds = <String>{};
    final rawBoards = raw['boardIds'];
    if (rawBoards is List) {
      for (final entry in rawBoards) {
        final boardId = _nonEmptyString(entry);
        if (boardId != null && seenBoardIds.add(boardId)) {
          boardIds.add(boardId);
        }
      }
    }

    final rawUpdatedAt = raw['updatedAt'];
    final updatedAt = rawUpdatedAt is String ? rawUpdatedAt : '';
    final archived = raw['archived'] == true;
    return EduSubjectBook(
      id: id,
      name: name,
      ledgerSubject: ledgerSubject,
      accentIndex: accentIndex,
      examDateIso: examDateIso,
      materials: List.unmodifiable(materials),
      removedLegacyNumbers: Map.unmodifiable(removedLegacyNumbers),
      boardIds: List.unmodifiable(boardIds),
      updatedAt: updatedAt,
      archived: archived,
    );
  }

  factory EduSubjectBook.fromJson(Map<String, Object?> json) {
    final parsed = tryFromJson(json);
    if (parsed == null) {
      throw const FormatException('Invalid EduSubjectBook JSON');
    }
    return parsed;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduSubjectBook &&
          id == other.id &&
          name == other.name &&
          ledgerSubject == other.ledgerSubject &&
          accentIndex == other.accentIndex &&
          examDateIso == other.examDateIso &&
          updatedAt == other.updatedAt &&
          archived == other.archived &&
          _listEquals(materials, other.materials) &&
          removedLegacyNumbers.length == other.removedLegacyNumbers.length &&
          removedLegacyNumbers.entries.every(
            (e) =>
                other.removedLegacyNumbers.containsKey(e.key) &&
                _listEquals(e.value, other.removedLegacyNumbers[e.key]!),
          ) &&
          _listEquals(boardIds, other.boardIds);

  @override
  int get hashCode => Object.hash(
    id,
    name,
    ledgerSubject,
    accentIndex,
    examDateIso,
    updatedAt,
    archived,
    Object.hashAll(materials),
    Object.hashAllUnordered(removedLegacyNumbers.entries.map((e) => Object.hash(e.key, Object.hashAll(e.value)))),
    Object.hashAll(boardIds),
  );

  @override
  String toString() =>
      'EduSubjectBook(id: $id, name: $name, materials: ${materials.length}, '
      'boards: ${boardIds.length}, archived: $archived)';
}

/// Full provenance lookup match carrying the owning [book], [material], and [page].
final class EduSourcePageMatch {
  const EduSourcePageMatch({
    required this.book,
    required this.material,
    required this.page,
  });

  final EduSubjectBook book;
  final EduMaterialRecord material;
  final EduSourcePageRecord page;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduSourcePageMatch &&
          book == other.book &&
          material == other.material &&
          page == other.page;

  @override
  int get hashCode => Object.hash(book, material, page);
}

/// Root persisted state for the personal subject bookshelf (`v: 1`).
final class EduBookshelfState {
  const EduBookshelfState({
    this.books = const [],
    this.activeSubjectId,
  });

  static const int schemaVersion = eduBookshelfSchemaVersion;
  static const EduBookshelfState empty = EduBookshelfState();

  final List<EduSubjectBook> books;
  final String? activeSubjectId;

  bool get isEmpty => books.isEmpty;
  bool get isNotEmpty => books.isNotEmpty;

  List<EduSubjectBook> get activeBooks => List.unmodifiable([
    for (final book in books)
      if (!book.archived) book,
  ]);

  List<EduSubjectBook> get archivedBooks => List.unmodifiable([
    for (final book in books)
      if (book.archived) book,
  ]);

  EduSubjectBook? get activeSubject => activeSubjectId == null ? null : bookById(activeSubjectId!);

  EduSubjectBook? bookById(String id) {
    for (final book in books) {
      if (book.id == id) return book;
    }
    return null;
  }

  /// Finds a subject book matching [name] (case- and whitespace-normalized).
  EduSubjectBook? bookByName(String name) {
    final key = normalizeEduSubjectName(name);
    if (key.isEmpty) return null;
    for (final book in books) {
      if (book.normalizedName == key) return book;
    }
    return null;
  }

  /// Finds a subject book matching [name] by current display name first, then
  /// by its pre-rename [EduSubjectBook.effectiveLedgerSubject] alias.
  EduSubjectBook? bookByNameOrLedgerSubject(String name) {
    final exact = bookByName(name);
    if (exact != null) return exact;
    final key = normalizeEduSubjectName(name);
    if (key.isEmpty) return null;
    for (final book in books) {
      if (book.ledgerSubject != null && normalizeEduSubjectName(book.effectiveLedgerSubject) == key) {
        return book;
      }
    }
    return null;
  }

  /// Returns selectable active subject display names for material intake and
  /// batch import pickers, including unmatched historical [ledgerSubjects]
  /// while never resurrecting archived subjects or pre-rename ledger aliases.
  List<String> selectableSubjectNames(Iterable<String> ledgerSubjects) {
    final result = <String>[];
    final seen = <String>{};
    for (final book in activeBooks) {
      if (seen.add(book.normalizedName)) result.add(book.name);
      if (book.ledgerSubject != null) {
        final ledgerNorm = normalizeEduSubjectName(book.effectiveLedgerSubject);
        if (ledgerNorm.isNotEmpty) seen.add(ledgerNorm);
      }
    }
    final archivedNames = {
      for (final book in archivedBooks) ...[
        book.normalizedName,
        if (book.ledgerSubject != null) normalizeEduSubjectName(book.effectiveLedgerSubject),
      ],
    };
    for (final raw in ledgerSubjects) {
      final trimmed = raw.trim();
      final norm = normalizeEduSubjectName(trimmed);
      if (norm.isNotEmpty && !archivedNames.contains(norm) && seen.add(norm)) {
        result.add(trimmed);
      }
    }
    return result;
  }

  /// Resolves the stable study-ledger subject key for [subjectName], preserving
  /// the owning book's pre-rename [EduSubjectBook.effectiveLedgerSubject].
  String ledgerSubjectForName(String subjectName) {
    final book = bookByNameOrLedgerSubject(subjectName);
    return book?.effectiveLedgerSubject ?? subjectName;
  }

  /// Locates the exact [EduSourcePageRecord] matching the supplied provenance
  /// filters for instant `[P.14 原页]` jumping.
  EduSourcePageRecord? findSourcePage({
    String? subjectName,
    String? fileName,
    int? pageNumber,
  }) => findSourcePageMatch(
    subjectName: subjectName,
    fileName: fileName,
    pageNumber: pageNumber,
  )?.page;

  /// Locates the matching [EduSourcePageMatch] (book + material + page) for
  /// provenance jumping.
  EduSourcePageMatch? findSourcePageMatch({
    String? subjectName,
    String? fileName,
    int? pageNumber,
  }) {
    final subjectFilter = subjectName == null ? '' : normalizeEduSubjectName(subjectName);
    final rawSubjectId = subjectName?.trim() ?? '';
    final fileFilter = fileName == null ? '' : _normalizeFileName(fileName);
    final rawFileId = fileName?.trim() ?? '';

    if (subjectFilter.isEmpty && fileFilter.isEmpty && pageNumber == null) {
      return null;
    }
    if (pageNumber != null && pageNumber < 1) {
      return null;
    }

    final candidateBooks = _candidateBooks(subjectFilter: subjectFilter, rawSubjectId: rawSubjectId);
    if (candidateBooks.isEmpty) return null;

    if (fileFilter.isEmpty) {
      for (final book in candidateBooks) {
        for (final material in book.materials) {
          final page = _selectPage(material, pageNumber);
          if (page != null) {
            return EduSourcePageMatch(book: book, material: material, page: page);
          }
        }
      }
      return null;
    }

    final queryBase = _baseName(fileFilter);
    final queryStem = _fileStem(queryBase);

    // Tier 1: exact normalized fileName or material id match.
    for (final book in candidateBooks) {
      for (final material in book.materials) {
        final normName = _normalizeFileName(material.fileName);
        if (normName == fileFilter || material.id == rawFileId) {
          final page = _selectPage(material, pageNumber);
          if (page != null) {
            return EduSourcePageMatch(book: book, material: material, page: page);
          }
        }
      }
    }

    // Tier 2: basename match (handles path-prefixed vs plain filenames).
    for (final book in candidateBooks) {
      for (final material in book.materials) {
        final matBase = _baseName(_normalizeFileName(material.fileName));
        if (matBase == queryBase) {
          final page = _selectPage(material, pageNumber);
          if (page != null) {
            return EduSourcePageMatch(book: book, material: material, page: page);
          }
        }
      }
    }

    // Tier 3: extensionless stem match (e.g. "微积分讲义" -> "微积分讲义.pdf").
    if (queryStem.isNotEmpty) {
      for (final book in candidateBooks) {
        for (final material in book.materials) {
          final matStem = _fileStem(_baseName(_normalizeFileName(material.fileName)));
          if (matStem == queryStem) {
            final page = _selectPage(material, pageNumber);
            if (page != null) {
              return EduSourcePageMatch(book: book, material: material, page: page);
            }
          }
        }
      }
    }

    return null;
  }

  List<EduSubjectBook> _candidateBooks({
    required String subjectFilter,
    required String rawSubjectId,
  }) {
    if (subjectFilter.isNotEmpty) {
      final exact = <EduSubjectBook>[
        for (final book in books)
          if (book.normalizedName == subjectFilter ||
              (book.ledgerSubject != null && normalizeEduSubjectName(book.effectiveLedgerSubject) == subjectFilter))
            book,
      ];
      if (exact.isNotEmpty) return exact;
      return [
        for (final book in books)
          if (book.id == rawSubjectId) book,
      ];
    }

    // Prioritize active subject, then non-archived books, then archived books.
    final ordered = <EduSubjectBook>[];
    final seen = <String>{};
    final active = activeSubject;
    if (active != null && seen.add(active.id)) {
      ordered.add(active);
    }
    for (final book in books) {
      if (!book.archived && seen.add(book.id)) {
        ordered.add(book);
      }
    }
    for (final book in books) {
      if (book.archived && seen.add(book.id)) {
        ordered.add(book);
      }
    }
    return ordered;
  }

  static EduSourcePageRecord? _selectPage(EduMaterialRecord material, int? pageNumber) {
    if (pageNumber != null) return material.pageByNumber(pageNumber);
    return material.pages.isEmpty ? null : material.pages.first;
  }

  EduBookshelfState copyWith({
    List<EduSubjectBook>? books,
    String? activeSubjectId,
    bool clearActiveSubjectId = false,
  }) => EduBookshelfState(
    books: books == null ? this.books : List.unmodifiable(books),
    activeSubjectId: clearActiveSubjectId ? null : (activeSubjectId ?? this.activeSubjectId),
  );

  Map<String, Object?> toJson() => {
    'v': schemaVersion,
    'books': [for (final book in books) book.toJson()],
    if (activeSubjectId != null) 'activeSubjectId': activeSubjectId,
  };

  String toJsonString() => jsonEncode(toJson());

  /// Deserializes a versioned (`v: 1`) bookshelf payload; any corrupt, unknown-
  /// version, or non-object value degrades cleanly to [EduBookshelfState.empty].
  factory EduBookshelfState.fromJson(Object? raw) {
    if (raw is! Map) return empty;
    if (raw['v'] != schemaVersion) return empty;
    final rawBooks = raw['books'];
    if (rawBooks is! List) return empty;

    final books = <EduSubjectBook>[];
    final seenIds = <String>{};
    final seenNames = <String>{};
    for (final entry in rawBooks) {
      final parsed = EduSubjectBook.tryFromJson(entry);
      if (parsed == null) continue;
      if (seenIds.contains(parsed.id) || seenNames.contains(parsed.normalizedName)) continue;
      seenIds.add(parsed.id);
      seenNames.add(parsed.normalizedName);
      books.add(parsed);
    }

    final rawActive = _nonEmptyString(raw['activeSubjectId']);
    final validActive = rawActive != null && seenIds.contains(rawActive) ? rawActive : null;
    return EduBookshelfState(
      books: List.unmodifiable(books),
      activeSubjectId: validActive,
    );
  }

  /// Decodes a JSON string into [EduBookshelfState]; corrupt or empty strings
  /// degrade cleanly to [EduBookshelfState.empty].
  static EduBookshelfState parse(String? source) {
    if (source == null || source.trim().isEmpty) return empty;
    try {
      return EduBookshelfState.fromJson(jsonDecode(source));
    } on FormatException {
      return empty;
    } on Object {
      return empty;
    }
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduBookshelfState &&
          activeSubjectId == other.activeSubjectId &&
          _listEquals(books, other.books);

  @override
  int get hashCode => Object.hash(activeSubjectId, Object.hashAll(books));

  @override
  String toString() => 'EduBookshelfState(books: ${books.length}, activeSubjectId: $activeSubjectId)';
}

String? _nonEmptyString(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

int? _parsePositiveInt(Object? value) {
  if (value is int) return value >= 1 ? value : null;
  if (value is num && value.isFinite && value == value.truncateToDouble()) {
    final i = value.toInt();
    return i >= 1 ? i : null;
  }
  return null;
}

int? _parseNonNegativeInt(Object? value) {
  if (value is int) return value >= 0 ? value : null;
  if (value is num && value.isFinite && value == value.truncateToDouble()) {
    final i = value.toInt();
    return i >= 0 ? i : null;
  }
  return null;
}

DateTime? _parseExamCalendarDateUtc(String? rawIso) {
  if (rawIso == null) return null;
  final trimmed = rawIso.trim();
  if (trimmed.isEmpty) return null;
  final match = _isoDatePrefixRe.firstMatch(trimmed);
  if (match == null) return null;
  // Reject malformed time components such as "2026-06-20T99:99:99".
  if (DateTime.tryParse(trimmed) == null) return null;
  final year = int.tryParse(match.group(1)!);
  final month = int.tryParse(match.group(2)!);
  final day = int.tryParse(match.group(3)!);
  if (year == null || month == null || day == null) return null;
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  final candidate = DateTime.utc(year, month, day);
  // Reject impossible calendar dates such as February 30 that DateTime rolls over.
  if (candidate.year != year || candidate.month != month || candidate.day != day) {
    return null;
  }
  return candidate;
}

String _normalizeFileName(String raw) => raw.trim().replaceAll(_whitespaceRunRe, ' ').toLowerCase();

String _baseName(String normalized) {
  final slash = normalized.lastIndexOf('/');
  final backslash = normalized.lastIndexOf(r'\');
  final cut = slash > backslash ? slash : backslash;
  return cut >= 0 ? normalized.substring(cut + 1) : normalized;
}

String _fileStem(String baseName) {
  final dot = baseName.lastIndexOf('.');
  if (dot <= 0) return baseName;
  return baseName.substring(0, dot);
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
