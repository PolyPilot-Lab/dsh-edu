// File-backed atomic Whiteboard Archive replacing fragile SharedPreferences
// storage for DSH-EDU infinite whiteboards.
// Stores a fast metadata index (index.json) alongside per-board JSON payloads
// (boards/<safeId>.json) written atomically via temp file + rename.
// Pure Dart outside lib/ui/ to obey test/arch/import_direction_test.dart.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'edu_board_encoding.dart';
import 'edu_board_ink.dart';
import 'edu_board_model.dart';
import 'edu_board_store.dart';
import 'edu_board_stream.dart';

/// Only steps present in both documents can carry progress. Matching IDs
/// alone cannot establish that a replacement still teaches the same content.
int? sharedEduBoardStepCount(EduBoardDoc? previous, EduBoardDoc? next) {
  if (previous == null || next == null || previous.effectiveLedgerKey != next.effectiveLedgerKey) return null;
  if (!sameEduBoardStepPrefix(previous, next)) return null;
  return math.min(previous.steps.length, next.steps.length);
}

/// A step-local key alone cannot identify a prompt. Keep the correspondence
/// with the snapshot's owner and pass it only to the ledger being restored.
final class EduBoardRetestHistory {
  const EduBoardRetestHistory._(this.boardId, this.original, this.sessionId, this.aliases);

  final String boardId;
  final String original;
  final String? sessionId;
  final Map<String, String> aliases;
}

/// Immutable persisted snapshot of a single DSH-EDU whiteboard session.
final class EduBoardSnapshot {
  const EduBoardSnapshot({
    required this.id,
    required this.title,
    this.subject,
    this.ledgerKey,
    this.sessionId,
    required this.rawBoardJson,
    this.sourceDigest,
    this.inkJson = '[]',
    this.inkCardHeights = const {},
    this.revealedCount = 0,
    this.surface = EduBoardSurface.whiteboard,
    this.stepCount = 0,
    this.inkStrokeCount = 0,
    this.summary,
    this.labLabels = const [],
    this.sourceFileName,
    this.sourceFileExt,
    required this.updatedAt,
    this.supersededDigests = const [],
  });

  /// The effective document takes precedence over a caller's original chat fence.
  factory EduBoardSnapshot.fromDoc(
    EduBoardDoc doc, {
    String? rawBoardJson,
    String? sessionId,
    String inkJson = '[]',
    int? inkStrokeCount,
    int? revealedCount,
    EduBoardSurface surface = EduBoardSurface.whiteboard,
    String? updatedAt,
  }) {
    final resolvedStrokeCount = inkStrokeCount ?? _countValidInkStrokes(inkJson);
    // Normalize raw JSON, NDJSON and fenced messages exactly as the chat resolver does.
    final source = rawBoardJson == null ? null : parseStreamingEduBoard(rawBoardJson, fallbackId: doc.id)?.doc;
    final resolvedReveal = (revealedCount ?? (doc.revealStepByStep ? 1 : doc.steps.length)).clamp(0, doc.steps.length);
    final preview = _visiblePreview(doc, resolvedReveal);
    return EduBoardSnapshot(
      id: doc.id,
      title: doc.title,
      subject: doc.subject,
      ledgerKey: doc.ledgerKey,
      sessionId: sessionId,
      rawBoardJson: encodeEduBoard(doc),
      sourceDigest: source != null && source.id == doc.id ? _boardDigest(encodeEduBoard(source)) : null,
      inkJson: inkJson,
      inkCardHeights: doc.inkCardHeights,
      revealedCount: resolvedReveal,
      surface: surface,
      stepCount: doc.steps.length,
      inkStrokeCount: resolvedStrokeCount < 0 ? 0 : resolvedStrokeCount,
      summary: preview.summary,
      labLabels: preview.labs,
      sourceFileName: preview.source,
      sourceFileExt: preview.source == null ? null : _extractFileExt(preview.source!),
      updatedAt: (updatedAt != null && updatedAt.trim().isNotEmpty)
          ? updatedAt.trim()
          : DateTime.now().toUtc().toIso8601String(),
    );
  }

  final String id;
  final String title;
  final String? subject;
  final String? ledgerKey;
  final String? sessionId;

  /// Board IDs come from the model and are unique only inside a conversation.
  /// Keep the document ID unchanged for patch targets and the study ledger.
  (String?, String) get _identity => (_nonEmptyStr(sessionId), id.trim());

  String get shelfKey => _nonEmptyStr(sessionId) == null ? id : _storageKey(id, sessionId);
  final String rawBoardJson;

  /// Digest of the canonical chat fence before any update_step or replace_step edits.
  /// Older snapshots and boards without a source fence may lack this value.
  final String? sourceDigest;
  final String inkJson;
  final Map<String, double> inkCardHeights;
  final int revealedCount;
  final EduBoardSurface surface;
  final int stepCount;
  final int inkStrokeCount;

  /// Concise, plain-text explanation summary for drawer/bookshelf cards.
  final String? summary;

  /// Distinct interactive lab labels embedded in this board (e.g. `切线可动实验`).
  final List<String> labLabels;

  /// Optional linked source file or photo name (e.g. `高数期末模拟卷A.pdf`).
  final String? sourceFileName;

  /// Optional uppercase extension badge for [sourceFileName] (e.g. `PDF`, `PNG`).
  final String? sourceFileExt;

  /// ISO-8601 timestamp string (UTC recommended).
  final String updatedAt;

  /// Resolved documents may differ from their source fence after patches.
  /// Consecutive corrections must retire each of those payloads independently.
  final List<String> supersededDigests;

  /// Parsed UTC [DateTime] for [updatedAt], or null if malformed.
  DateTime? get updatedAtDateTime => DateTime.tryParse(updatedAt)?.toUtc();

  /// Whether this snapshot carries a non-empty board payload (vs index-only metadata).
  bool get hasBoardPayload => rawBoardJson.trim().isNotEmpty;

  /// Whether this snapshot records at least one handwritten stroke.
  bool get hasInk => inkStrokeCount > 0;

  /// Parses [rawBoardJson] back into an [EduBoardDoc], or null if absent/invalid.
  EduBoardDoc? parseBoardDoc() {
    final doc = _parseArchive(rawBoardJson, id);
    return inkCardHeights.isEmpty ? doc : doc?.copyWith(inkCardHeights: inkCardHeights);
  }

  static EduBoardDoc? _parseArchive(String rawBoardJson, String id) {
    if (rawBoardJson.isEmpty || rawBoardJson.length > EduBoardArchive.maxRawBoardBytes) return null;
    EduBoardDoc? doc;
    try {
      final map = jsonDecode(rawBoardJson);
      if (map is! Map<String, Object?>) return null;
      doc = parseEduBoardMap(map, fallbackId: id, archived: true);
    } on FormatException {
      // Older snapshots can contain a stream of NDJSON events or a fenced board.
      doc = parseStreamingEduBoard(rawBoardJson, fallbackId: id)?.doc;
    }
    return doc;
  }

