// Riverpod state & background sync bridge for rich DSH-EDU session records
// (file badges, uploaded image thumbnails + first-xx-chars excerpts, linked
// whiteboard records, and clear session descriptions).
// Kept outside lib/ui/ to satisfy test/arch/import_direction_test.dart.

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../board/edu_board_archive.dart';
import '../board/edu_board_encoding.dart';
import '../board/edu_board_model.dart';
import '../edu/edu_session_record.dart';
import '../edu/edu_workspace_bridge.dart' show bumpEduBoardArchive, eduBoardArchiveProvider;
import 'attachments.dart';
import 'edu_edition.dart';
import 'edu_host_scope.dart';
import 'hosts_state.dart';

/// Shared file-backed store for EDU session preview records; overridable in tests.
final eduSessionRecordStoreProvider = Provider<EduSessionRecordStore>(
  (ref) => EduSessionRecordStore(),
);

/// Preserve existing non-SSH indexes. SSH records require the full destination.
final eduSessionPreviewKeyProvider = Provider<String>((ref) {
  final host = ref.watch(activeHostProvider);
  return host.kind == HostKind.ssh ? ref.watch(eduHostScopeProvider) : '${host.kind.name}:${host.id}';
});

/// Active host's rich EDU session metadata records keyed by `sessionId`.
class EduSessionRecordsController extends Notifier<Map<String, EduSessionRecord>> {
  String _hostKey = '';
  final Map<String, Uint8List> _memoryThumbnails = {};
  // Only the current delivery needs per-fence comparison. Older messages are
  // below the durable position stored in the host's session preview.
  final _boardHeads = <String, ({int? seq, String? id, List<String> sources, bool observed})>{};
  Future<void>? _loading;

  void forget(String hostKey, String sessionId) {
    if (_hostKey != hostKey) return;
    _memoryThumbnails.remove(sessionId);
    _boardHeads.remove(sessionId);
    if (state.containsKey(sessionId)) {
      state = Map.unmodifiable({...state}..remove(sessionId));
    }
  }

  bool _deleted(String sessionId) =>
      ref.read(eduSessionRecordStoreProvider).wasDeleted(_hostKey, sessionId);

  @override
  Map<String, EduSessionRecord> build() {
    final nextKey = ref.watch(eduSessionPreviewKeyProvider);
    if (_hostKey != nextKey) {
      _hostKey = nextKey;
      _memoryThumbnails.clear();
      _boardHeads.clear();
    }
    var disposed = false;
    ref.onDispose(() => disposed = true);
    if (ref.watch(eduEditionProvider)) {
      _loading = _loadHost(nextKey, () => !disposed && _hostKey == nextKey);
    }
    return const {};
  }

  /// Returns instant in-memory thumbnail bytes captured during this app run, if any.
  Uint8List? memoryThumbnailOf(String sessionId) => _memoryThumbnails[sessionId];

  Future<void> _loadHost(String hostKey, bool Function() isAlive) async {
    try {
      final loaded = await ref.read(eduSessionRecordStoreProvider).loadAll(hostKey);
      if (!isAlive() || loaded.isEmpty) return;
      final merged = Map<String, EduSessionRecord>.of(loaded)..removeWhere((id, _) => _deleted(id));
      for (final record in merged.values) {
        if (record.lastMessageSeq case final seq?) {
          _boardHeads[record.sessionId] = (seq: seq, id: null, sources: record.lastBoardSources, observed: false);
        }
      }
      for (final entry in state.entries) {
        final disk = merged[entry.key];
        merged[entry.key] = disk == null ? entry.value : disk.mergeWith(entry.value);
      }
      state = Map.unmodifiable(merged);
    } catch (_) {
      // Headless tests without path_provider stay purely in-memory.
    }
  }

