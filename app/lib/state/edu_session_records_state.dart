// Riverpod state & background sync bridge for rich DSH-EDU session records
// (file badges, uploaded image thumbnails + first-xx-chars excerpts, linked
// whiteboard records, and clear session descriptions).
// Kept outside lib/ui/ to satisfy test/arch/import_direction_test.dart.

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../board/edu_board_archive.dart';
import '../board/edu_board_encoding.dart';
import '../board/edu_board_model.dart';
import '../board/edu_board_stream.dart';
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

  void forget(String hostKey, String sessionId) {
    if (_hostKey != hostKey) return;
    _memoryThumbnails.remove(sessionId);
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
    }
    var disposed = false;
    ref.onDispose(() => disposed = true);
    if (ref.watch(eduEditionProvider)) {
      unawaited(_loadHost(nextKey, () => !disposed && _hostKey == nextKey));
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
    await _archiveClosedBoards(hostKey, sessionId, items);
  }

  Future<void> _archiveClosedBoards(String hostKey, String sessionId, List<ChatItem> items) async {
    final owner = ref;
    final store = owner.read(eduSessionRecordStoreProvider);
    final archive = owner.read(eduBoardArchiveProvider);
    final boards = <String, EduBoardDoc>{};
    for (final item in items.whereType<AssistantChatItem>()) {
      if (item.streaming || item.interrupted || !item.text.contains('dsh-board')) continue;
      final fallbackId = '${sessionId}_${item.id}';
      for (final doc in completedEduBoardFences(item.text, fallbackId: fallbackId)) {
        boards[doc.id] = doc;
      }
    }

    var changed = false;
    for (final doc in boards.values) {
      if (!owner.mounted || _hostKey != hostKey || store.wasDeleted(hostKey, sessionId)) return;
      if (doc.id.startsWith('edu-sample')) continue;
      try {
        // saveDocument serializes with ink/progress updates and encodes this
        // resolved doc, even when the message contains several fences.
        final saved = await archive.saveDocument(
          EduBoardSnapshot.fromDoc(doc, rawBoardJson: encodeEduBoard(doc), sessionId: sessionId),
        );
        if (saved != null) changed = true;
      } catch (_) {
        // A failed local archive must not interrupt the chat or other boards.
      }
    }
    if (changed && owner.mounted && _hostKey == hostKey) bumpEduBoardArchive(owner);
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
