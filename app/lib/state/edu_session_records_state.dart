// Riverpod state & background sync bridge for rich DSH-EDU session records
// (file badges, uploaded image thumbnails + first-xx-chars excerpts, linked
// whiteboard records, and clear session descriptions).
// Kept outside lib/ui/ to satisfy test/arch/import_direction_test.dart.

import 'dart:async';
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../board/edu_board_archive.dart';
import '../board/edu_board_ink.dart' show EduBoardSurface;
import '../board/edu_board_model.dart';
import '../edu/edu_session_record.dart';
import '../edu/edu_workspace_bridge.dart' show bumpEduBoardArchive, eduBoardArchiveProvider;
import 'attachments.dart';
import 'edu_edition.dart';
import 'hosts_state.dart';

/// Shared file-backed store for EDU session preview records; overridable in tests.
final eduSessionRecordStoreProvider = Provider<EduSessionRecordStore>(
  (ref) => EduSessionRecordStore(),
);

/// Active host's rich EDU session metadata records keyed by `sessionId`.
class EduSessionRecordsController extends Notifier<Map<String, EduSessionRecord>> {
  String _hostKey = '';
  final Map<String, Uint8List> _memoryThumbnails = {};
  final Set<String> _autoArchivedBoards = {};

  static String hostKeyOf(HostRef host) => '${host.kind.name}:${host.id}';

  @override
  Map<String, EduSessionRecord> build() {
    final host = ref.watch(activeHostProvider);
    final nextKey = hostKeyOf(host);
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
      final merged = Map<String, EduSessionRecord>.of(loaded);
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
    if (sessionId.trim().isEmpty) return;
    final hostKey = _hostKey.isEmpty ? hostKeyOf(ref.read(activeHostProvider)) : _hostKey;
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
    if (primaryImage != null && primaryImage.bytes.isNotEmpty) {
      _memoryThumbnails[sessionId] = primaryImage.bytes;
    }

    final record = EduSessionRecordExtractor.fromOutgoingMessage(
      sessionId: sessionId,
      text: text,
      attachments: info,
    );
    _putInMemory(record);
    unawaited(_persistOutgoing(hostKey, record, primaryImage));
  }

  Future<void> _persistOutgoing(
    String hostKey,
    EduSessionRecord initial,
    DraftAttachment? primaryImage,
  ) async {
    try {
      final store = ref.read(eduSessionRecordStoreProvider);
      var toSave = initial;
      if (primaryImage != null && primaryImage.bytes.isNotEmpty) {
        final thumbPath = await store.saveThumbnail(
          hostKey: hostKey,
          sessionId: initial.sessionId,
          bytes: primaryImage.bytes,
          mediaType: primaryImage.mediaType,
        );
        if (thumbPath != null && toSave.image != null) {
          toSave = EduSessionRecord(
            sessionId: toSave.sessionId,
            displayTitle: toSave.displayTitle,
            description: toSave.description,
            subject: toSave.subject,
            files: toSave.files,
            image: toSave.image!.copyWith(thumbnailPath: thumbPath),
            imageCount: toSave.imageCount,
            board: toSave.board,
            updatedAt: toSave.updatedAt,
          );
        }
      }
      final saved = await store.upsert(hostKey, toSave);
      if (ref.mounted && _hostKey == hostKey) {
        _putInMemory(saved);
      }
    } catch (_) {
      // Best-effort offline persistence.
    }
  }

  /// Synchronizes [sessionId]'s sidebar preview from loaded transcript [items]
  /// and best-effort auto-archives newly completed whiteboards so explanation
  /// records stay indexed even before manually entering full-screen board view.
  void syncFromChat({
    required String sessionId,
    required List<ChatItem> items,
    String? rawTitle,
  }) {
    if (sessionId.trim().isEmpty || items.isEmpty) return;
    final hostKey = _hostKey.isEmpty ? hostKeyOf(ref.read(activeHostProvider)) : _hostKey;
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
    unawaited(_autoArchiveClosedBoards(sessionId, items));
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

  Future<void> _autoArchiveClosedBoards(String sessionId, List<ChatItem> items) async {
    final archive = ref.read(eduBoardArchiveProvider);
    for (final item in items) {
      if (item is! AssistantChatItem || item.streaming || !item.text.contains('dsh-board')) continue;
      final fallbackId = '${sessionId}_${item.id}';
      final docs = extractEduBoardsFromMessage(item.text, fallbackId: fallbackId);
      for (final doc in docs) {
        if (doc.id.startsWith('edu-sample')) continue;
        final cacheKey = '${doc.id}@${doc.steps.length}';
        if (!_autoArchivedBoards.add(cacheKey)) continue;
        try {
          final existing = await archive.loadSnapshot(doc.id);
          if (existing != null && existing.stepCount >= doc.steps.length && existing.rawBoardJson.isNotEmpty) {
            continue;
          }
          final rawJson = _extractRawBoardJson(item.text) ?? '';
          if (rawJson.isEmpty) continue;
          final snap = EduBoardSnapshot.fromDoc(
            doc,
            rawBoardJson: rawJson,
            sessionId: sessionId,
            inkJson: existing?.inkJson ?? '[]',
            inkStrokeCount: existing?.inkStrokeCount,
            revealedCount: existing != null && existing.revealedCount > 0 ? existing.revealedCount : null,
            surface: existing?.surface ?? EduBoardSurface.whiteboard,
          );
          await archive.saveSnapshot(snap);
          if (ref.mounted) bumpEduBoardArchive(ref);
        } catch (_) {
          // Best-effort offline archive; headless tests without path_provider safely skip.
        }
      }
    }
  }

  static final RegExp _kBoardFenceRe = RegExp(
    r'^[ \t]*(`{3,}|~{3,})[ \t]*dsh-board(?:-stream)?[ \t]*\r?\n([\s\S]*?)^[ \t]*\1[ \t]*(?:\r?\n|$)',
    multiLine: true,
  );

  static String? _extractRawBoardJson(String text) {
    String? last;
    for (final m in _kBoardFenceRe.allMatches(text)) {
      final body = m.group(2)?.trim();
      if (body != null && body.isNotEmpty) last = body;
    }
    return last;
  }
}

final eduSessionRecordsProvider =
    NotifierProvider<EduSessionRecordsController, Map<String, EduSessionRecord>>(
      EduSessionRecordsController.new,
    );

/// Resolves the best available EDU sidebar preview record for [summary],
/// joining persisted [stored], linked archived [latestBoard], and cold fallback parsing.
EduSessionRecord? resolveEduSessionPreview({
  required SessionSummary summary,
  EduSessionRecord? stored,
  EduBoardSnapshot? latestBoard,
}) {
  final fallback = EduSessionRecordExtractor.fallbackFromSessionSummary(
    summary,
    latestBoard: latestBoard,
  );
  if (stored == null) return fallback;
  if (latestBoard == null) return stored;

  final boardBadge = EduSessionBoardBadge(
    boardId: latestBoard.id,
    title: latestBoard.title,
    subject: latestBoard.subject,
    stepCount: latestBoard.stepCount,
    inkCount: latestBoard.inkStrokeCount,
    summary: stored.board?.boardId == latestBoard.id ? stored.board?.summary : null,
  );
  final boardOverlay = EduSessionRecord(
    sessionId: summary.sessionId,
    subject: latestBoard.subject,
    board: boardBadge,
    updatedAt: latestBoard.updatedAt,
  );
  final merged = stored.mergeWith(boardOverlay);
  return fallback == null ? merged : fallback.mergeWith(merged);
}