  /// Records outgoing user text & attachments immediately on send so the left
  /// sidebar shows file badges, image thumbnails, and clear descriptions right away.
  void recordOutgoing({
    required String sessionId,
    required String text,
    List<DraftAttachment> attachments = const [],
  }) {
    if (sessionId.trim().isEmpty || _deleted(sessionId)) return;
    final hostKey = _hostKey;
    final info = <EduOutgoingAttachmentInfo>[
      for (final a in attachments)
        (name: a.name, size: a.size, isImage: a.isImage, mediaType: a.mediaType),
    ];

    DraftAttachment? primaryImage;
    for (final a in attachments) {
      if (a.isImage) {
        primaryImage = a;
        break;
      }
    }
    final record = EduSessionRecordExtractor.fromOutgoingMessage(
      sessionId: sessionId,
      text: text,
      attachments: info,
    );
    _putInMemory(record);
    unawaited(_persistRecord(hostKey, record));
    // The transcript uses its first upload as the cover, even after later images arrive.
    if (primaryImage != null && state[sessionId]?.image?.thumbnailPath == null) {
      unawaited(_cacheCover(hostKey, record, primaryImage));
    }
  }

  Future<void> _cacheCover(String hostKey, EduSessionRecord initial, DraftAttachment image) async {
    final id = initial.sessionId;
    final owner = ref;
    try {
      final store = ref.read(eduSessionRecordStoreProvider);
      final bytes = await _thumbnail(image.bytes);
      if (bytes == null || !owner.mounted || store.wasDeleted(hostKey, id)) return;
      final path = await store.saveThumbnail(
        hostKey: hostKey,
        sessionId: id,
        bytes: bytes,
        mediaType: 'image/png',
      );
      if (path == null || !owner.mounted || store.wasDeleted(hostKey, id)) return;
      final current = state[id];
      if (current == null || current.image == null) return;
      _memoryThumbnails[id] = bytes;
      final update = EduSessionRecord(
        sessionId: id,
        image: current.image!.copyWith(thumbnailPath: path),
        updatedAt: current.updatedAt,
      );
      _putInMemory(update);
      await store.upsert(hostKey, update);
    } catch (_) {
      // The Host attachment remains available if generating a local cover fails.
    }
  }