  /// A different original cannot establish ownership of a sessionless fence.
  /// Preserve both recoverable aliases and bases whose patches have yet to arrive.
  bool protectsLegacyRetestsFrom(EduBoardDoc next) {
    if (sessionId != null || !hasBoardPayload) return false;
    if (stepCount <= next.steps.length && ledgerKey == next.effectiveLedgerKey) return false;
    final previous = parseBoardDoc();
    if (previous == null) return false;
    final missingPatches = stepCount > previous.steps.length;
    if (missingPatches && next.steps.length < stepCount) return true;
    if (previous.effectiveLedgerKey == next.effectiveLedgerKey) return false;
    return missingPatches || retestHistoryFor(previous, sessionId: null) != null;
  }

  /// Recover only unambiguous step defaults from this board's previous payload.
  /// Older pages did not save sessionId, so the ledger must also verify both rows.
  EduBoardRetestHistory? retestHistoryFor(EduBoardDoc current, {required String? sessionId}) {
    if (current.id != id || (this.sessionId != null && this.sessionId != sessionId)) return null;
    final original = current.effectiveLedgerKey;
    if (ledgerKey != null && ledgerKey != original) return null;
    final archived = parseBoardDoc();
    if (archived == null || archived.id != id || archived.effectiveLedgerKey != original) return null;
    final aliases = <String, String>{};
    final seen = <String>{};
    void observe(EduBoardStep step, {bool appended = false}) {
      final spec = step.closedBook;
      if (spec == null) return;
      final key = spec.legacyVariantKey ?? spec.variantKey;
      if (!seen.add(key)) {
        aliases.remove(key);
      } else if (key != original && (appended ? spec.legacyVariantKey == 'variant_1' : key == '${step.id}_retest')) {
        aliases[key] = spec.anonymousKeyFor(original);
      }
    }

    for (final step in archived.steps) {
      observe(step);
    }
    // A v2.1.0 fence can omit patches that were counted in the snapshot.
    // A complete base is not evidence that a new draft once used variant_1.
    if (stepCount > archived.steps.length &&
        current.steps.length >= stepCount &&
        current.steps.any((s) => s.closedBook?.legacyVariantKey == 'variant_1')) {
      final extra = {for (final step in current.steps) step.id: step};
      final sameBase = archived.steps.every((old) {
        final step = extra.remove(old.id);
        return step != null &&
            step.kind == old.kind &&
            step.title == old.title &&
            step.body == old.body &&
            step.formula == old.formula &&
            step.closedBook == old.closedBook;
      });
      if (sameBase) {
        for (final step in extra.values) {
          observe(step, appended: true);
        }
      }
    }
    if (aliases.isEmpty) return null;
    return EduBoardRetestHistory._(id, original, sessionId, Map.unmodifiable(aliases));
  }

  /// Decodes [inkJson] into sanitized world-space [EduInkStroke] instances.
  List<EduInkStroke> decodeInkStrokes() {
    if (inkJson.trim().isEmpty || inkJson.trim() == '[]') return const [];
    final controller = EduInkController()..loadJson(inkJson);
    return controller.strokes;
  }

  EduBoardSnapshot copyWith({
    String? id,
    String? title,
    String? subject,
    String? ledgerKey,
    String? sessionId,
    String? rawBoardJson,
    String? sourceDigest,
    String? inkJson,
    Map<String, double>? inkCardHeights,
    int? revealedCount,
    EduBoardSurface? surface,
    int? stepCount,
    int? inkStrokeCount,
    String? updatedAt,
    List<String>? supersededDigests,
  }) {
    final count = revealedCount ?? this.revealedCount;
    final payload = rawBoardJson ?? this.rawBoardJson;
    // Stripping the payload for an index preserves its preview. Any new board
    // or change of progress must rebuild *all* visible fields together.
    final refresh = count != this.revealedCount || (rawBoardJson != null && rawBoardJson.isNotEmpty);
    final preview = refresh
        ? _visiblePreview(_parseArchive(payload, id ?? this.id), count)
        : (summary: summary, labs: labLabels, source: sourceFileName);
    return EduBoardSnapshot(
      id: id ?? this.id,
      title: title ?? this.title,
      subject: subject ?? this.subject,
      ledgerKey: ledgerKey ?? this.ledgerKey,
      sessionId: sessionId ?? this.sessionId,
      rawBoardJson: payload,
      sourceDigest: sourceDigest ?? this.sourceDigest,
      inkJson: inkJson ?? this.inkJson,
      inkCardHeights: inkCardHeights ?? this.inkCardHeights,
      revealedCount: count,
      surface: surface ?? this.surface,
      stepCount: stepCount ?? this.stepCount,
      inkStrokeCount: inkStrokeCount ?? this.inkStrokeCount,
      summary: preview.summary,
      labLabels: preview.labs,
      sourceFileName: preview.source,
      sourceFileExt: preview.source == null ? null : _extractFileExt(preview.source!),
      updatedAt: updatedAt ?? this.updatedAt,
      supersededDigests: supersededDigests ?? this.supersededDigests,
    );
  }

  // Earlier previews could count a later column too soon after clipping the first.
  static const _previewVersion = 3;

  Map<String, Object?> get _previewJson => {
    'version': _previewVersion,
    'revealedCount': revealedCount,
    'summary': ?summary,
    if (labLabels.isNotEmpty) 'labs': labLabels,
    'source': ?sourceFileName,
  };

