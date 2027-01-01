import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_patch.dart';
import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/board/edu_board_stream.dart';
import 'package:dsh_app/edu/edu_session_record.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart' show eduBoardArchiveProvider, eduBoardArchiveRevisionProvider, eduBoardSnapshotsProvider, eduBoardSupportDirectoryProvider;
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/edu_session_records_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/session_attention_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/shell/drawer/drawer_list.dart';
import 'package:dsh_app/ui/shell/drawer/session_tile.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart' show tinyPng;
import '../shell/golden_harness.dart';
import 'support.dart';

/// Minimal valid 1x1 PNG image bytes for real thumbnail decoding in tests.
final Uint8List _kTinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2d8AAAAASUVORK5CYII=',
);

const _kBoardReply = r'''
我们来用白板把这道题一步步拆开讲清楚：
```dsh-board
{
  "id": "board-int-1",
  "title": "分部积分与定积分技巧",
  "subject": "高数",
  "columns": [
    {
      "id": "c1",
      "title": "推导",
      "steps": [
        {
          "id": "s1",
          "kind": "problem",
          "title": "识别分部积分结构",
          "body": "设 $I=\\int_0^1 x e^x\\,dx$，令 $u=x, dv=e^x dx$。"
        },
        {
          "id": "s2",
          "kind": "result",
          "title": "代入上下限求值",
          "body": "计算得 $I = [xe^x]_0^1 - \\int_0^1 e^x dx = 1$。"
        }
      ]
    }
  ]
}
```
''';

class _FixedEduRecords extends EduSessionRecordsController {
  _FixedEduRecords(this._initial, {this.thumbs = const {}});

  final Map<String, EduSessionRecord> _initial;
  final Map<String, Uint8List> thumbs;

  @override
  Map<String, EduSessionRecord> build() => _initial;

  @override
  Uint8List? memoryThumbnailOf(String sessionId) => thumbs[sessionId];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EduSessionRecordExtractor & EduSessionRecordStore', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('edu_session_records_');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('extracts file badges, image first-xx-chars excerpt, and clear session description', () {
      final fileRec = EduSessionRecordExtractor.fromOutgoingMessage(
        sessionId: 's-file',
        text: '【白板分步精讲】科目：高数\n资料：《高数期末模拟卷A.pdf》\n请讲第3题的极限推导',
        attachments: [
          (name: '高数期末模拟卷A.pdf', size: 120000, isImage: false, mediaType: null),
          (name: '线代补充讲义.pptx', size: 84000, isImage: false, mediaType: null),
        ],
      );
      expect(fileRec.files, hasLength(2));
      expect(fileRec.files[0].name, '高数期末模拟卷A.pdf');
      expect(fileRec.files[0].badgeLabel, 'PDF');
      expect(fileRec.files[0].kind, EduSessionAttachmentKind.pdf);
      expect(fileRec.files[1].badgeLabel, 'PPTX');
      expect(fileRec.files[1].kind, EduSessionAttachmentKind.slides);
      expect(fileRec.description, contains('高数'));
      expect(fileRec.description, contains('共 2 个文件'));

      // Bare image prompt gets upgraded with recognized problem text from transcript / board!
      final imgOut = EduSessionRecordExtractor.fromOutgoingMessage(
        sessionId: 's-img',
        text: '老师帮我看看这张图',
        attachments: [
          (name: 'IMG_20270101_1400.jpg', size: 42000, isImage: true, mediaType: 'image/jpeg'),
        ],
        thumbnailPath: '/tmp/thumb_demo.jpg',
      );
      expect(imgOut.image?.excerpt, '已上传题目图片');
      expect(imgOut.image?.thumbnailPath, '/tmp/thumb_demo.jpg');