  static Future<Uint8List?> _thumbnail(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromUint8List(bytes),
      getTargetSize: (w, h) => w >= h
          ? ui.TargetImageSize(width: w.clamp(1, 192))
          : ui.TargetImageSize(height: h.clamp(1, 192)),
    );
    try {
      final frame = await codec.getNextFrame();
      try {
        final data = await frame.image.toByteData(format: ui.ImageByteFormat.png);
        return data?.buffer.asUint8List();
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  Future<void> syncFromChat({
    required String sessionId,
    required List<ChatItem> items,
    String? rawTitle,
    int? followCursor,
  }) async {
    if (sessionId.trim().isEmpty || items.isEmpty || _deleted(sessionId)) return;
    final hostKey = _hostKey;
    final existing = state[sessionId];
    final next = EduSessionRecordExtractor.fromChatItems(
      sessionId: sessionId,
      items: items,
      rawTitle: rawTitle,
      existing: existing,
    );
    if (next != null && next != existing) {
      _putInMemory(next);
      unawaited(_persistRecord(hostKey, next));
    }
    if (next != null) await _archiveClosedBoards(hostKey, next, items, followCursor);
  }

  Future<void> _archiveClosedBoards(
    String hostKey,
    EduSessionRecord next,
    List<ChatItem> items,
    int? followCursor,
  ) async {
    final sessionId = next.sessionId;
    final owner = ref;
    final store = owner.read(eduSessionRecordStoreProvider);
    final archive = owner.read(eduBoardArchiveProvider);
    bool current() => owner.mounted && _hostKey == hostKey && !store.wasDeleted(hostKey, sessionId);
    await _loading;
    if (!current()) return;

    final previous = _boardHeads[sessionId];
    final boundary = previous?.seq;
    final observed = previous?.observed == true;
    final through = next.lastMessageSeq;
    // The first preview may have been extracted before its saved position loaded.
    if (boundary != null && (through ?? -1) < boundary) return;
    void observe(String? id) {
      _boardHeads[sessionId] = (seq: through, id: id, sources: next.lastBoardSources, observed: true);
    }

    if (boundary != null && through == boundary && listEquals(previous!.sources, next.lastBoardSources)) {
      if (!observed) observe(previous.id);
      return;
    }
    final boards = <String, ({EduBoardDoc doc, bool history})>{};
    String? lastId;
    // Walk only new deliveries, newest first. A replacement may change just
    // one fence, leaving a deleted or evicted sibling in the same message.
    for (final item in items.reversed) {
      if (item is UserChatItem && boundary != null && item.seq <= boundary) break;
      if (item is! AssistantChatItem || item.streaming || item.interrupted) continue;
      final seq = item.seq;
      if (boundary != null && seq != null && seq < boundary) break;
      final same = seq != null ? seq == boundary : item.key == previous?.id;
      if (same && through != boundary) break;
      lastId ??= item.key;
      // A saved position only deduplicates history. A later follow can include
      // offline deliveries, while a changed fence on an observed row is an update.
      final history = followCursor == null || seq == null
          ? !observed
          : seq <= followCursor && !(same && observed);
      final docs = EduSessionRecordExtractor.completedBoards(sessionId, item);
      for (final doc in docs.toList().reversed) {
        if (doc.id.startsWith('edu-sample') || boards.containsKey(doc.id)) continue;
        if (same) {
          final sources = previous!.sources;
          if (sources.contains(EduSessionRecordExtractor.boardSourceDigest(doc))) continue;
          // A cursor saved before the row-key change also covers a deleted
          // anonymous sibling. Never re-import it just because its ID changed.
          if (doc.legacyId != null &&
              sources.contains(EduSessionRecordExtractor.boardSourceDigest(doc.copyWith(id: doc.legacyId)))) {
            continue;
          }
        }
        boards[doc.id] = (doc: doc, history: history);
      }
      if (same || boards.length >= archive.maxSnapshots) break;
    }
    if (through != null || lastId != null) observe(lastId);

    var changed = false;
    for (final (:doc, :history) in boards.values.take(archive.maxSnapshots).toList().reversed) {
      if (!current()) return;
      try {
        final data = doc.legacyId == null ? null : await archive.loadDocumentState(doc, sessionId: sessionId);
        if (!current()) return;
        final stored = data != null && data.id != doc.id ? doc.copyWith(id: data.id) : doc;
        final snapshot = EduBoardSnapshot.fromDoc(
          stored,
          rawBoardJson: encodeEduBoard(stored),
          sessionId: sessionId,
          inkJson: data?.ink ?? '[]',
          revealedCount: data?.reveal,
        );
        final saved = history ? await archive.importMissingDocument(snapshot) : await archive.saveDocument(snapshot);
        if (saved != null) changed = true;
      } catch (_) {
        // A failed local archive must not interrupt the chat or other boards.
      }
    }
    if (changed && current()) bumpEduBoardArchive(owner);
  }

  void _putInMemory(EduSessionRecord record) {
    final prev = state[record.sessionId];
    final merged = prev == null ? record : prev.mergeWith(record);
    if (prev == merged) return;
    state = Map.unmodifiable({...state, record.sessionId: merged});
  }

  Future<void> _persistRecord(String hostKey, EduSessionRecord record) async {
    try {
      await ref.read(eduSessionRecordStoreProvider).upsert(hostKey, record);
    } catch (_) {}
  }
}

final eduSessionRecordsProvider =
    NotifierProvider<EduSessionRecordsController, Map<String, EduSessionRecord>>(
      EduSessionRecordsController.new,
    );

// The preview is derived from the host's transcript. Its summary must not
// depend on whether a board has been opened or fully revealed.
EduSessionRecord? resolveEduSessionPreview({
  required SessionSummary summary,
  EduSessionRecord? stored,
}) => stored ?? EduSessionRecordExtractor.fallbackFromSessionSummary(summary);