  /// Full serialization for `boards/<safeId>.json`.
  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    if (subject != null) 'subject': subject,
    if (ledgerKey != null) 'ledgerKey': ledgerKey,
    if (sessionId != null) 'sessionId': sessionId,
    'rawBoardJson': rawBoardJson,
    if (sourceDigest != null) 'sourceDigest': sourceDigest,
    'inkJson': inkJson,
    if (inkCardHeights.isNotEmpty) 'inkCardHeights': inkCardHeights,
    'revealedCount': revealedCount,
    'surface': surface.name,
    'stepCount': stepCount,
    'inkStrokeCount': inkStrokeCount,
    'visiblePreview': _previewJson,
    'updatedAt': updatedAt,
    if (supersededDigests.isNotEmpty) 'supersededDigests': supersededDigests,
  };

  /// Lightweight serialization for `index.json` (omits large board/ink payloads).
  Map<String, Object?> toIndexJson({required String fileName}) => {
    'id': id,
    'fileName': fileName,
    'title': title,
    if (subject != null) 'subject': subject,
    if (ledgerKey != null) 'ledgerKey': ledgerKey,
    if (sessionId != null) 'sessionId': sessionId,
    'revealedCount': revealedCount,
    'surface': surface.name,
    'stepCount': stepCount,
    'inkStrokeCount': inkStrokeCount,
    'visiblePreview': _previewJson,
    'updatedAt': updatedAt,
  };

  static EduBoardSnapshot? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final id = _nonEmptyStr(map['id']);
    if (id == null) return null;
    final title = _nonEmptyStr(map['title']) ?? '互动白板';
    final rawBoardJson = map['rawBoardJson'] is String ? map['rawBoardJson']! as String : '';
    final inkJson = map['inkJson'] is String ? map['inkJson']! as String : '[]';
    final heights = map['inkCardHeights'];
    final revealedCount = _nonNegInt(map['revealedCount']);
    final stepCount = _nonNegInt(map['stepCount']);
    final inkStrokeCount = _nonNegInt(map['inkStrokeCount']);
    final updatedAt = _nonEmptyStr(map['updatedAt']) ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true).toIso8601String();
    // Legacy metadata came from the whole board. Only a preview bound to
    // this exact progress is reusable; otherwise derive it from the payload.
    final cache = map['visiblePreview'];
    final preview = cache is Map &&
        cache['version'] == _previewVersion &&
        cache['revealedCount'] == revealedCount &&
        revealedCount > 0
        ? (
            summary: _nonEmptyStr(cache['summary']),
            labs: List<String>.unmodifiable([
              if (cache['labs'] case final List labs)
                for (final entry in labs.take(3)) ?_nonEmptyStr(entry),
            ]),
            source: _nonEmptyStr(cache['source']),
          )
        : _visiblePreview(_parseArchive(rawBoardJson, id), revealedCount);
    return EduBoardSnapshot(
      id: id,
      title: title,
      subject: _nonEmptyStr(map['subject']),
      ledgerKey: _nonEmptyStr(map['ledgerKey']),
      sessionId: _nonEmptyStr(map['sessionId']),
      rawBoardJson: rawBoardJson,
      sourceDigest: _nonEmptyStr(map['sourceDigest']),
      inkJson: inkJson,
      inkCardHeights: heights is Map
          ? Map.unmodifiable({
              for (final MapEntry(:key, :value) in heights.entries)
                if (key is String && value is num && value.isFinite && value > 0) key: value.toDouble(),
            })
          : const {},
      revealedCount: revealedCount,
      surface: EduBoardSurface.parse(map['surface']),
      stepCount: stepCount,
      inkStrokeCount: inkStrokeCount,
      summary: preview.summary,
      labLabels: preview.labs,
      sourceFileName: preview.source,
      sourceFileExt: preview.source == null ? null : _extractFileExt(preview.source!),
      updatedAt: updatedAt,
      supersededDigests: switch (map['supersededDigests']) {
        final List digests => List<String>.unmodifiable(digests.whereType<String>().toSet()),
        _ => const [],
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduBoardSnapshot &&
          id == other.id &&
          title == other.title &&
          subject == other.subject &&
          ledgerKey == other.ledgerKey &&
          sessionId == other.sessionId &&
          rawBoardJson == other.rawBoardJson &&
          sourceDigest == other.sourceDigest &&
          inkJson == other.inkJson &&
          inkCardHeights.length == other.inkCardHeights.length &&
          inkCardHeights.entries.every((e) => other.inkCardHeights[e.key] == e.value) &&
          revealedCount == other.revealedCount &&
          surface == other.surface &&
          stepCount == other.stepCount &&
          inkStrokeCount == other.inkStrokeCount &&
          summary == other.summary &&
          _stringListEquals(labLabels, other.labLabels) &&
          sourceFileName == other.sourceFileName &&
          sourceFileExt == other.sourceFileExt &&
          updatedAt == other.updatedAt &&
          _stringListEquals(supersededDigests, other.supersededDigests);

  @override
  int get hashCode => Object.hash(
    id,
    title,
    subject,
    ledgerKey,
    sessionId,
    rawBoardJson,
    sourceDigest,
    inkJson,
    Object.hashAllUnordered(inkCardHeights.entries.map((e) => Object.hash(e.key, e.value))),
    revealedCount,
    surface,
    stepCount,
    inkStrokeCount,
    summary,
    Object.hashAll(labLabels),
    sourceFileName,
    sourceFileExt,
    updatedAt,
    Object.hashAll(supersededDigests),
  );

  @override
  String toString() =>
      'EduBoardSnapshot(id: $id, title: $title, subject: $subject, '
      'steps: $stepCount, revealed: $revealedCount, inkStrokes: $inkStrokeCount, updatedAt: $updatedAt)';
}

/// File-backed atomic archive of DSH-EDU whiteboards.
///
/// Storage layout under [rootDir]:
/// - `index.json`: versioned metadata index for fast listing and subject filtering.
/// - `boards/<safeId>.json`: per-board atomic payload containing full board & ink JSON.
class EduBoardArchive {
  EduBoardArchive({
    Future<Directory> Function()? rootDir,
    this.hostScope,
    int maxSnapshots = defaultMaxSnapshots,
    DateTime Function()? clock,
  }) : _rootDir = rootDir ?? _defaultRootDir,
       maxSnapshots = maxSnapshots < 1 ? 1 : maxSnapshots,
       _clock = clock ?? DateTime.now;

  static const int schemaVersion = 1;
  static const int defaultMaxSnapshots = 200;
  static const int maxRawBoardBytes = 256 * 1024;
  static const int maxInkJsonBytes = 512 * 1024;
  static const String indexFileName = 'index.json';
  static const String boardsDirName = 'boards';

  static final RegExp _safeNameRe = RegExp(r'^[A-Za-z0-9_-]+$');
  static final Map<Object, Future<void>> _queues = {};
  static int _writeNonce = 0;

  final Future<Directory> Function() _rootDir;

  /// Opaque owner shared with preference fallbacks, including delayed writes.
  final String? hostScope;
  final int maxSnapshots;
  final DateTime Function() _clock;

  static Future<Directory> _defaultRootDir() async {
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}${Platform.pathSeparator}edu_boards');
  }

  /// Sanitizes an arbitrary logical board [id] into a collision-resistant,
  /// strictly filesystem-safe basename without path separators or traversal segments.
  ///
  /// Throws [ArgumentError] if [id] is empty or whitespace-only.
  static String sanitizeBoardId(String id) {
    final trimmed = id.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(id, 'id', 'Board id must not be empty.');
    }
    final slug = trimmed
        .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final prefix = slug.isEmpty
        ? 'board'
        : (slug.length > 40 ? slug.substring(0, 40) : slug);
    final digest = sha256.convert(utf8.encode(trimmed)).toString().substring(0, 16);
    return '${prefix}_$digest';
  }

  /// Atomically persists [snapshot] to `boards/<safeId>.json` and updates `index.json`.
  /// Evicts oldest snapshots beyond [maxSnapshots] and cleans up their payload files.
  Future<EduBoardSnapshot> saveSnapshot(EduBoardSnapshot snapshot) =>
      _serialized((root) => _saveSnapshot(root, snapshot));

  /// History has no evidence of a new delivery. Only fill a vacancy, checking
  /// capacity and ownership under the same lock as competing board writes.
  Future<EduBoardSnapshot?> importMissingDocument(EduBoardSnapshot document) => _serialized((root) async {
    final entries = await _readOrRebuildIndex(root);
    if (entries.length >= maxSnapshots || entries.any((e) => e.snapshot._identity == document._identity)) return null;
    if (await _readSnapshot(root, document.id, document.sessionId) != null) return null;
    return _saveSnapshot(root, document);
  });

  /// Merge the resolved content under the same lock as ink and progress writes.
  /// Opening an earlier chat card must not roll an expanded board back to its base.
  /// Only an observed [liveUpdate] may intentionally replace a longer document.
  Future<EduBoardSnapshot?> saveDocument(
    EduBoardSnapshot document, {
    bool liveUpdate = false,
  }) => _serialized((root) async {
    final previous = await _readSnapshot(root, document.id, document.sessionId);
    if (previous == null) return _saveSnapshot(root, document);
    if (previous.rawBoardJson == document.rawBoardJson) {
      // A completed ink migration may have already removed the legacy preferences.
      if (previous.stepCount != 0) return null;
      final count = previous.parseBoardDoc()?.steps.length;
      if (count == null) return null;
      return _saveSnapshot(root, previous.copyWith(stepCount: count));
    }
    final prior = previous.parseBoardDoc();
    final next = document.parseBoardDoc();
    final oldLength = prior?.steps.length ?? previous.stepCount;
    final newLength = next?.steps.length ?? document.stepCount;
    final shorter = previous.hasBoardPayload && oldLength > newLength;
    if (shorter && !liveUpdate) return null;
    if (!liveUpdate && previous.hasBoardPayload) {
      final incoming = _boardDigest(document.rawBoardJson);
      // A decoded replay may lack a fence. A full-screen card may instead carry
      // a different, older fence for the same ID. Neither can supersede an edit.
      // The original fence can be longer after a voice correction. Compare the
      // payload, not just its length or origin: a real append has a new digest.
      if (incoming == previous.sourceDigest || previous.supersededDigests.contains(incoming)) return null;
      if (oldLength == newLength && document.sourceDigest == null) return null;
      if (oldLength == newLength &&
          incoming == document.sourceDigest &&
          previous.sourceDigest != _boardDigest(previous.rawBoardJson)) {
        // Only enrich a legacy snapshot if its complete canonical content is unchanged.
        if (previous.sourceDigest != null || prior == null || encodeEduBoard(prior) != document.rawBoardJson) {
          return null;
        }
      }
    }
    // A non-final column insertion changes the flattened prefix even when the board grows.
    // A background title correction changes the derived ledger key. It is
    // not a learner action and must not reopen a fully concealed snapshot.
    final limit = !liveUpdate && previous.revealedCount == 0
        ? 0
        : shorter
        ? null
        : sharedEduBoardStepCount(prior, next);
    return _saveSnapshot(root, document.copyWith(
      sourceDigest: document.sourceDigest ?? previous.sourceDigest,
      supersededDigests: shorter
          ? List<String>.unmodifiable({...previous.supersededDigests, _boardDigest(previous.rawBoardJson)})
          : previous.supersededDigests,
      inkJson: previous.inkJson,
      inkCardHeights: previous.inkCardHeights,
      inkStrokeCount: previous.inkStrokeCount,
      surface: previous.surface,
      revealedCount: limit == null ? document.revealedCount : previous.revealedCount.clamp(0, limit),
    ));
  });

  Future<EduBoardSnapshot> _saveSnapshot(Directory root, EduBoardSnapshot snapshot) async {
    final id = snapshot.id.trim();
    if (id.isEmpty) {
      throw ArgumentError.value(snapshot.id, 'snapshot.id', 'Board id must not be empty.');
    }
    _validatePayloadCaps(rawBoardJson: snapshot.rawBoardJson, inkJson: snapshot.inkJson);

    final normalized = snapshot.copyWith(
      id: id,
      title: snapshot.title.trim().isEmpty ? '互动白板' : snapshot.title.trim(),
      revealedCount: snapshot.revealedCount < 0 ? 0 : snapshot.revealedCount,
      stepCount: snapshot.stepCount < 0 ? 0 : snapshot.stepCount,
      inkStrokeCount: snapshot.inkStrokeCount < 0 ? 0 : snapshot.inkStrokeCount,
      updatedAt: snapshot.updatedAt.trim().isEmpty ? _nowIso() : snapshot.updatedAt.trim(),
    );

    await _ensureRoot(root);
    final boardFile = await _boardFileForId(root, normalized.id, normalized.sessionId);
    await _atomicWriteJson(boardFile, {
      'version': schemaVersion,
      'snapshot': normalized.toJson(),
    });

    await _upsertIndexWithEviction(root, normalized, boardFile.uri.pathSegments.last);
    return normalized;
  }

  /// A missing [sessionId] selects only boards saved without a session.
  Future<EduBoardSnapshot?> loadSnapshot(String id, {String? sessionId}) =>
      _serialized((root) => _readSnapshot(root, id, sessionId));

  /// Resolve the storage ID once for both the background importer and the
  /// canvas. A new board always uses its row key. An older, matching board
  /// continues to own its ink, progress, ledger and shelf links under its ID.
  Future<({String id, EduBoardSnapshot? snapshot, String? ink, int? reveal})> loadDocumentState(
    EduBoardDoc doc, {
    String? sessionId,
  }) async {
    Future<({String id, EduBoardSnapshot? snapshot, String? ink, int? reveal})> load(String id) =>
        _queued((hostScope, sessionId, id.trim()), () async {
          final record = await EduBoardStore.loadInkRecord(id, sessionId: sessionId, hostScope: hostScope);
          final reveal = doc.revealStepByStep
              ? await EduBoardStore.loadRevealedCount(id, sessionId: sessionId, hostScope: hostScope)
              : null;
          final pending = record.pending;
          var ink = record.ink;
          EduBoardSnapshot? snapshot;
          try {
            // A legacy ID may name an unrelated lesson. Check the live card
            // before touching that file, then compare its revision under lock.
            if (pending != null && pending.document != _boardDigest(encodeEduBoard(doc.copyWith(id: id)))) ink = null;
            if (pending != null && ink != null) {
              final edit = ink;
              snapshot = await _serialized((root) async {
                final old = await _readSnapshot(root, id, sessionId);
                if (old == null && !pending.archived) return null;
                ink = null; // Never feed this edit through a legacy merge.
                if (old == null || _boardDigest(old.rawBoardJson) != pending.document ||
                    (old.updatedAtDateTime?.microsecondsSinceEpoch ?? 0) > pending.time) {
                  return old;
                }
                final count = _countValidInkStrokes(edit);
                if (count == 0 && edit != '[]') return old;
                final updated = old.copyWith(
                  inkJson: edit,
                  inkStrokeCount: count,
                  inkCardHeights: pending.heights,
                  updatedAt: _nowIso(),
                );
                try {
                  await _saveSnapshot(root, updated);
                  await EduBoardStore.saveInk(id, '[]', sessionId: sessionId, hostScope: hostScope);
                } catch (_) {
                  // A read-only archive can still show the pending edit.
                }
                return updated;
              });
            } else {
              snapshot = await loadSnapshot(id, sessionId: sessionId);
              if (snapshot?.sessionId != sessionId || snapshot?.id != id) snapshot = null;
            }
          } catch (_) {
            // Preferences also work when the file archive is unavailable.
          }
          return (id: id, snapshot: snapshot, ink: ink, reveal: reveal);
        });

    final current = await load(doc.id);
    final previous = doc.legacyId;
    if (previous == null || current.snapshot != null || current.ink != null || current.reveal != null) return current;
    final legacy = await load(previous);
    final snapshot = legacy.snapshot;
    if (snapshot == null) {
      final ink = legacy.ink?.trim();
      return (ink != null && ink.isNotEmpty && ink != '[]') || (legacy.reveal ?? 0) > 0 ? legacy : current;
    }
    // A model may also have used the old ID explicitly for a different
    // exercise. Require shared content or a known source of a later edit.
    final candidate = doc.copyWith(id: previous);
    if (sharedEduBoardStepCount(snapshot.parseBoardDoc(), candidate) != null) return legacy;
    final source = _boardDigest(encodeEduBoard(candidate));
    return snapshot.sourceDigest == source || snapshot.supersededDigests.contains(source) ? legacy : current;
  }

  Future<EduBoardSnapshot?> _readSnapshot(Directory root, String id, String? sessionId) async {
    if (id.trim().isEmpty) return null;
    final file = await _boardFileForId(root, id, sessionId);
    final snap = await _readBoardPayloadFile(file);
    return snap?._identity == (_nonEmptyStr(sessionId), id.trim()) ? snap : null;
  }

  /// Lists archived board snapshots sorted newest-first, optionally filtered by [subject].
  ///
  /// Reads the compact `index.json` by default (`includePayload: false`).
  /// Pass `includePayload: true` to hydrate full [rawBoardJson] and [inkJson] from disk.
  Future<List<EduBoardSnapshot>> listSnapshots({
    String? subject,
    bool includePayload = false,
  }) => _serialized((root) async {
    if (!await root.exists()) return const [];
    final entries = await _readOrRebuildIndex(root);
    final needle = subject?.trim().toLowerCase();

    final filtered = <_IndexRecord>[
      for (final entry in entries)
        if (needle == null || needle.isEmpty || (entry.snapshot.subject?.trim().toLowerCase() == needle)) entry,
    ];

    if (!includePayload) {
      return List.unmodifiable([for (final e in filtered) e.snapshot]);
    }

    final boardsDir = _boardsDir(root);
    final hydrated = <EduBoardSnapshot>[];
    for (final entry in filtered) {
      final file = _boardFileFromFileName(boardsDir, entry.fileName);
      final full = file == null ? null : await _readBoardPayloadFile(file);
      hydrated.add(full != null && full._identity == entry.snapshot._identity ? full : entry.snapshot);
    }
    return List.unmodifiable(hydrated);
  });

  /// Deletes the snapshot for [id] from both `boards/` and `index.json`.
  /// Returns true if a board file or index entry was removed.
  Future<bool> deleteSnapshot(String id, {String? sessionId}) => _queued((hostScope, sessionId, id.trim()), () async {
    final trimmed = id.trim();
    if (trimmed.isEmpty) return false;
    final removed = await _deleteSnapshot(trimmed, sessionId);
    if (removed) {
      // A first stroke can create the file during streaming, before the page
      // has an archive snapshot. Retire its pending edit in the same queue.
      final record = await EduBoardStore.loadInkRecord(trimmed, sessionId: sessionId, hostScope: hostScope);
      if (record.pending != null) {
        await EduBoardStore.saveInk(trimmed, '[]', sessionId: sessionId, hostScope: hostScope);
      }
    }
    return removed;
  });

  Future<bool> _deleteSnapshot(String trimmed, String? sessionId) => _serialized((root) async {
    if (!await root.exists()) return false;

    final file = await _boardFileForId(root, trimmed, sessionId);
    var removed = false;
    if (await file.exists()) {
      await file.delete();
      removed = true;
    }

    final entries = await _readOrRebuildIndex(root);
    final before = entries.length;
    final key = (_nonEmptyStr(sessionId), trimmed);
    entries.removeWhere((e) => e.snapshot._identity == key);
    if (entries.length != before) {
      removed = true;
      await _writeIndex(root, entries);
    }
    return removed;
  });

  /// Order the file write and preference fallback together, even if locating
  /// the archive fails before a directory lock can be acquired.
  Future<EduBoardSnapshot?> persistInk(
    EduBoardDoc doc,
    String inkJson,
    int strokeCount, {
    String? sessionId,
    required bool archived,
    EduBoardSnapshot Function()? createIfMissing,
  }) => _queued((hostScope, sessionId, doc.id.trim()), () async {
    final time = _clock().microsecondsSinceEpoch;
    try {
      final saved = await updateInk(
        doc.id,
        inkJson,
        strokeCount,
        sessionId: sessionId,
        inkCardHeights: doc.inkCardHeights,
        createIfMissing: createIfMissing,
      );
      await EduBoardStore.saveInk(doc.id, saved == null ? inkJson : '[]', sessionId: sessionId, hostScope: hostScope);
      return saved;
    } catch (_) {
      await EduBoardStore.saveInk(
        doc.id,
        inkJson,
        sessionId: sessionId,
        hostScope: hostScope,
        pending: (document: _boardDigest(encodeEduBoard(doc)), archived: archived, time: time, heights: doc.inkCardHeights),
      );
      return null;
    }
  });

  /// Saves ink and its measured world geometry in the same write.
  /// The first stroke can precede the final streaming document. Resolve
  /// [createIfMissing] under the same lock so a draft cannot replace it.
  Future<EduBoardSnapshot?> updateInk(
    String id,
    String inkJson,
    int strokeCount, {
    String? sessionId,
    Map<String, double> inkCardHeights = const {},
    EduBoardSnapshot Function()? createIfMissing,
  }) => _serialized((root) async {
    final trimmed = id.trim();
    if (trimmed.isEmpty) return null;
    _validatePayloadCaps(inkJson: inkJson);

    final existing = await _readSnapshot(root, trimmed, sessionId) ?? createIfMissing?.call();
    if (existing == null) return null;

    final updated = existing.copyWith(
      inkJson: inkJson,
      inkCardHeights: inkCardHeights,
      inkStrokeCount: strokeCount < 0 ? 0 : strokeCount,
      updatedAt: _nowIso(),
    );
    return _saveSnapshot(root, updated);
  });

  /// Atomically updates the revealed step progress for an existing board.
  /// Reject a stale [source] even when its ID and step IDs match the stored board.
  /// Return the current snapshot unchanged in that case, or null if the board is absent.
  Future<EduBoardSnapshot?> updateRevealedCount(
    String id,
    int count, {
    String? sessionId,
    EduBoardDoc? source,
  }) => _serialized((root) async {
    final trimmed = id.trim();
    if (trimmed.isEmpty) return null;

    final existing = await _readSnapshot(root, trimmed, sessionId);
    if (existing == null) return null;

    final stored = existing.parseBoardDoc();
    final limit = source == null ? stored?.steps.length : sharedEduBoardStepCount(stored, source);
    // A late reveal from before a truncation must not authorize a future append.
    if (limit == null || (source != null && count > limit)) return existing;
    // Replaying a step advances the current walkthrough, never rewinds saved progress.
    // Explicit resets without a source and document revisions keep their own limits.
    if (source != null && count < existing.revealedCount) return existing;
    final updated = existing.copyWith(
      revealedCount: count.clamp(0, limit),
      updatedAt: _nowIso(),
    );
    return _saveSnapshot(root, updated);
  });

  /// Safely migrates legacy SharedPreferences ink strokes and reveal progress
  /// for [boardId] into this file-backed archive without overwriting newer archive data.
  ///
  /// Corrupt or empty legacy ink JSON is ignored safely. Returns the migrated
  /// (or existing up-to-date) [EduBoardSnapshot], or null if nothing needed migration.
  Future<EduBoardSnapshot?> migrateLegacyInk(
    String boardId, {
    String? legacyInkJson,
    int? legacyReveal,
    String? title,
    String? subject,
    String? ledgerKey,
    String? sessionId,
    String? rawBoardJson,
    int? stepCount,
    EduBoardSurface surface = EduBoardSurface.whiteboard,
  }) => _serialized((root) async {
    final trimmed = boardId.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(boardId, 'boardId', 'Board id must not be empty.');
    }

    // Sanitize legacy ink through EduInkController so malformed JSON never crashes migration.
    String? sanitizedInk;
    var migratedStrokeCount = 0;
    if (legacyInkJson != null && legacyInkJson.trim().isNotEmpty && legacyInkJson.trim() != '[]') {
      final controller = EduInkController()..loadJson(legacyInkJson);
      if (controller.strokes.isNotEmpty) {
        final encoded = controller.encodeJson();
        if (utf8.encode(encoded).length <= maxInkJsonBytes) {
          sanitizedInk = encoded;
          migratedStrokeCount = controller.strokes.length;
        }
      }
    }
    final validReveal = legacyReveal != null && legacyReveal > 0 ? legacyReveal : null;

    if (sanitizedInk == null && validReveal == null) {
      return null;
    }

    // A nonempty unreadable payload must stay at zero so saveDocument can
    // recover it from a replay without tripping the same-length edit guard.
    int migratedCount(String raw, EduBoardDoc? parsed) {
      if (raw.trim().isNotEmpty) return parsed?.steps.length ?? 0;
      return stepCount != null && stepCount > 0 ? stepCount : 0;
    }
    final existing = await _readSnapshot(root, trimmed, sessionId);
    if (existing != null) {
      final existingHasInk =
          existing.inkStrokeCount > 0 ||
          (existing.inkJson.trim().isNotEmpty && existing.inkJson.trim() != '[]');
      final nextInkJson = (!existingHasInk && sanitizedInk != null) ? sanitizedInk : existing.inkJson;
      final nextStrokeCount = (!existingHasInk && sanitizedInk != null)
          ? migratedStrokeCount
          : existing.inkStrokeCount;
      final nextReveal = (validReveal != null && existing.revealedCount == 0)
          ? validReveal
          : existing.revealedCount;
      // A larger count than the stored board is evidence of historical retest patches.
      // The open card may contain newer steps or predate the stored document.
      final nextStepCount = existing.stepCount != 0
          ? existing.stepCount
          : migratedCount(existing.rawBoardJson, existing.parseBoardDoc());

      if (nextInkJson == existing.inkJson &&
          nextStrokeCount == existing.inkStrokeCount &&
          nextReveal == existing.revealedCount &&
          nextStepCount == existing.stepCount) {
        return existing;
      }

      final updated = existing.copyWith(
        inkJson: nextInkJson,
        inkStrokeCount: nextStrokeCount,
        revealedCount: nextReveal,
        stepCount: nextStepCount,
        updatedAt: _nowIso(),
      );
      return _saveSnapshot(root, updated);
    }

    final effectiveRawBoard = rawBoardJson ?? '';
    if (effectiveRawBoard.isNotEmpty) {
      _validatePayloadCaps(rawBoardJson: effectiveRawBoard);
    }
    final parsedDoc = EduBoardSnapshot._parseArchive(effectiveRawBoard, trimmed);
    final created = EduBoardSnapshot(
      id: trimmed,
      title: (title != null && title.trim().isNotEmpty) ? title.trim() : (parsedDoc?.title ?? '已迁移白板'),
      subject: subject ?? parsedDoc?.subject,
      ledgerKey: ledgerKey ?? parsedDoc?.ledgerKey,
      sessionId: sessionId,
      rawBoardJson: effectiveRawBoard,
      inkJson: sanitizedInk ?? '[]',
      revealedCount: validReveal ?? 0,
      surface: surface,
      stepCount: migratedCount(effectiveRawBoard, parsedDoc),
      inkStrokeCount: migratedStrokeCount,
      updatedAt: _nowIso(),
    );

    return _saveSnapshot(root, created);
  });

  // ---------------------------------------------------------------------------
  // Internal helpers
  // ---------------------------------------------------------------------------

  static String _normalizeDirKey(Directory dir) {
    var normalized = dir.absolute.uri.normalizePath().toFilePath();
    while (normalized.length > 1 &&
        (normalized.endsWith('/') || normalized.endsWith('\\'))) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }

  Future<T> _serialized<T>(Future<T> Function(Directory root) action) async {
    final root = await _rootDir();
    return _queued(_normalizeDirKey(root), () => action(root));
  }

  static Future<T> _queued<T>(Object key, Future<T> Function() action) async {
    final prev = _queues[key] ?? Future<void>.value();
    final done = Completer<void>();
    final nextTail = done.future;
    _queues[key] = nextTail;
    try {
      await prev;
      return await action();
    } finally {
      if (!done.isCompleted) done.complete();
      if (identical(_queues[key], nextTail)) {
        _queues.remove(key);
      }
    }
  }

  String _nowIso() => _clock().toUtc().toIso8601String();

  Future<void> _ensureRoot(Directory root) async {
    await root.create(recursive: true);
    await _boardsDir(root).create(recursive: true);
  }

  Directory _boardsDir(Directory root) =>
      Directory('${root.path}${Platform.pathSeparator}$boardsDirName');

  File _indexFile(Directory root) =>
      File('${root.path}${Platform.pathSeparator}$indexFileName');

  Future<File> _boardFileForId(Directory root, String id, String? sessionId) async {
    final dir = _boardsDir(root);
    final key = _storageKey(id, sessionId);
    final scoped = _boardFileFromFileName(dir, '$key.json')!;
    if (await scoped.exists()) return scoped;

    // Legacy filenames encode only the board ID. Keep using the original file
    // for its recorded owner, without allowing another session to claim it.
    final legacy = _boardFileFromFileName(dir, '${sanitizeBoardId(id)}.json')!;
    final previous = await _readBoardPayloadFile(legacy);
    return previous?._identity == (_nonEmptyStr(sessionId), id.trim()) ? legacy : scoped;
  }

  File? _boardFileFromFileName(Directory boardsDir, String fileName) {
    if (!fileName.endsWith('.json')) return null;
    final base = fileName.substring(0, fileName.length - 5);
    if (base.isEmpty || !_safeNameRe.hasMatch(base)) return null;
    final file = File('${boardsDir.path}${Platform.pathSeparator}$fileName');
    if (file.parent.path != boardsDir.path) return null;
    return file;
  }

  Future<void> _deleteBoardFileSafe(Directory boardsDir, String fileName) async {
    final file = _boardFileFromFileName(boardsDir, fileName);
    if (file == null) return;
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  void _validatePayloadCaps({String? rawBoardJson, String? inkJson}) {
    if (rawBoardJson != null && utf8.encode(rawBoardJson).length > maxRawBoardBytes) {
      throw ArgumentError('rawBoardJson exceeds maximum cap of $maxRawBoardBytes bytes.');
    }
    if (inkJson != null && utf8.encode(inkJson).length > maxInkJsonBytes) {
      throw ArgumentError('inkJson exceeds maximum cap of $maxInkJsonBytes bytes.');
    }
  }

  Future<void> _atomicWriteJson(File target, Map<String, Object?> payload) async {
    await target.parent.create(recursive: true);
    final encoded = jsonEncode(payload);
    final nonce = '${DateTime.now().microsecondsSinceEpoch}_${_writeNonce++}';
    final tmp = File('${target.path}.$nonce.tmp');
    try {
      await tmp.writeAsString(encoded, flush: true);
      await tmp.rename(target.path);
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      rethrow;
    }
  }

  Future<EduBoardSnapshot?> _readBoardPayloadFile(File file) async {
    try {
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final map = Map<String, Object?>.from(decoded);
      if (map['snapshot'] is Map) {
        return EduBoardSnapshot.fromJson(map['snapshot']);
      }
      return EduBoardSnapshot.fromJson(map);
    } catch (_) {
      return null;
    }
  }

  Future<List<_IndexRecord>> _readOrRebuildIndex(Directory root) async {
    final indexFile = _indexFile(root);
    if (await indexFile.exists()) {
      try {
        final raw = await indexFile.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is Map && decoded['entries'] is List) {
          final records = <_IndexRecord>[];
          final seenIds = <(String?, String)>{};
          var upgraded = false;
          for (final item in decoded['entries'] as List) {
            if (item is! Map) continue;
            final snap = EduBoardSnapshot.fromJson(item);
            if (snap == null || !seenIds.add(snap._identity)) continue;
            final rawName = _nonEmptyStr(item['fileName']) ?? '${sanitizeBoardId(snap.id)}.json';
            var meta = snap;
            final cached = item['visiblePreview'];
            if (cached is! Map ||
                cached['version'] != EduBoardSnapshot._previewVersion ||
                cached['revealedCount'] != snap.revealedCount) {
              // Migrate once, keeping a metadata-only entry if its board file is gone.
              upgraded = true;
              final file = _boardFileFromFileName(_boardsDir(root), rawName);
              final full = file == null ? null : await _readBoardPayloadFile(file);
              if (full != null && full._identity == snap._identity) {
                final visible = full.revealedCount > snap.revealedCount
                    ? full.copyWith(revealedCount: snap.revealedCount)
                    : full;
                meta = visible.copyWith(rawBoardJson: '', inkJson: '[]');
              }
            }
            records.add(_IndexRecord(snapshot: meta, fileName: rawName));
          }
          _sortRecordsNewestFirst(records);
          if (upgraded) await _writeIndex(root, records);
          return records;
        }
      } catch (_) {
        // Corrupt index.json: fall through and rebuild from boards/*.json.
      }
    }
    return _rebuildIndexFromDisk(root);
  }

  Future<List<_IndexRecord>> _rebuildIndexFromDisk(Directory root) async {
    final boardsDir = _boardsDir(root);
    if (!await boardsDir.exists()) return [];
    final records = <_IndexRecord>[];
    final seenIds = <(String?, String)>{};
    await for (final entity in boardsDir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.isEmpty ? '' : entity.uri.pathSegments.last;
      if (!name.endsWith('.json')) continue;
      final snap = await _readBoardPayloadFile(entity);
      if (snap == null || !seenIds.add(snap._identity)) continue;
      // Strip heavy payloads for index entries.
      final meta = snap.copyWith(rawBoardJson: '', inkJson: '[]');
      records.add(_IndexRecord(snapshot: meta, fileName: name));
    }
    _sortRecordsNewestFirst(records);
    if (records.isNotEmpty) {
      await _writeIndex(root, records);
    }
    return records;
  }

  Future<void> _upsertIndexWithEviction(Directory root, EduBoardSnapshot snapshot, String fileName) async {
    final entries = await _readOrRebuildIndex(root);
    final key = snapshot._identity;
    entries.removeWhere((e) => e.snapshot._identity == key);
    entries.insert(0, _IndexRecord(snapshot: snapshot, fileName: fileName));
    _sortRecordsNewestFirst(entries);
    final evicted = <_IndexRecord>[];
    if (entries.length > maxSnapshots) {
      evicted.addAll(entries.sublist(maxSnapshots));
      entries.removeRange(maxSnapshots, entries.length);
    }
    await _writeIndex(root, entries);
    final boardsDir = _boardsDir(root);
    for (final old in evicted) {
      await _deleteBoardFileSafe(boardsDir, old.fileName);
    }
  }

  Future<void> _writeIndex(Directory root, List<_IndexRecord> entries) async {
    await _atomicWriteJson(_indexFile(root), {
      'version': schemaVersion,
      'entries': [
        for (final entry in entries) entry.snapshot.toIndexJson(fileName: entry.fileName),
      ],
    });
  }

  void _sortRecordsNewestFirst(List<_IndexRecord> records) {
    // Capture current order for stable tie-breaking when two snapshots share the same timestamp.
    final originalOrder = <String, int>{
      for (var i = 0; i < records.length; i++) records[i].fileName: i,
    };
    records.sort((a, b) {
      final ta = a.snapshot.updatedAtDateTime;
      final tb = b.snapshot.updatedAtDateTime;
      if (ta != null && tb != null) {
        final cmp = tb.compareTo(ta);
        if (cmp != 0) return cmp;
      } else {
        final cmp = b.snapshot.updatedAt.compareTo(a.snapshot.updatedAt);
        if (cmp != 0) return cmp;
      }
      return (originalOrder[a.fileName] ?? 0).compareTo(originalOrder[b.fileName] ?? 0);
    });
  }
}