      final synced = EduSessionRecordExtractor.fromChatItems(
        sessionId: 's-img',
        existing: imgOut,
        items: [
          UserChatItem(
            seq: 1,
            time: DateTime(2027, 1, 1, 14),
            text: '老师帮我看看这张图',
            images: const [ImageAttachment(attachmentId: 'att-1', mediaType: 'image/jpeg', name: 'IMG_001.jpg')],
            files: const [],
          ),
          const AssistantChatItem(
            id: 'a1',
            text: _kBoardReply,
            reasoning: '',
            seq: 2,
          ),
        ],
      )!;
      // Preserves cached thumbnailPath and extracts recognized problem excerpt (<= 22 chars + ellipsis).
      expect(synced.image?.thumbnailPath, '/tmp/thumb_demo.jpg');
      expect(synced.image?.attachmentId, 'att-1');
      expect(synced.image?.excerpt, isNot('已上传题目图片'));
      expect(synced.image!.excerpt!.length, lessThanOrEqualTo(EduSessionRecordExtractor.imageExcerptMaxChars + 1));
      expect(synced.board?.title, '分部积分与定积分技巧');
      expect(synced.board?.stepCount, 2);
      expect(synced.description, contains('白板 2步'));
    });

    test('editing a saved SSH destination isolates memory, thumbnails and restored previews', () async {
      SharedPreferences.setMockInitialValues({});
      const ssh = SshHostConfig(id: 'school', name: 'Lab', host: 'private.example', user: 'teacher');
      final store = EduSessionRecordStore(rootDir: () async => tempDir);
      final container = ProviderContainer(overrides: [eduSessionRecordStoreProvider.overrideWithValue(store)]);
      addTearDown(container.dispose);
      final hosts = container.read(hostsProvider.notifier);
      await hosts.saveSsh(ssh);
      container.read(activeHostProvider.notifier).select(const HostRef.ssh('school'));
      var ready = Completer<String>();
      container.listen(eduSessionRecordsProvider, (_, records) {
        final path = records['same']?.image?.thumbnailPath;
        if (!ready.isCompleted && path != null) ready.complete(path);
      });
      final controller = container.read(eduSessionRecordsProvider.notifier);
      controller.recordOutgoing(
        sessionId: 'same',
        text: 'first',
        attachments: [DraftAttachment.sniff('first.png', tinyPng)],
      );
      final original = await ready.future;
      final firstKey = container.read(eduSessionPreviewKeyProvider);
      expect(firstKey, matches(RegExp(r'^[0-9a-f]{64}$')));
      await hosts.saveSsh(ssh.copyWith(name: 'Renamed'));
      expect(container.read(eduSessionRecordsProvider)['same']!.image!.thumbnailPath, original);
      expect(controller.memoryThumbnailOf('same'), isNotNull);

      for (final other in [ssh.copyWith(host: 'second.example'), ssh.copyWith(port: 2222), ssh.copyWith(user: 'pupil')]) {
        await hosts.saveSsh(other);
        expect(container.read(eduSessionRecordsProvider), isEmpty);
        expect(controller.memoryThumbnailOf('same'), isNull);
        final key = container.read(eduSessionPreviewKeyProvider);
        expect(await store.loadAll(key), isEmpty);
        expect(container.read(eduSessionRecordsProvider), isEmpty);
        controller.recordOutgoing(sessionId: 'same', text: 'other');
        expect((await store.loadAll(key))['same']!.image, isNull);
      }
      ready = Completer<String>();
      await hosts.saveSsh(ssh);
      expect(container.read(eduSessionPreviewKeyProvider), firstKey);
      expect(await ready.future, original);
      expect((await store.loadAll(firstKey))['same']!.image!.thumbnailPath, original);
      expect(File(original).existsSync(), isTrue);
      for (final file in tempDir.listSync(recursive: true).whereType<File>()) {
        expect(file.path, isNot(contains('private.example')));
        if (file.path.endsWith('.json')) {
          expect(await file.readAsString(), isNot(contains('private.example')));
        }
      }
    });

    test('a preview cannot expose a result or overwrite a same-id whiteboard in another session', () async {
      SharedPreferences.setMockInitialValues({});
      final archive = EduBoardArchive(rootDir: () async => tempDir);
      const original = EduBoardSnapshot(
        id: 'board-int-1',
        title: '会话 A 的板',
        sessionId: 'A',
        rawBoardJson: '{}',
        inkJson: '[{"stroke":1}]',
        inkStrokeCount: 1,
        stepCount: 1,
        updatedAt: '2027-01-01T06:20:00Z',
      );
      await archive.saveSnapshot(original);
      final store = EduSessionRecordStore(rootDir: () async => tempDir);
      final container = ProviderContainer(overrides: [
        eduBoardArchiveProvider.overrideWithValue(archive),
        eduSessionRecordStoreProvider.overrideWithValue(store),
      ]);
      addTearDown(container.dispose);
      final host = container.read(eduSessionPreviewKeyProvider);
      final reply = _kBoardReply.replaceFirst('代入上下限求值', '答案 x=4');
      final controller = container.read(eduSessionRecordsProvider.notifier);
      await controller.syncFromChat(
        sessionId: 'B',
        items: [AssistantChatItem(id: 'a2', text: reply, reasoning: '', seq: 2)],
      );
      final cached = (await store.loadAll(host))['B']!;
      expect(cached.description, contains('识别分部积分结构'));
      expect(jsonEncode(cached.toJson()), isNot(contains('答案 x=4')));
      expect(await archive.loadSnapshot(original.id, sessionId: 'A'), original);
      final archived = (await archive.loadSnapshot(original.id, sessionId: 'B'))!;
      expect(archived.inkStrokeCount, 0);
      expect(archived.parseBoardDoc()!.steps.last.title, '答案 x=4');
      expect((await archive.listSnapshots()).map((s) => s.sessionId), unorderedEquals(['A', 'B']));
    });

    AssistantChatItem board(int seq, String id) => AssistantChatItem(
      seq: seq, id: 'a$seq', reasoning: '', text: _kBoardReply.replaceFirst('board-int-1', id),
    );

    const anonymous = '```dsh-board\n{"title":"First","steps":[{"body":"A"},{"body":"B"}]}\n```\n'
        '```dsh-board-stream\n{"title":"Second","steps":[{"body":"C"},{"body":"D"}]}\n```';
    const committed = AssistantChatItem(seq: 2, id: 'a2', rowKey: 'm1.0', reasoning: '', text: anonymous);
    ProviderContainer withArchive(EduBoardArchive archive) {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer(overrides: [
        eduBoardArchiveProvider.overrideWithValue(archive),
        eduSessionRecordStoreProvider.overrideWithValue(EduSessionRecordStore(rootDir: () async => tempDir)),
      ]);
      addTearDown(container.dispose);
      return container;
    }

    for (final manualFirst in [false, true]) {
      test('anonymous fences share one archive per row and fence (manual first: $manualFirst)', () async {
        final archive = EduBoardArchive(rootDir: () async => tempDir);
        final container = withArchive(archive);
        final controller = container.read(eduSessionRecordsProvider.notifier);
        const draft = AssistantChatItem(id: 'd1', rowKey: 'm1.0', reasoning: '', text: anonymous, streaming: true);
        await controller.syncFromChat(sessionId: 's1', items: const [draft]);
        String? previewId() => container.read(eduSessionRecordsProvider)['s1']?.board?.boardId;
        expect(previewId(), 's1_m1.0_2');
        expect(await archive.listSnapshots(), isEmpty);

        Future<void> deliver() => controller.syncFromChat(sessionId: 's1', items: const [committed], followCursor: 1);
        if (!manualFirst) await deliver();
        for (var index = 0; index < 2; index++) {
          final board = parseStreamingEduBoard(
            anonymous, fallbackId: 's1_m1.0', legacyFallbackId: manualFirst ? null : 's1_a2', fenceIndex: index,
          )!.doc;
          final data = await archive.loadDocumentState(board, sessionId: 's1');
          expect(data.id, board.id);
          await archive.saveDocument(EduBoardSnapshot.fromDoc(board, sessionId: 's1'));
          final ink = EduInkController()
            ..begin(Offset(10.0 + index, 0), EduBoardTool.bluePen, 1)
            ..end();
          await archive.updateInk(board.id, ink.encodeJson(), 1, sessionId: 's1');
          await archive.updateRevealedCount(board.id, index + 1, sessionId: 's1', source: board);
        }
        await deliver();
        expect(previewId(), 's1_m1.0_2');
        final rows = await archive.listSnapshots(includePayload: true);
        expect(rows.map((s) => s.id), unorderedEquals(['s1_m1.0', 's1_m1.0_2']));
        for (final row in rows) {
          final first = row.id == 's1_m1.0';
          expect(row.title, first ? 'First' : 'Second');
          expect(row.revealedCount, first ? 1 : 2);
          expect(row.decodeInkStrokes().single.points.first.dx, first ? 10 : 11);
        }
      });
    }

    test('background import keeps matching legacy files and host-scoped progress on their numbered fences', () async {
      final archive = EduBoardArchive(rootDir: () async => tempDir, hostScope: 'local');
      final container = withArchive(archive);
      final old = completedEduBoardFences(anonymous, fallbackId: 's1_a2').first;
      final ink = EduInkController()
        ..begin(const Offset(20, 0), EduBoardTool.bluePen, 1)
        ..end();
      final existing = await archive.saveSnapshot(EduBoardSnapshot.fromDoc(
        old, sessionId: 's1', inkJson: ink.encodeJson(), revealedCount: 2,
      ));
      await EduBoardStore.saveRevealedCount('s1_a2_2', 2, sessionId: 's1', hostScope: 'local');
      await EduBoardStore.saveRevealedCount('s1_a2_2', 1, sessionId: 's1', hostScope: 'remote');
      await container.read(eduSessionRecordsProvider.notifier).syncFromChat(sessionId: 's1', items: const [committed]);
      final rows = await archive.listSnapshots(includePayload: true);
      expect(rows.map((s) => s.id), unorderedEquals(['s1_a2', 's1_a2_2']));
      expect(rows.singleWhere((s) => s.id == 's1_a2'), existing);
      expect(rows.singleWhere((s) => s.id == 's1_a2_2').revealedCount, 2);
      final latest = EduSessionRecordExtractor.completedBoards('s1', committed).last;
      expect((await archive.loadDocumentState(latest, sessionId: 's1')).id, 's1_a2_2');
      expect((await archive.loadDocumentState(latest, sessionId: 'other')).id, 's1_m1.0_2');
    });

    test('matching an old fallback string does not identify an unrelated exercise or an explicit ID', () async {
      final archive = EduBoardArchive(rootDir: () async => tempDir);
      final container = withArchive(archive);
      final old = completedEduBoardFences(anonymous.replaceFirst('"A"', '"Different"'), fallbackId: 's1_a2');
      for (final doc in old) {
        await archive.saveSnapshot(EduBoardSnapshot.fromDoc(doc, sessionId: 's1', revealedCount: 2));
      }
      final reply = AssistantChatItem(
        seq: 2, id: 'a2', rowKey: 'm1.0', reasoning: '',
        text: anonymous.replaceFirst('"title":"Second"', '"id":"s1_m1.0_2","title":"Second"'),
      );
      await container.read(eduSessionRecordsProvider.notifier).syncFromChat(sessionId: 's1', items: [reply]);
      for (final doc in EduSessionRecordExtractor.completedBoards('s1', reply)) {
        final current = await archive.loadDocumentState(doc, sessionId: 's1');
        expect(current.id, doc.id);
        expect(current.snapshot!.revealedCount, 1);
      }
      expect((await archive.loadSnapshot('s1_a2', sessionId: 's1'))!.parseBoardDoc()!.steps.first.body, 'Different');
    });

    test('replaying a full archive and ordinary messages leaves all ink and progress intact', () async {
      SharedPreferences.setMockInitialValues({});
      final archive = EduBoardArchive(rootDir: () async => tempDir, maxSnapshots: 2);
      final store = EduSessionRecordStore(rootDir: () async => tempDir);
      ProviderContainer open() {
        final container = ProviderContainer(overrides: [
          eduBoardArchiveProvider.overrideWithValue(archive),
          eduSessionRecordStoreProvider.overrideWithValue(store),
        ]);
        addTearDown(container.dispose);
        return container;
      }

      final history = <ChatItem>[board(1, 'X'), board(2, 'A'), board(3, 'B')];
      for (final item in history.whereType<AssistantChatItem>()) {
        final doc = completedEduBoardFences(item.text, fallbackId: item.id).single;
        final ink = EduInkController()
          ..begin(Offset(item.seq!.toDouble(), 0), EduBoardTool.bluePen, 1)
          ..end();
        await archive.saveSnapshot(EduBoardSnapshot.fromDoc(
          doc, sessionId: 's', rawBoardJson: item.text, inkJson: ink.encodeJson(),
          revealedCount: item.seq! - 1, updatedAt: '2025-01-0${item.seq}T00:00:00Z',
        ));
      }
      Future<List<EduBoardSnapshot>> saved() => archive.listSnapshots(includePayload: true);
      final original = await saved();
      expect(original.map((s) => s.id), ['B', 'A']);
      expect(original.every((s) => s.decodeInkStrokes().isNotEmpty), isTrue);

      var container = open();
      Future<void> sync() => container.read(eduSessionRecordsProvider.notifier).syncFromChat(
        sessionId: 's', items: [...history],
      );
      history.add(UserChatItem(seq: 4, time: DateTime(2026), text: '继续', images: const [], files: const []));
      await sync();
      expect(await saved(), original);
      history.add(const AssistantChatItem(seq: 5, id: 'a5', text: '好的', reasoning: ''));
      await sync();
      await sync();
      expect(await saved(), original);
      expect(container.read(eduBoardArchiveRevisionProvider), 0);

      container = open();
      await sync();
      expect(await saved(), original);
      history.add(board(6, 'C'));
      await sync();
      await sync();
      final after = await saved();
      expect(after.map((s) => s.id), ['C', 'B']);
      expect(after.last, original.first);
      expect(container.read(eduBoardArchiveRevisionProvider), 1);

      expect(await archive.deleteSnapshot('C', sessionId: 's'), isTrue);
      await sync();
      expect(await saved(), [original.first]);
      await store.loadAll(container.read(eduSessionPreviewKeyProvider));
      container = open();
      await sync();
      expect(await saved(), [original.first]);

      final host = container.read(eduSessionPreviewKeyProvider);
      await store.removeSession(host, 's');
      container.read(eduSessionRecordsProvider.notifier).forget(host, 's');
      history.add(board(7, 'D'));
      await sync();
      expect(await saved(), [original.first]);
      expect(container.read(eduSessionRecordsProvider), isEmpty);
    });

    test('an older window during cold start cannot rewind past a deleted board', () async {
      SharedPreferences.setMockInitialValues({});
      final store = EduSessionRecordStore(rootDir: () async => tempDir);
      final archive = EduBoardArchive(rootDir: () async => tempDir);
      final container = ProviderContainer(overrides: [
        eduBoardArchiveProvider.overrideWithValue(archive),
        eduSessionRecordStoreProvider.overrideWithValue(store),
      ]);
      addTearDown(container.dispose);
      const earlier = AssistantChatItem(seq: 1, id: 'a1', text: '之前的消息', reasoning: '');
      const board = AssistantChatItem(seq: 2, id: 'a2', text: _kBoardReply, reasoning: '');
      final host = container.read(eduSessionPreviewKeyProvider);
      await store.upsert(host, EduSessionRecordExtractor.fromChatItems(sessionId: 's', items: const [earlier, board])!);
      final controller = container.read(eduSessionRecordsProvider.notifier);
      await controller.syncFromChat(sessionId: 's', items: const [earlier]);
      await controller.syncFromChat(sessionId: 's', items: const [earlier, board]);
      expect(await archive.listSnapshots(), isEmpty);
      expect((await store.loadAll(host))['s']!.lastMessageSeq, 2);

      final replacement = AssistantChatItem(
        seq: 2, id: board.id, reasoning: '', text: board.text.replaceFirst('分部积分与定积分技巧', '同一条消息的订正'),
      );
      await controller.syncFromChat(sessionId: 's', items: [earlier, replacement]);
      expect((await archive.listSnapshots()).single.title, '同一条消息的订正');
    });

    for (final followCursor in [2, null]) {
      test('a restored cursor cannot turn offline boards into live replies (followCursor=$followCursor)', () async {
        SharedPreferences.setMockInitialValues({});
        final store = EduSessionRecordStore(rootDir: () async => tempDir);
        final archive = EduBoardArchive(rootDir: () async => tempDir, maxSnapshots: 1);
        final container = ProviderContainer(overrides: [
          eduBoardArchiveProvider.overrideWithValue(archive),
          eduSessionRecordStoreProvider.overrideWithValue(store),
        ]);
        addTearDown(container.dispose);
        final host = container.read(eduSessionPreviewKeyProvider);
        final first = board(1, 'first');
        await store.upsert(host, EduSessionRecordExtractor.fromChatItems(sessionId: 's', items: [first])!);
        final ink = EduInkController()
          ..begin(const Offset(1, 2), EduBoardTool.bluePen, 1)
          ..end();
        final original = await archive.saveSnapshot(EduBoardSnapshot.fromDoc(
          completedEduBoardFences(first.text, fallbackId: first.id).single,
          sessionId: 's', rawBoardJson: first.text, inkJson: ink.encodeJson(), revealedCount: 0,
        ));

        final controller = container.read(eduSessionRecordsProvider.notifier);
        final items = [first, board(2, 'offline')];
        await controller.syncFromChat(sessionId: 's', items: items, followCursor: followCursor);
        expect(await archive.listSnapshots(includePayload: true), [original]);
        expect(container.read(eduBoardArchiveRevisionProvider), 0);
        expect((await store.loadAll(host))['s']!.lastMessageSeq, 2);

        items.add(board(3, 'live'));
        await controller.syncFromChat(sessionId: 's', items: items, followCursor: followCursor);
        expect((await archive.listSnapshots()).single.id, 'live');

        items.add(board(4, 'offline-again'));
        await controller.syncFromChat(sessionId: 's', items: items, followCursor: 4);
        expect((await archive.listSnapshots()).single.id, 'live');
        expect(container.read(eduBoardArchiveRevisionProvider), 1);
      });
    }

    test('a first live reply after an empty follow can replace the oldest board', () async {
      SharedPreferences.setMockInitialValues({});
      final archive = EduBoardArchive(rootDir: () async => tempDir, maxSnapshots: 1);
      final container = ProviderContainer(overrides: [
        eduBoardArchiveProvider.overrideWithValue(archive),
        eduSessionRecordStoreProvider.overrideWithValue(EduSessionRecordStore(rootDir: () async => tempDir)),
      ]);
      addTearDown(container.dispose);
      final controller = container.read(eduSessionRecordsProvider.notifier);
      const reply = AssistantChatItem(seq: 1, id: 'a1', text: _kBoardReply, reasoning: '');
      await controller.syncFromChat(sessionId: 'old', items: const [reply]);
      await controller.syncFromChat(sessionId: 'new', items: const [reply], followCursor: -1);
      expect((await archive.listSnapshots()).single.sessionId, 'new');
      await controller.syncFromChat(sessionId: 'old', items: const [reply]);
      expect((await archive.listSnapshots()).single.sessionId, 'new');
    });

    test('a changed fence preserves an edited board and never revives its deleted sibling', () async {
      SharedPreferences.setMockInitialValues({});
      final archive = EduBoardArchive(rootDir: () async => tempDir, maxSnapshots: 2);
      final container = ProviderContainer(overrides: [
        eduBoardArchiveProvider.overrideWithValue(archive),
        eduSessionRecordStoreProvider.overrideWithValue(EduSessionRecordStore(rootDir: () async => tempDir)),
      ]);
      addTearDown(container.dispose);
      final controller = container.read(eduSessionRecordsProvider.notifier);
      final sibling = _kBoardReply.replaceFirst('board-int-1', 'sibling');
      Future<void> sync(String title, {bool interrupted = false}) {
        final board = _kBoardReply.replaceFirst('分部积分与定积分技巧', title);
        return controller.syncFromChat(sessionId: 's', followCursor: 1, items: [
          AssistantChatItem(seq: 1, id: 'a1', reasoning: '', text: '$sibling\n$board', interrupted: interrupted),
        ]);
      }
      Future<EduBoardSnapshot> read() async => (await archive.loadSnapshot('board-int-1', sessionId: 's'))!;

      await sync('未完成', interrupted: true);
      expect(await archive.listSnapshots(), isEmpty);
      await sync('初稿');
      expect(await archive.deleteSnapshot('sibling', sessionId: 's'), isTrue);
      await sync('订正');
      final revised = await read();
      expect(revised.title, '订正');
      expect(await archive.listSnapshots(), hasLength(1));
      final edited = applyEduBoardPatches(revised.parseBoardDoc()!, const [
        EduBoardUpdateStepPatch(stepId: 's1', body: '手动修订'),
      ]).doc;
      final saved = await archive.saveDocument(
        EduBoardSnapshot.fromDoc(edited, rawBoardJson: revised.rawBoardJson, sessionId: 's'),
      );
      expect(saved, isNotNull);
      await sync('另一版本');
      expect(await read(), saved);
    });

    test('closed boards keep their own payloads, ink and progress per host and session', () async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer(overrides: [
        eduBoardSupportDirectoryProvider.overrideWithValue(() async => tempDir),
        eduSessionRecordStoreProvider.overrideWithValue(EduSessionRecordStore(rootDir: () async => tempDir)),
      ]);
      addTearDown(container.dispose);
      Future<void> sync(String text, {bool streaming = false}) =>
          container.read(eduSessionRecordsProvider.notifier).syncFromChat(
            sessionId: 'same',
            items: [AssistantChatItem(id: 'a2', text: text, reasoning: '', seq: 2, streaming: streaming)],
          );

      final local = container.read(eduBoardArchiveProvider);
      await sync(_kBoardReply, streaming: true);
      expect(await local.listSnapshots(), isEmpty);
      final second = _kBoardReply.replaceFirst('board-int-1', 'other').replaceFirst('分部积分与定积分技巧', '另一块板');
      final streamed = _kBoardReply.replaceFirst('dsh-board', 'dsh-board-stream');
      await sync('$streamed\n$second');
      expect((await local.listSnapshots()), hasLength(2));
      final first = (await local.loadSnapshot('board-int-1', sessionId: 'same'))!;
      expect(first.parseBoardDoc()!.id, 'board-int-1');
      final other = (await local.loadSnapshot('other', sessionId: 'same'))!;
      expect(other.parseBoardDoc()!.title, '另一块板');
      await local.saveSnapshot(first.copyWith(inkJson: '[{"stroke":1}]', inkStrokeCount: 1, revealedCount: 0));
      await sync(_kBoardReply.replaceFirst('分部积分与定积分技巧', '订正'));
      final revised = (await local.loadSnapshot('board-int-1', sessionId: 'same'))!;
      expect(revised.title, '订正');
      expect(revised.inkStrokeCount, 1);
      expect(revised.revealedCount, 0);

      container.read(activeHostProvider.notifier).select(const HostRef.ssh('a/b'));
      final remote = container.read(eduBoardArchiveProvider);
      expect(await remote.listSnapshots(), isEmpty);
      await sync(_kBoardReply);
      final remoteBoard = (await remote.loadSnapshot(first.id, sessionId: 'same'))!;
      expect(remoteBoard.inkStrokeCount, 0);
      expect(remoteBoard.title, first.title);
      container.read(activeHostProvider.notifier).select(const HostRef.relay('a/b'));
      expect(await container.read(eduBoardArchiveProvider).listSnapshots(), isEmpty);
      container.read(activeHostProvider.notifier).select(HostRef.local);
      expect(await container.read(eduBoardArchiveProvider).loadSnapshot(first.id, sessionId: 'same'), revised);
    });

    test('opening assisted card is not used as the image excerpt or the board summary', () {
      final reply = _kBoardReply.replaceFirst('"problem"', '"hint"').replaceFirst('识别分部积分结构', '不可见提示');
      final preview = EduSessionRecordExtractor.fromChatItems(
        sessionId: 's',
        items: [
          UserChatItem(
            seq: 1, time: DateTime(2027), text: '老师帮我看看这张图',
            images: const [ImageAttachment(attachmentId: 'img', mediaType: 'image/png')], files: const [],
          ),
          AssistantChatItem(id: 'a', text: reply, reasoning: '', seq: 2),
        ],
      )!;
      expect(jsonEncode(preview.toJson()), isNot(contains('不可见提示')));
      expect(preview.board!.summary, isNull);
    });

    test('legacy preview text and original image bytes are not restored on startup', () async {
      final store = EduSessionRecordStore(rootDir: () async => tempDir);
      final rec = EduSessionRecordExtractor.fromOutgoingMessage(sessionId: 's1', text: '答案 x=4');
      await store.upsert('local:this', rec);
      final path = await store.saveThumbnail(hostKey: 'local:this', sessionId: 's1', bytes: _kTinyPng);
      final file = tempDir.listSync().whereType<File>().single;
      final payload = jsonDecode(await file.readAsString()) as Map;
      payload['version'] = 1;
      await file.writeAsString(jsonEncode(payload));
      final restored = await EduSessionRecordStore(rootDir: () async => tempDir).loadAll('local:this');
      expect(restored, isEmpty);
      expect(File(path!).existsSync(), isFalse);
    });

    test('cleanSessionTitle & cold fallback strip raw intake boilerplate and infer file badges', () {
      final coldSession = SessionSummary(
        sessionId: 's-cold',
        updatedAt: DateTime(2027, 1, 1, 10),
        running: false,
        blank: false,
        agentAvailable: true,
        projections: const SessionProjections(1, {
          'title': '【遮答案练题】科目：概率论 资料：《概率论真题汇编.pdf》',
        }),
      );
      final fallback = EduSessionRecordExtractor.fallbackFromSessionSummary(coldSession);
      expect(fallback, isNotNull);
      expect(fallback!.files, hasLength(1));
      expect(fallback.files.first.name, '概率论真题汇编.pdf');
      expect(fallback.files.first.badgeLabel, 'PDF');
      expect(fallback.description, contains('概率论'));
      expect(fallback.description, contains('遮答案练题'));

      final cleanTitle = EduSessionRecordExtractor.cleanSessionTitle(coldSession.title, record: fallback);
      expect(cleanTitle, isNot(contains('【遮答案练题】')));
      expect(cleanTitle, contains('概率论真题汇编.pdf'));
    });

    test('strips trailing, leading, and truncated <dsh-note> whiteboard instructions from titles and descriptions', () {
      const teachingNote = '<dsh-note>\n本轮在 DSH-EDU 中。讲新概念、推导或例题时，应用会直接渲染原生互动白板。\n</dsh-note>';

      final trailingOut = EduSessionRecordExtractor.fromOutgoingMessage(
        sessionId: 's-note-tail',
        text: '请帮我讲解傅里叶变换的物理意义\n$teachingNote',
        attachments: [
          (name: 'signals_ch3.pdf', size: 64000, isImage: false, mediaType: null),
        ],
      );
      expect(trailingOut.displayTitle, 'signals_ch3');
      expect(trailingOut.description, contains('傅里叶变换'));
      expect(trailingOut.description, isNot(contains('dsh-note')));
      expect(trailingOut.description, isNot(contains('DSH-EDU')));
      expect(trailingOut.files.single.badgeLabel, 'PDF');

      final trailingTextOnly = EduSessionRecordExtractor.fromOutgoingMessage(
        sessionId: 's-note-plain',
        text: '请帮我讲解傅里叶变换的物理意义\n$teachingNote',
      );
      expect(trailingTextOnly.displayTitle, contains('傅里叶变换'));
      expect(trailingTextOnly.displayTitle, isNot(contains('dsh-note')));
      expect(trailingTextOnly.description, isNot(contains('dsh-note')));

      final leadingItems = EduSessionRecordExtractor.fromChatItems(
        sessionId: 's-note-head',
        rawTitle: '<dsh-note> 本轮在 DSH-EDU 中。讲新概念、推导或例题时，应用会直接',
        items: [
          UserChatItem(
            seq: 1,
            time: DateTime(2027, 1, 1, 15),
            text: '$teachingNote\n【白板分步精讲】科目：高数\n资料：《微积分讲义.pdf》\n求函数极值',
            images: const [ImageAttachment(attachmentId: 'img-9', mediaType: 'image/png', name: 'q9.png')],
            files: const [],
          ),
          const AssistantChatItem(
            id: 'a9',
            rowKey: 'm9.0',
            text: _kBoardReply,
            reasoning: '',
            seq: 2,
          ),
        ],
      )!;
      expect(leadingItems.subject, '高数');
      expect(leadingItems.files.single.name, '微积分讲义.pdf');
      expect(leadingItems.displayTitle, isNot(contains('dsh-note')));
      expect(leadingItems.description, contains('白板 2步'));
      expect(leadingItems.description, isNot(contains('dsh-note')));
      expect(leadingItems.image?.excerpt, isNot(contains('dsh-note')));

      final cleanedTruncated = EduSessionRecordExtractor.cleanSessionTitle(
        '求极限 <dsh-note> 本轮在 DSH-EDU 中。讲新概念',
        record: trailingOut,
      );
      expect(cleanedTruncated, '求极限');

      final cleanedAllNote = EduSessionRecordExtractor.cleanSessionTitle(
        '<dsh-note> 本轮在 DSH-EDU 中。讲新概念',
        record: leadingItems,
      );
      expect(cleanedAllNote, '分部积分与定积分技巧');
    });

    test('EduSessionRecordStore persists thumbnails & records atomically across reloads', () async {
      final store = EduSessionRecordStore(rootDir: () async => tempDir);
      final thumbPath = await store.saveThumbnail(
        hostKey: 'local:this',
        sessionId: 's1',
        bytes: _kTinyPng,
        mediaType: 'image/png',
      );
      expect(thumbPath, isNotNull);
      expect(File(thumbPath!).existsSync(), isTrue);

      final rec = EduSessionRecordExtractor.fromOutgoingMessage(
        sessionId: 's1',
        text: '请讲解这道矩阵特征值证明题',
        attachments: [(name: 'matrix.png', size: _kTinyPng.length, isImage: true, mediaType: 'image/png')],
        thumbnailPath: thumbPath,
      );
      await store.upsert('local:this', rec);

      final reloadedStore = EduSessionRecordStore(rootDir: () async => tempDir);
      final all = await reloadedStore.loadAll('local:this');
      expect(all['s1'], isNotNull);
      expect(all['s1']!.image?.thumbnailPath, thumbPath);
      expect(all['s1']!.image?.excerpt, contains('请讲解这道矩阵特征值证明题'));
    });
  });

  group('Left conversation drawer rich EDU previews', () {
    testWidgets('renders file badge + filename, image thumbnail + first-xx-chars, board pill, and clear description with zero overflow', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final sessions = [
        SessionSummary(
          sessionId: 's-file',
          updatedAt: DateTime(2027, 1, 1, 14, 20),
          running: false,
          blank: false,
          agentAvailable: true,
          projections: const SessionProjections(1, {'title': '高数期末卷第3题精讲'}),
        ),
        SessionSummary(
          sessionId: 's-img',
          updatedAt: DateTime(2027, 1, 1, 14, 10),
          running: false,
          blank: false,
          agentAvailable: true,
          projections: const SessionProjections(1, {'title': '定积分拍照识题'}),
        ),
        SessionSummary(
          sessionId: 's-board',
          updatedAt: DateTime(2027, 1, 1, 13, 50),
          running: false,
          blank: false,
          agentAvailable: true,
          projections: const SessionProjections(1, {'title': '拉格朗日中值定理'}),
        ),
      ];

      final records = <String, EduSessionRecord>{
        's-board': const EduSessionRecord(
          sessionId: 's-board',
          displayTitle: '拉格朗日中值定理几何直觉',
          board: EduSessionBoardBadge(boardId: 'b-lagrange', title: '拉格朗日中值定理几何直觉', stepCount: 3),
          updatedAt: '2027-01-01T05:50:00Z',
        ),
        's-file': EduSessionRecord(
          sessionId: 's-file',
          displayTitle: '高数期末卷第3题精讲',
          description: '高数 · 白板 4步：洛必达法则与等价无穷小替换',
          files: const [
            EduSessionFileBadge(name: '高数期末模拟卷A.pdf', kind: EduSessionAttachmentKind.pdf, ext: 'PDF'),
            EduSessionFileBadge(name: '补充习题.docx', kind: EduSessionAttachmentKind.doc, ext: 'DOCX'),
          ],
          board: const EduSessionBoardBadge(boardId: 'b-file', title: '洛必达法则', stepCount: 4),
          updatedAt: '2027-01-01T06:20:00Z',
        ),
        's-img': EduSessionRecord(
          sessionId: 's-img',
          displayTitle: '定积分拍照识题',
          description: '高数 · 分部积分求 ∫₀¹ xeˣdx 并核验结果',
          image: const EduSessionImagePreview(
            name: 'problem_photo.png',
            excerpt: '求定积分 ∫0到1 x·e^x dx 的分部…',
          ),
          imageCount: 2,
          updatedAt: '2027-01-01T06:10:00Z',
        ),
      };

      final archivedBoards = [
        EduBoardSnapshot(
          id: 'b-lagrange',
          title: '其他主机的同号归档',
          subject: '高数',
          sessionId: 's-board',
          rawBoardJson: '{}',
          stepCount: 9,
          inkStrokeCount: 5,
          updatedAt: '2027-01-01T05:50:00Z',
        ),
      ];

      for (final brightness in Brightness.values) {
        for (final width in [260.0, 280.0, 340.0]) {
          tester.view.devicePixelRatio = 2;
          tester.view.physicalSize = Size(width * 2, 760 * 2);
          tester.platformDispatcher.textScaleFactorTestValue = width == 280.0 ? 1.35 : 1.0;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

          await tester.pumpWidget(
            goldenApp(
              brightness: brightness,
              home: Scaffold(
                body: SizedBox(
                  width: width,
                  height: 760,
                  child: DrawerConversationList(
                    onOpen: (_) {},
                    onLongPress: (_) {},
                    now: DateTime(2027, 1, 1, 14, 30),
                  ),
                ),
              ),
              overrides: [
                eduEditionProvider.overrideWithValue(true),
                studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
                sessionsProvider.overrideWith(() => FakeSessions(sessions)),
                currentSessionProvider.overrideWith(() => FakeCurrentSession('s-file')),
                pendingInteractionsProvider.overrideWith(() => FixedPending(const {})),
                unreadSessionIdsProvider.overrideWithValue(const {}),
                eduSessionRecordsProvider.overrideWith(
                  () => _FixedEduRecords(records, thumbs: {'s-img': _kTinyPng}),
                ),
                eduBoardSnapshotsProvider.overrideWith((ref) async => archivedBoards),
              ],
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));
          expect(tester.takeException(), isNull, reason: 'overflow at $width ($brightness)');

          // 1. Uploaded file session displays PDF badge + filename + +1 + clear description.
          expect(find.byKey(const ValueKey('session-file-badge-s-file')), findsOneWidget);
          expect(find.text('PDF'), findsOneWidget);
          expect(find.text('高数期末模拟卷A.pdf'), findsOneWidget);
          expect(find.text('+1'), findsOneWidget);
          expect(find.byKey(const ValueKey('session-desc-s-file')), findsOneWidget);

          // 2. Uploaded image session displays real thumbnail + image count + first-xx-chars excerpt + description.
          expect(find.byKey(const ValueKey('session-thumb-s-img')), findsOneWidget);
          expect(
            find.descendant(of: find.byKey(const ValueKey('session-thumb-s-img')), matching: find.byType(Image)),
            findsOneWidget,
          );
          expect(find.byKey(const ValueKey('session-image-excerpt-s-img')), findsOneWidget);
          expect(find.text('求定积分 ∫0到1 x·e^x dx 的分部…'), findsOneWidget);
          expect(find.text('2'), findsOneWidget);

          // 3. Whiteboard-linked session displays compact whiteboard badge + clear description.
          expect(find.byKey(const ValueKey('session-board-badge-s-board')), findsOneWidget);
          expect(find.text('白板 3步'), findsOneWidget);
          expect(find.text('白板 9步'), findsNothing);
        }
      }
    });

    testWidgets('non-EDU edition preserves exact 44dp single-line SessionTile without rich chrome', (tester) async {
      SharedPreferences.setMockInitialValues({});
      usePhoneSurface(tester);
      final sessions = [
        SessionSummary(
          sessionId: 's-plain',
          updatedAt: DateTime(2027, 1, 1, 14, 0),
          running: false,
          blank: false,
          agentAvailable: true,
          projections: const SessionProjections(1, {'title': '普通对话'}),
        ),
      ];

      await tester.pumpWidget(
        goldenApp(
          brightness: Brightness.light,
          home: Scaffold(
            body: DrawerConversationList(
              onOpen: (_) {},
              onLongPress: (_) {},
              now: DateTime(2027, 1, 1, 14, 30),
            ),
          ),
          overrides: [
            eduEditionProvider.overrideWithValue(false),
            sessionsProvider.overrideWith(() => FakeSessions(sessions)),
            currentSessionProvider.overrideWith(() => FakeCurrentSession('s-plain')),
            pendingInteractionsProvider.overrideWith(() => FixedPending(const {})),
            unreadSessionIdsProvider.overrideWithValue(const {}),
          ],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final tileRect = tester.getRect(find.byType(SessionTile).first);
      expect(tileRect.height, closeTo(SessionTile.height, 0.01));
      expect(find.byKey(const ValueKey('session-file-badge-s-plain')), findsNothing);
      expect(find.byKey(const ValueKey('session-thumb-s-plain')), findsNothing);
    });
  });
}