final class _IndexRecord {
  const _IndexRecord({required this.snapshot, required this.fileName});

  final EduBoardSnapshot snapshot;
  final String fileName;
}

String _boardDigest(String canonicalJson) => sha256.convert(utf8.encode(canonicalJson)).toString();

String _storageKey(String id, String? sessionId) {
  final identity = jsonEncode([_nonEmptyStr(sessionId), id.trim()]);
  return 'v2-${sha256.convert(utf8.encode(identity))}';
}

String? _nonEmptyStr(Object? v) {
  if (v is! String) return null;
  final trimmed = v.trim();
  return trimmed.isEmpty ? null : trimmed;
}

int _nonNegInt(Object? v) {
  if (v is int) return v < 0 ? 0 : v;
  if (v is num && v.isFinite) {
    final rounded = v.round();
    return rounded < 0 ? 0 : rounded;
  }
  return 0;
}

int _countValidInkStrokes(String inkJson) {
  if (inkJson.trim().isEmpty || inkJson.trim() == '[]') return 0;
  final controller = EduInkController()..loadJson(inkJson);
  return controller.strokes.length;
}

bool _stringListEquals(List<String> a, List<String> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

String? _extractFileExt(String fileName) {
  final base = fileName.trim().split(RegExp(r'[/\\]')).last;
  final dot = base.lastIndexOf('.');
  if (dot <= 0 || dot >= base.length - 1) return null;
  final ext = base.substring(dot + 1).trim();
  if (ext.isEmpty || ext.length > 6 || !RegExp(r'^[A-Za-z0-9]+$').hasMatch(ext)) return null;
  return ext.toUpperCase();
}

String _cleanBoardText(String raw) => raw
    .replaceAll(r'$$', ' ')
    .replaceAll(r'$', '')
    .replaceAll(RegExp(r'\\[a-zA-Z]+'), ' ')
    .replaceAll(RegExp(r'[{}*`#]+'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

// Apply the reveal boundary before filtering, including when the first card is a hint.
Iterable<EduBoardStep> _visibleSteps(EduBoardDoc doc, int count) =>
    doc.steps.take(count < 0 ? 0 : count).where((step) => !step.kind.isAssistedReveal && step.predict == null);

({String? summary, List<String> labs, String? source}) _visiblePreview(EduBoardDoc? doc, int count) {
  if (doc == null || count <= 0) return (summary: null, labs: const [], source: null);
  return (
    summary: summarizeEduBoardDoc(doc, revealedCount: count),
    labs: extractEduBoardLabLabels(doc, revealedCount: count),
    source: extractEduBoardSourceFile(doc, revealedCount: count),
  );
}

/// Builds a concise, human-readable 1-line summary of what [doc] explains
/// (used in whiteboard explanation records & bookshelf cards).
String? summarizeEduBoardDoc(EduBoardDoc doc, {required int revealedCount, int maxChars = 64}) {
  if (revealedCount <= 0) return null;
  final visible = _visibleSteps(doc, revealedCount);
  if (visible.isEmpty) return null;

  final stepTitles = <String>[];
  final seenTitles = <String>{};
  for (final step in visible) {
    final cleaned = _cleanBoardText(step.title);
    if (cleaned.isEmpty || cleaned == doc.title.trim()) continue;
    if (seenTitles.add(cleaned)) stepTitles.add(cleaned);
    if (stepTitles.length >= 3) break;
  }

  String candidate;
  if (stepTitles.length >= 2) {
    candidate = stepTitles.join(' → ');
  } else {
    final first = visible.first;
    final body = _cleanBoardText(first.body);
    final say = _cleanBoardText(first.say ?? '');
    final title = stepTitles.isNotEmpty ? stepTitles.first : '';
    if (title.isNotEmpty && body.isNotEmpty && !body.startsWith(title)) {
      candidate = '$title：$body';
    } else if (body.isNotEmpty) {
      candidate = body;
    } else if (say.isNotEmpty) {
      candidate = say;
    } else {
      candidate = title;
    }
  }

  candidate = candidate.trim();
  if (candidate.isEmpty) return null;
  if (candidate.length <= maxChars) return candidate;
  return '${candidate.substring(0, maxChars).trimRight()}…';
}

/// Extracts up to 3 distinct interactive lab labels embedded in [doc].
List<String> extractEduBoardLabLabels(EduBoardDoc doc, {required int revealedCount}) {
  final labels = <String>[];
  final seen = <String>{};
  for (final step in _visibleSteps(doc, revealedCount)) {
    if (step.lab case final lab?) {
      if (seen.add(lab.typeLabel)) labels.add(lab.typeLabel);
    } else if (step.uiJson != null) {
      if (seen.add('交互图表')) labels.add('交互图表');
    }
    if (labels.length >= 3) break;
  }
  return List.unmodifiable(labels);
}

/// Extracts the first linked source file name declared on a visible step of [doc].
String? extractEduBoardSourceFile(EduBoardDoc doc, {required int revealedCount}) {
  for (final step in _visibleSteps(doc, revealedCount)) {
    final file = step.sourceRef?.file.trim();
    if (file != null && file.isNotEmpty && file != '课程资料') {
      return file;
    }
  }
  return null;
}
