import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/edu_session_records_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/harness.dart';

/// A [DshClient] that records the calls [ChatController.send] and the queue
/// actions make, and plays back a scripted event stream.
class _FakeClient extends DshClient {
  _FakeClient() : super(DshConnection(Uri.parse('http://127.0.0.1:9')));

  final events = StreamController<DshEvent>.broadcast();
  final prompts = <({int images, List<String> receipts, String? requestId, PromptMode mode})>[];
  final imageData = <List<Map<String, Object?>>>[];
  final uploads = <String?>[];
  final queue = <(String itemId, bool remove, bool steer)>[];
  var cancels = 0;

  /// Every call in order: `upload:<name>`, `prompt:<mode>:<text>`, `cancel`,
  /// `remove:<item>`, `steer:<item>`.
  final calls = <String>[];

  /// Refuse inline images like DSH does for a text-only model (V4 Pro).
  bool textOnlyModel = false;

  bool uploadsAllowed = true;
  bool workspaceUploadsAllowed = false;
  Object? receiptError;
  Completer<FileReceipt>? imageReceiptResult;
  Completer<FileReceipt>? receiptResult;
  Object? uploadError;
  Object? promptError;
  final promptErrors = <String, Object>{};
  Completer<void>? promptWaiting;
  Object? cancelError;
  Completer<void>? cancelResult;
  Object? responseError;

  /// Holds the prompt's result until completed.
  Completer<String>? promptResult;

  @override
  bool supportsEndpoint(String endpoint) => endpoint != 'fileUploads/upload' || uploadsAllowed;

  @override
  bool get supportsWorkspaceUpload => workspaceUploadsAllowed;

  @override
  Future<WorkspaceUploadedFile> uploadWorkspaceFile(String sessionId, List<int> bytes, {required String name}) async {
    calls.add('workspace:$name');
    if (uploadError case final error?) throw error;
    return WorkspaceUploadedFile(name: name, path: './$name', bytes: bytes.length);
  }

  @override
  Stream<DshEvent> watch(String sessionId, {WatchOptions options = const WatchOptions()}) => events.stream;

  @override
  Future<String> prompt(
    String sessionId,
    String text, {
    List<PromptImage> images = const [],
    List<String> fileReceiptIds = const [],
    String? requestId,
    PromptMode mode = PromptMode.queue,
    String? timeZone,
  }) async {
    imageData.add(images.map((image) => image.toJson()).toList());
    calls.add('prompt:${mode.wire}:$text');
    prompts.add((images: images.length, receipts: [...fileReceiptIds], requestId: requestId, mode: mode));
    if (textOnlyModel && images.isNotEmpty) {
      throw const DshRemoteException(
        'session/attachment-invalid',
        'Model "deepseek-v4-pro" does not support image input.',
        {'reason': 'MODEL_DOES_NOT_SUPPORT_IMAGES'},
      );
    }
    if (promptErrors[text] ?? promptError case final e?) throw e;
    if (promptResult case final result?) {
      promptWaiting?.complete();
      return result.future;
    }
    return requestId ?? 'r';
  }

  @override
  Future<FileReceipt> uploadFile(String sessionId, List<int> bytes, {String? name}) async {
    calls.add('upload:$name');
    uploads.add(name);
    if (receiptError case final error?) throw error;
    if (name == 'cat.png' && imageReceiptResult != null) return imageReceiptResult!.future;
    if (receiptResult case final result?) return result.future;
    return FileReceipt('receipt-$name', FileAttachment(name: name, bytes: bytes.length));
  }

  @override
  Future<void> cancel(String sessionId) async {
    calls.add('cancel');
    cancels++;
    if (cancelError case final e?) throw e;
    if (cancelResult case final result?) await result.future;
  }

  @override
  Future<void> respondApproval(ApprovalRequest request, ApprovalDecision decision) async {
    if (responseError case final e?) throw e;
  }

  @override
  Future<void> answerQuestion(UserQuestionRequest request, List<QuestionAnswer> answers) async {
    if (responseError case final e?) throw e;
  }

  @override
  Future<void> updateQueue(
    String sessionId,
    String itemId, {
    String? editText,
    bool remove = false,
    bool steer = false,
  }) async {
    calls.add('${remove ? 'remove' : 'steer'}:$itemId');
    queue.add((itemId, remove, steer));
    if (gone.contains(itemId)) {
      throw const DshRemoteException('session/queue-item-not-found', 'queued item is no longer pending');
    }
  }

  /// Inbox items the agent already took (`updateQueue` answers not-found).
  final gone = <String>{};
}

void main() {
  late _FakeClient client;
  late ProviderContainer container;

  ChatController chat() => container.read(chatProvider('s1').notifier);
  ChatState state() => container.read(chatProvider('s1'));
  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 60));

  Future<void> waitForChat(bool Function(ChatState) ready) async {
    final completed = Completer<void>();
    final subscription = container.listen(chatProvider('s1'), (_, next) {
      if (!completed.isCompleted && ready(next)) completed.complete();
    }, fireImmediately: true);
    try {
      await completed.future;
    } finally {
      subscription.close();
    }
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    client = _FakeClient();
    container = ProviderContainer(
      overrides: [
        operatingSystemProvider.overrideWithValue('ios'),
        activeConnectionProvider.overrideWithValue(
          AsyncData<HostConnection?>(HostConnection(client: client, label: '本机', isLocal: true)),
        ),
      ],
    );
    // Keep the controller alive and listening for the whole test.
    container.listen(chatProvider('s1'), (_, _) {});
    // Real watch() always begins with a baseline. G54 now waits for it
    // before admitting sends; this fake must model the same contract.
    client.events.add(
      SessionSnapshotEvent.fromJson('s1', {
        'header': {'id': 's1'},
        'cursor': -1,
        'records': <Object?>[],
        'projections': {'asOfSeq': -1, 'values': <String, Object?>{}},
      }),
    );
    await container.pump();
    expect(state().controlReady, isTrue);
  });

  tearDown(() async {
    container.dispose();
    await client.events.close();
  });

  Future<void> inTestClock(WidgetTester tester) async {
    // Build the event subscription inside this test's fake clock, so the
    // normal 32ms publish timer is advanced by pump, never a wall wait.
    container.dispose();
    await client.events.close();
    client = _FakeClient();
    container = ProviderContainer(
      overrides: [
        activeConnectionProvider.overrideWithValue(
          AsyncData<HostConnection?>(HostConnection(client: client, label: '本机', isLocal: true)),
        ),
      ],
    );
    container.listen(chatProvider('s1'), (_, _) {});
    client.events.add(
      SessionSnapshotEvent.fromJson('s1', {
        'header': {'id': 's1'},
        'cursor': -1,
        'records': <Object?>[],
        'projections': {'asOfSeq': -1, 'values': <String, Object?>{}},
      }),
    );
    await tester.pump();
    expect(state().controlReady, isTrue);
  }

  final image = DraftAttachment.sniff('cat.png', tinyPng);
  final file = DraftAttachment.sniff('notes.md', Uint8List.fromList('hi'.codeUnits));

  group('images and a text-only model', () {
    test('a refused image goes again as a file, same request, with a notice', () async {
      client.textOnlyModel = true;
      final ok = await chat().send('看看这张图', attachments: [file, image]);

      expect(ok, isTrue);
      expect(client.uploads, ['notes.md', 'cat.png']);
      expect(client.prompts, hasLength(2));
      expect(client.prompts[0].images, 1);
      expect(client.prompts[1].images, 0);
      expect(client.prompts[1].receipts, ['receipt-notes.md', 'receipt-cat.png']);
      expect(client.prompts[1].requestId, client.prompts[0].requestId);
      expect(state().notice, contains('已按文件发送'));
      expect(state().error, isNull);

      chat().dismissNotice();
      expect(state().notice, isNull);
    });

    test('a model that reads images gets them inline, no notice', () async {
      expect(await chat().send('看看', attachments: [image]), isTrue);
      expect(client.prompts.single.images, 1);
      expect(client.uploads, isEmpty);
      expect(state().notice, isNull);
    });

    test('other refusals still fail the send and drop the bubble', () async {
      client.promptError = const DshRemoteException('session/agent-busy', 'busy', {'reason': 'x'});
      expect(await chat().send('你好', attachments: [image]), isFalse);
      expect(client.prompts, hasLength(1));
      expect(state().error, '发送失败：AI 正忙，稍后再试');
      expect(state().pending, isEmpty);
    });
  });

  group('Remote workspace uploads', () {
    setUp(() {
      client.uploadsAllowed = false;
      client.workspaceUploadsAllowed = true;
    });

    test('only an explicit missing receipt endpoint can fall back to a workspace path', () async {
      client.uploadsAllowed = true;
      client.receiptError = const DshRemoteException('gateway/invocation-unavailable', 'missing', {
        'endpoint': 'fileUploads/upload',
      });
      expect(await chat().send('read this', attachments: [file, image]), isTrue);
      expect(client.calls.take(2), ['upload:notes.md', 'workspace:notes.md']);
      expect(client.calls.last, contains('"./notes.md"'));
      expect(client.prompts.single.receipts, isEmpty);
      expect(client.prompts.single.images, 1);
    });

    for (final error in const [
      DshTransportException('timeout'),
      DshCarrierLostException('lost'),
      DshProtocolException('no receipt'),
      DshRemoteException('RESPONSE_TOO_LARGE', 'large'),
      DshRemoteException('METHOD_NOT_ALLOWED', 'denied'),
      DshRemoteException('gateway/invocation-unavailable', 'other', {'endpoint': 'session/prompt'}),
    ]) {
      test('no workspace retry or prompt after $error', () async {
        client.uploadsAllowed = true;
        client.receiptError = error;
        expect(await chat().send('read this', attachments: [file]), isFalse);
        expect(client.calls, ['upload:notes.md']);
        expect(state().error, isNotNull);
      });
    }

    test('files supply workspace paths, never fictitious receipt IDs', () async {
      expect(await chat().send('read this', attachments: [file]), isTrue);
      expect(client.calls.first, 'workspace:notes.md');
      expect(client.calls.last, contains('"./notes.md"'));
      expect(client.prompts.single.receipts, isEmpty);
      expect(client.uploads, isEmpty);
    });

    test('file-only prompts still name the uploaded file', () async {
      expect(await chat().send('', attachments: [file]), isTrue);
      expect(client.calls.last, contains('"./notes.md"'));
      expect(client.prompts.single.receipts, isEmpty);
    });

    test('text-only fallback keeps file paths and the same prompt ID', () async {
      client.textOnlyModel = true;
      expect(await chat().send('read these', attachments: [file, image]), isTrue);
      expect(client.calls.where((call) => call.startsWith('workspace:')), ['workspace:notes.md', 'workspace:cat.png']);
      expect(client.prompts, hasLength(2));
      expect(client.prompts.last.images, 0);
      expect(client.prompts.last.receipts, isEmpty);
      expect(client.prompts.last.requestId, client.prompts.first.requestId);
      expect(client.calls.last, contains('"./notes.md"'));
      expect(client.calls.last, contains('"./cat.png"'));
    });

    test('Host upload refusal prevents the prompt and preserves its reason', () async {
      client.uploadError = const DshRemoteException('UPLOAD_LIMIT', 'Host refused');
      expect(await chat().send('read this', attachments: [file]), isFalse);
      expect(client.prompts, isEmpty);
      expect(state().pending, isEmpty);
      expect(state().error, contains('主机拒绝了上传'));
    });
  });

  group('send modes', () {
    test('idle: a plain queue prompt, whatever was asked', () async {
      await chat().send('你好');
      expect(client.prompts.single.mode, PromptMode.queue);
      expect(client.cancels, 0);
    });

    test('running: "now" steers into the turn', () async {
      client.events.add(const SessionStatusEvent('s1', true));
      await settle();
      expect(state().running, isTrue);

      await chat().send('用 pnpm');
      expect(client.prompts.single.mode, PromptMode.steer);
      expect(state().pending.single.mode, SendMode.steer);
    });

    test('running: queue waits; interrupt stops first, then sends', () async {
      client.events.add(const SessionStatusEvent('s1', true));
      await waitForChat((next) => next.running);

      await chat().send('之后再说', mode: SendMode.queue);
      expect(client.calls, ['prompt:queue:之后再说']);

      // Only a prompt that arrives after the stopped turn has ended starts the
      // next one: while it winds down, an interjection it hands back drops the
      // wake (#1762).
      client.calls.clear();
      final sending = chat().send('停一下', mode: SendMode.interrupt, attachments: [file]);
      await waitForChat((next) => next.stopping);
      expect(client.calls, ['upload:notes.md', 'cancel']);
      expect(state().stopping, isTrue);
      client.events.add(const SessionStatusEvent('s1', false));
      expect(await sending, isTrue);
      expect(client.calls, ['upload:notes.md', 'cancel', 'prompt:queue:停一下']);
      expect(state().error, isNull);
    });

    test('interrupt: a stop that fails sends it as an interjection', () async {
      client.events.add(const SessionStatusEvent('s1', true));
      await settle();
      client.cancelError = const DshCarrierLostException('gone');
      expect(await chat().send('停一下', mode: SendMode.interrupt), isTrue);
      expect(client.calls, ['cancel', 'prompt:steer:停一下']);
      final pending = state().pending.single;
      expect(pending.requestId, client.prompts.single.requestId);
      expect(pending.mode, SendMode.steer);
      expect(state().stopping, isFalse);
      expect(state().error, '没能停下本轮，已作为插话发送');
    });

    test('interrupt: stopped but not sent goes back to the caller', () async {
      client.events.add(const SessionStatusEvent('s1', true));
      await settle();
      client.promptError = const DshRemoteException('session/agent-busy', 'busy', {'reason': 'x'});
      final sending = chat().send('停一下', mode: SendMode.interrupt);
      await settle();
      client.events.add(const SessionStatusEvent('s1', false));
      expect(await sending, isFalse);
      expect(client.calls, ['cancel', 'prompt:queue:停一下']);
      expect(state().pending, isEmpty);
      expect(state().error, '发送失败：AI 正忙，稍后再试');
    });
  });

  test('a replacement snapshot with the same row key publishes its new board body', () async {
    SessionSnapshotEvent snapshot(String title) => SessionSnapshotEvent.fromJson('s1', {
      'header': {'id': 's1'},
      'cursor': 1,
      'records': [
        {
          'type': 'event',
          'event': {
            'seq': 1,
            'time': 1792700000000,
            'type': 'assistant/message',
            'data': {
              'turn': 1,
              'step': 1,
              'message': {
                'id': 'm',
                'role': 'assistant',
                'content': [
                  {'type': 'text', 'text': '~~~dsh-board\n{"id":"b","title":"$title","steps":[{"body":"x"}]}\n~~~'},
                ],
              },
            },
          },
        },
      ],
    });

    for (final title in ['初稿', '订正']) {
      client.events.add(snapshot(title));
      await container.pump();
      expect(container.read(eduSessionRecordsProvider)['s1']?.board?.title, title);
    }
  });

  group('an overtaken send', () {
    testWidgets('a status before the new host snapshot cannot copy retained previews across hosts', (tester) async {
      await inTestClock(tester);
      final other = _FakeClient();
      addTearDown(other.events.close);
      SessionSnapshotEvent snapshot(String name) => SessionSnapshotEvent.fromJson('s1', {
        'header': {'id': 's1'},
        'cursor': 0,
        'records': [
          {
            'type': 'event',
            'event': {
              'seq': 0,
              'time': 1792700000000,
              'type': 'user/message',
              'data': {
                'id': 'u1',
                'role': 'user',
                'source': {'kind': 'user'},
                'content': [
                  {'type': 'text', 'text': name},
                  {
                    'type': 'file',
                    'attachment': {'name': '$name.pdf', 'bytes': 200},
                  },
                ],
              },
            },
          },
        ],
      });

      client.events.add(snapshot('private-A'));
      await tester.pump();
      expect(container.read(eduSessionRecordsProvider)['s1']!.files.single.name, 'private-A.pdf');
      container.read(activeHostProvider.notifier).select(const HostRef.relay('B'));
      container.updateOverrides([
        activeConnectionProvider.overrideWithValue(
          AsyncData(HostConnection(client: other, isLocal: false, kind: HostKind.relay, hostId: 'B')),
        ),
      ]);
      await tester.pump();
      expect(container.read(eduSessionRecordsProvider), isEmpty);

      expect(state().syncing, isTrue);
      expect(other.events.hasListener, isTrue);
      other.events.add(const SessionStatusEvent('s1', true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(state().controlReady, isFalse);
      expect(state().running, isTrue, reason: 'the pre-snapshot status has been published');
      final beforeSnapshot = container.read(eduSessionRecordsProvider);

      other.events.add(snapshot('current-B'));
      await tester.pump();
      expect(state().controlReady, isTrue);
      final current = container.read(eduSessionRecordsProvider)['s1']!;
      expect(current.files.map((f) => f.name), ['current-B.pdf']);
      expect(beforeSnapshot, isEmpty);
    });

    test('a late successful prompt cannot seed previews on the replacement host', () async {
      final gate = client.promptResult = Completer<String>();
      final sending = chat().send('仅属于旧主机');
      await settle();
      expect(client.prompts, hasLength(1));
      container.read(activeHostProvider.notifier).select(const HostRef.ssh('other'));
      await container.pump();
      expect(container.read(eduSessionRecordsProvider), isEmpty);
      gate.complete('r');
      expect(await sending, isTrue);
      expect(container.read(eduSessionRecordsProvider), isEmpty);
    });

    test('does not keep waiting as 插话中 after a new follow takes over', () async {
      client.events.add(const SessionStatusEvent('s1', true));
      await settle();
      final gate = Completer<String>();
      client.promptResult = gate;
      final sending = chat().send('现在停止');
      await settle();
      expect(state().pending.single.mode, SendMode.steer);

      // Back on screen or reconnected: a new follow makes this send the old
      // one's business. Its answer can never be matched to the bubble again.
      client.events.add(SessionSyncEvent(SessionFollowEpoch()));
      await settle();

      gate.completeError(const DshCarrierLostException('gone'));
      expect(await sending, isFalse);
      expect(state().pending, isEmpty);
    });

    test('a prompt the Host never took stops showing as on its way', () async {
      client.events.add(const SessionStatusEvent('s1', true));
      await settle();
      expect(await chat().send('现在停止'), isTrue);
      await settle();
      expect(state().pending.single.mode, SendMode.steer);

      // The Host's own baseline says it holds nothing and never echoed it.
      client.events.add(
        SessionSnapshotEvent.fromJson('s1', {
          'header': {'id': 's1'},
          'cursor': 3,
          'records': <Object?>[],
          'projections': {
            'asOfSeq': 3,
            'values': {
              'inbox': {'next-turn': <Object?>[], 'next-step': <Object?>[]},
            },
          },
        }),
      );
      await settle();
      final pending = state().pending.single;
      expect(pending.failed, isTrue);
      expect(pending.mode, SendMode.steer);
    });
  });

  test('approval and answer failures never show an unknown reason', () async {
    client.responseError = const DshRemoteException('x', 'boom');
    await chat().respond(
      const ApprovalRequest(eventId: 'a', sessionId: 's1', toolName: 'bash'),
      ApprovalDecision.allowOnce,
    );
    expect(state().error, '审批提交失败');
    const question = UserQuestionRequest(eventId: 'q', sessionId: 's1', questions: []);
    expect(await chat().answer(question, const []), isFalse);
    expect(state().error, '回答提交失败');
  });

  group('stopping', () {
    test('shows at once, asks once, and ends with the turn', () async {
      client.events.add(const SessionStatusEvent('s1', true));
      await settle();
      final stop = chat().cancel();
      expect(state().stopping, isTrue);
      await chat().cancel();
      await stop;
      expect(client.cancels, 1);
      client.events.add(const SessionStatusEvent('s1', false));
      await settle();
      expect(state().running, isFalse);
      expect(state().stopping, isFalse);
    });

    test('a failed stop gives the key back with short copy', () async {
      client.events.add(const SessionStatusEvent('s1', true));
      await settle();
      client.cancelError = StateError('raw');
      await chat().cancel();
      expect(state().stopping, isFalse);
      expect(state().error, '没能停下，再试一次');
    });

    testWidgets('a turn still going after ten seconds gets the key back', (tester) async {
      // Its own client and container, on the tester's fake clock. The chat
      // controller watches the selected host, which reads saved preferences.
      SharedPreferences.setMockInitialValues({});
      final client = _FakeClient();
      final container = ProviderContainer(
        overrides: [
          activeConnectionProvider.overrideWithValue(
            AsyncData(HostConnection(client: client, label: '本机', isLocal: true)),
          ),
        ],
      );
      final sub = container.listen(chatProvider('s1'), (_, _) {});
      client.events.add(
        SessionSnapshotEvent.fromJson('s1', {
          'header': {'id': 's1'},
          'cursor': -1,
          'records': <Object?>[],
          'projections': {'asOfSeq': -1, 'values': <String, Object?>{}},
        }),
      );
      client.events.add(const SessionStatusEvent('s1', true));
      await tester.pump(const Duration(milliseconds: 40));
      unawaited(container.read(chatProvider('s1').notifier).cancel());
      await tester.pump();
      expect(sub.read().stopping, isTrue);
      await tester.pump(const Duration(seconds: 10));
      expect(sub.read().stopping, isFalse);
      expect(sub.read().error, isNull);
      sub.close();
      container.dispose();
      await client.events.close();
    });
  });

  test('DSH Remote: a text-only model asks for another model, no files', () async {
    client.uploadsAllowed = false;
    client.textOnlyModel = true;
    expect(await chat().send('图片', attachments: [image]), isFalse);
    expect(client.uploads, isEmpty);
    expect(client.prompts, hasLength(1));
    expect(state().pending, isEmpty);
    expect(state().error, '模型未声明识图。请换模型，或将其输入设为「文本和图片」后再发');
  });

  test('P179 iOS same-named replacement image is a new request', () async {
    final before = DraftAttachment.sniff(
      'photo.png',
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAMAAAACCAIAAAASFvFNAAAAFUlEQVR4nGO8IyfHwMDAwMDAxAADABSqARxxpky/AAAAAElFTkSuQmCC',
      ),
    );
    final after = DraftAttachment.sniff(
      'photo.png',
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAMAAAACCAIAAAASFvFNAAAAFUlEQVR4nGMUMbrDwMDAwMDAxAADABPYASZj9RzdAAAAAElFTkSuQmCC',
      ),
    );
    expect(before.bytes, isNot(orderedEquals(after.bytes)));
    expect(before.mediaType, 'image/png');
    expect(after.mediaType, 'image/png');
    client.promptError = const DshCarrierLostException('synthetic lost response');
    expect(await chat().send('看看这张照片', attachments: [before]), isFalse);
    final firstId = client.prompts.single.requestId;
    client.promptError = null;
    expect(await chat().send('看看这张照片', attachments: [after]), isTrue);
    final observation = {
      'case': 'same_name_replacement',
      'requestIds': client.prompts.map((p) => p.requestId).toList(),
      'images': client.imageData,
    };
    // A complete synthetic-only line for the separate Node admission check.
    // ignore: avoid_print
    print('P179_RESULT ${jsonEncode(observation)}');
    expect(
      client.prompts.last.requestId,
      isNot(firstId),
      reason: 'A different selected photo must not reuse the uncertain old submission.',
    );
  });

  test('P179 iOS same selected image retains uncertain retry identity', () async {
    final image = DraftAttachment.sniff(
      'photo.png',
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAMAAAACCAIAAAASFvFNAAAAFUlEQVR4nGO8IyfHwMDAwMDAxAADABSqARxxpky/AAAAAElFTkSuQmCC',
      ),
    );
    client.promptError = const DshCarrierLostException('synthetic lost response');
    expect(await chat().send('看看这张照片', attachments: [image]), isFalse);
    final firstId = client.prompts.single.requestId;
    client.promptError = null;
    expect(await chat().send('看看这张照片', attachments: [image]), isTrue);
    expect(client.prompts.last.requestId, firstId);
  });

  group('unknown outcome', () {
    test('retry identity keeps an unchanged file selection across list copies', () async {
      final selected = [file];
      client.promptError = const DshCarrierLostException('gone');
      expect(await chat().send('分析', attachments: selected), isFalse);
      final requestId = client.prompts.single.requestId;

      client.promptError = null;
      expect(await chat().send('分析', attachments: List.of(selected)), isTrue);

      expect(client.prompts.last.requestId, requestId);
    });

    test('retry identity distinguishes replacing a file with the same name', () async {
      final original = DraftAttachment.sniff('notes.md', Uint8List.fromList('old'.codeUnits));
      final replacement = DraftAttachment.sniff('notes.md', Uint8List.fromList('new'.codeUnits));
      expect(replacement.id, isNot(original.id));
      client.promptError = const DshTransportException('gone');
      expect(await chat().send('分析', attachments: [original]), isFalse);
      final requestId = client.prompts.single.requestId;

      client.promptError = null;
      expect(await chat().send('分析', attachments: [replacement]), isTrue);

      expect(client.uploads, ['notes.md', 'notes.md']);
      expect(client.prompts.last.requestId, isNot(requestId));
    });

    test('retry identity distinguishes a newly selected image with the same name', () async {
      final original = DraftAttachment.sniff('cat.png', tinyPng);
      final replacement = DraftAttachment.sniff('cat.png', Uint8List.fromList(tinyPng));
      expect(original.isImage, isTrue);
      expect(replacement.id, isNot(original.id));
      client.promptError = const DshCarrierLostException('gone');
      expect(await chat().send('看看', attachments: [original]), isFalse);
      final requestId = client.prompts.single.requestId;

      client.promptError = null;
      expect(await chat().send('看看', attachments: [replacement]), isTrue);

      expect(client.prompts.last.images, 1);
      expect(client.prompts.last.requestId, isNot(requestId));
    });

    test('retry identity separates text lines from attachment names', () async {
      client.promptError = const DshCarrierLostException('gone');
      expect(await chat().send('分析\nnotes.md'), isFalse);
      final requestId = client.prompts.single.requestId;

      client.promptError = null;
      expect(await chat().send('分析', attachments: [file]), isTrue);

      expect(client.uploads, ['notes.md']);
      expect(client.prompts.last.requestId, isNot(requestId));
    });

    test('retry identity preserves the order of same-named selections', () async {
      final first = DraftAttachment.sniff('notes.md', Uint8List.fromList([1]));
      final second = DraftAttachment.sniff('notes.md', Uint8List.fromList([2]));
      client.promptError = const DshCarrierLostException('gone');
      expect(await chat().send('按顺序分析', attachments: [first, second]), isFalse);
      final requestId = client.prompts.single.requestId;

      client.promptError = null;
      expect(await chat().send('按顺序分析', attachments: [second, first]), isTrue);

      expect(client.prompts.last.requestId, isNot(requestId));
    });

    test('sending the same content again reuses the request id', () async {
      client.promptError = const DshCarrierLostException('gone');
      expect(await chat().send('  你好  ', attachments: [image]), isFalse);
      expect(state().pending, isEmpty);
      final requestId = client.prompts.single.requestId;
      client.promptError = null;
      expect(await chat().send('你好', attachments: [image]), isTrue);
      expect(client.prompts.last.requestId, requestId);
      // Delivered: the next message is a new one.
      expect(await chat().send('你好', attachments: [image]), isTrue);
      expect(client.prompts.last.requestId, isNot(requestId));
    });

    test('changed content gets a new request id', () async {
      client.promptError = const DshTransportException('gone');
      expect(await chat().send('原文'), isFalse);
      final requestId = client.prompts.single.requestId;
      client.promptError = null;
      expect(await chat().send('新文字'), isTrue);
      expect(client.prompts.last.requestId, isNot(requestId));
    });

    test('an echo before the failure means it got there', () async {
      client.promptResult = Completer<String>();
      final result = chat().send('已送达');
      await settle();
      final requestId = client.prompts.single.requestId;
      client.events.add(
        SessionLogEvent.fromJson({
          'seq': 1,
          'time': 1792700000000,
          'type': 'user/message',
          'data': {
            'id': 'u1',
            'role': 'user',
            'content': [
              {'type': 'text', 'text': '已送达'},
            ],
            'source': {'kind': 'user', 'rpcId': requestId},
          },
        }),
      );
      await settle();
      expect(state().pending, isEmpty);
      client.promptResult!.completeError(const DshCarrierLostException('gone'));
      expect(await result, isTrue);
      expect(state().error, isNull);
    });
  });

  group('the inbox', () {
    Map<String, Object?> msg(String id, String text, String rpcId) => {
      'id': id,
      'role': 'user',
      'content': [
        {'type': 'text', 'text': text},
      ],
      'source': {'kind': 'user', 'rpcId': rpcId},
    };

    test('a fresh snapshot keeps a claimed prompt on its way until its echo', () async {
      var seq = 0;
      void emit(String type, Map<String, Object?> data) => client.events.add(
        SessionLogEvent.fromJson({'seq': ++seq, 'time': 1792700000000 + seq, 'type': type, 'data': data}),
      );
      void splice({int removed = 0, List<Map<String, Object?>> inserted = const []}) => emit('agent/inbox/spliced', {
        'target': 'next-turn',
        'start': 0,
        'removedCount': removed,
        'inserted': inserted,
      });

      emit('turn/start', {'turn': 1});
      await settle();
      await chat().send('接着做', mode: SendMode.queue);
      final claimed = client.prompts.last.requestId!;
      splice(inserted: [msg('claimed', '接着做', claimed)]);
      splice(removed: 1);
      await settle();

      // Reconnected before the agent wrote it down: the Host's baseline has an
      // empty inbox, because the claim moved the prompt into the agent.
      client.events.add(
        SessionSnapshotEvent.fromJson('s1', {
          'header': {'id': 's1'},
          'cursor': seq,
          'records': <Object?>[],
          'projections': {
            'asOfSeq': seq,
            'values': {
              'inbox': {'next-turn': <Object?>[], 'next-step': <Object?>[]},
            },
          },
        }),
      );
      await settle();
      expect(state().pending.single.requestId, claimed);
      expect(state().pending.single.failed, isFalse, reason: 'held by the agent, not lost');
    });

    for (final terminal in ['live', 'resync', 'requeued']) {
      test('a claimed prompt settles without a user echo: $terminal', () async {
        var seq = 0;
        Map<String, Object?> event(String type, Map<String, Object?> data) => {
          'seq': ++seq,
          'time': 1792700000000 + seq,
          'type': type,
          'data': data,
        };
        void emit(String type, Map<String, Object?> data) =>
            client.events.add(SessionLogEvent.fromJson(event(type, data)));
        void splice({int removed = 0, List<Map<String, Object?>> inserted = const []}) => emit('agent/inbox/spliced', {
          'target': 'next-turn',
          'start': 0,
          'removedCount': removed,
          'inserted': inserted,
        });

        emit('turn/start', {'turn': 1});
        await settle();
        await chat().send('!pwd', mode: SendMode.queue);
        final claimed = client.prompts.last.requestId!;
        splice(inserted: [msg('claimed', '!pwd', claimed)]);
        splice(removed: 1);
        await settle();
        expect(state().pending.single.requestId, claimed, reason: 'Keep feedback while the hook is running.');

        // A replayed older ending cannot settle a later claim.
        client.events.add(
          SessionLogEvent.fromJson({
            'seq': 0,
            'time': 1792700000000,
            'type': 'turn/end',
            'data': {
              'turn': 0,
              'reason': {'kind': 'completed'},
            },
          }),
        );
        await settle();
        expect(state().pending.single.requestId, claimed);

        // Identical content is a distinct request. It may still be in flight
        // when the first prompt's plugin finishes without a user/message.
        await chat().send('!pwd', mode: SendMode.queue);
        final inFlight = client.prompts.last.requestId!;
        expect(inFlight, isNot(claimed));
        if (terminal == 'requeued') splice(inserted: [msg('returned', '!pwd', claimed)]);
        final ended = event('turn/end', {
          'turn': 1,
          'reason': {'kind': 'blocked'},
        });
        if (terminal == 'resync') {
          client.events.add(
            SessionSnapshotEvent.fromJson('s1', {
              'cursor': seq,
              'records': [
                {'type': 'event', 'event': ended},
              ],
            }, isResync: true),
          );
        } else {
          client.events.add(SessionLogEvent.fromJson(ended));
        }
        await settle();
        if (terminal == 'requeued') {
          expect(state().pending.map((p) => p.requestId), [claimed, inFlight]);
          emit('turn/start', {'turn': 2});
          splice(removed: 1);
          emit('turn/end', {
            'turn': 2,
            'reason': {'kind': 'completed'},
          });
          await settle();
        }
        expect(state().pending.map((p) => p.requestId), [inFlight]);
      });
    }

    for (final reason in ['error', 'aborted', 'interrupted']) {
      for (final terminal in ['live', 'resync', 'restored-before', 'restored-after']) {
        test('unadmitted $reason input stays recoverable: $terminal', () async {
          var seq = 0;
          Map<String, Object?> event(String type, Map<String, Object?> data) => {
            'seq': ++seq,
            'time': 1792700000000 + seq,
            'type': type,
            'data': data,
          };
          void emit(String type, Map<String, Object?> data) =>
              client.events.add(SessionLogEvent.fromJson(event(type, data)));
          void splice({int removed = 0, List<Map<String, Object?>> inserted = const []}) => emit(
            'agent/inbox/spliced',
            {'target': 'next-turn', 'start': 0, 'removedCount': removed, 'inserted': inserted},
          );

          expect(await chat().send('new input', attachments: [image, file]), isTrue);
          final requestId = client.prompts.single.requestId!;
          splice(inserted: [msg('original', 'new input', requestId)]);
          emit('turn/start', {'turn': 1});
          splice(removed: 1);
          if (terminal == 'restored-before') splice(inserted: [msg('original', 'new input', requestId)]);
          final end = event('turn/end', {
            'turn': 1,
            'reason': {'kind': reason},
          });
          if (terminal == 'resync') {
            client.events.add(
              SessionSnapshotEvent.fromJson('s1', {
                'cursor': seq,
                'records': [
                  {'type': 'event', 'event': end},
                ],
              }, isResync: true),
            );
          } else {
            client.events.add(SessionLogEvent.fromJson(end));
          }
          await settle();
          final pending = state().pending.single;
          expect(pending.requestId, requestId);
          expect(pending.text, 'new input');
          expect(pending.attachments, [image, file]);
          expect(pending.failed, terminal != 'restored-before');
          expect(state().running, isFalse);
          expect(client.prompts, hasLength(1), reason: 'Recovery never automatically resends.');
          if (terminal == 'restored-after') {
            splice(inserted: [msg('original', 'new input', requestId)]);
            await settle();
            expect(state().pending.single.failed, isFalse);
            expect(state().pending.single.inboxId, 'original');
            expect(state().pending.single.attachments, [image, file]);
          }
          if (terminal.startsWith('restored-')) {
            // Restored requests can later be consumed normally, without a
            // stale failed/claimed mark resurrecting the recovery card.
            emit('turn/start', {'turn': 2});
            splice(removed: 1);
            emit('turn/end', {
              'turn': 2,
              'reason': {'kind': 'blocked'},
            });
            await settle();
            expect(state().pending, isEmpty);
          }
        });
      }
    }

    for (final delivery in ['live', 'snapshot']) {
      for (final ending in ['running', 'error', 'completed']) {
        testWidgets('batch echoes settle all 13 local requests: $delivery/$ending', (tester) async {
          await inTestClock(tester);
          var seq = 0;
          Map<String, Object?> event(String type, Map<String, Object?> data) => {
            'seq': ++seq,
            'time': 1792700000000 + seq,
            'type': type,
            'data': data,
          };
          final start = event('turn/start', {'turn': 1});
          client.events.add(SessionLogEvent.fromJson(start));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 32));
          expect(state().running, isTrue);
          for (var i = 0; i < 13; i++) {
            expect(await chat().send('steer $i', mode: SendMode.steer), isTrue);
          }
          final ids = [for (final prompt in client.prompts) prompt.requestId!];
          expect(await chat().send('unclaimed input', mode: SendMode.steer), isTrue);
          final unclaimed = client.prompts.last.requestId!;
          final messages = [for (var i = 0; i < ids.length; i++) msg('u$i', 'steer $i', ids[i])];
          final events = [
            for (var i = 0; i < messages.length; i++)
              event('agent/inbox/spliced', {
                'target': 'next-step',
                'start': i,
                'removedCount': 0,
                'inserted': [messages[i]],
              }),
            event('agent/inbox/spliced', {
              'target': 'next-step',
              'start': 0,
              'removedCount': messages.length,
              'inserted': <Object?>[],
            }),
            for (final message in messages) event('user/message', message),
            if (ending != 'running')
              event('turn/end', {
                'turn': 1,
                'reason': {
                  'kind': ending,
                  if (ending == 'error') 'error': {'message': 'synthetic model failure', 'code': 'UNKNOWN'},
                },
              }),
          ];
          if (delivery == 'snapshot') {
            client.events.add(
              SessionSnapshotEvent.fromJson('s1', {
                'cursor': seq,
                'records': [
                  for (final entry in [start, ...events]) {'type': 'event', 'event': entry},
                ],
              }, isResync: true),
            );
          } else {
            for (final entry in events) {
              client.events.add(SessionLogEvent.fromJson(entry));
            }
          }
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 32));
          expect(state().items.whereType<UserChatItem>().map((item) => item.requestId), ids);
          expect(state().pending.map((prompt) => prompt.requestId), [unclaimed]);
          expect(state().pending.single.failed, isFalse);
          expect(state().running, ending == 'running');
          expect(client.prompts, hasLength(14), reason: 'Echo reconciliation must never resend a request.');
        });
      }
    }

    testWidgets('late inbox receipt settles an attachment retry without an optimistic duplicate', (tester) async {
      await inTestClock(tester);
      client.promptError = const DshRemoteException('RESPONSE_TOO_LARGE', 'lost prompt result');
      expect(await chat().send('read', attachments: [file]), isFalse);
      final id = client.prompts.single.requestId!;
      expect(chat().awaitingPromptOutcome(id), isTrue);
      client.promptError = null;
      client.events.add(
        SessionLogEvent.fromJson({
          'seq': 1,
          'time': 1792700000001,
          'type': 'agent/inbox/spliced',
          'data': {
            'target': 'next-turn',
            'start': 0,
            'removedCount': 0,
            'inserted': [msg('queued', 'read', id)],
          },
        }),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      expect(await chat().send('read', attachments: [file]), isTrue);
      expect(client.uploads, ['notes.md']);
      expect(client.prompts, hasLength(1));
      expect(chat().awaitingPromptOutcome(id), isFalse);
      expect(state().pending.single.inboxId, 'queued');
      expect(state().pending.single.attachments, isEmpty, reason: 'only the Host inbox row remains');
    });

    testWidgets('an echo during a file retry prevents another prompt or interrupt', (tester) async {
      await inTestClock(tester);
      client.promptError = const DshCarrierLostException('reply lost');
      expect(await chat().send('read', attachments: [file]), isFalse);
      final id = client.prompts.single.requestId!;
      client.promptError = null;
      client.events.add(const SessionStatusEvent('s1', true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      client.receiptResult = Completer<FileReceipt>();
      final retry = chat().send('read', attachments: [file], mode: SendMode.interrupt);
      await tester.pump();
      expect(client.uploads, hasLength(2));
      client.events.add(
        SessionLogEvent.fromJson({
          'seq': 1,
          'time': 1792700000001,
          'type': 'user/message',
          'data': msg('accepted', 'read', id),
        }),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      client.receiptResult!.complete(const FileReceipt('late', FileAttachment()));
      expect(await retry, isTrue);
      expect(client.cancels, 0);
      expect(client.prompts, hasLength(1));
      expect(state().pending, isEmpty);
    });

    testWidgets('an echoed file retry skips both writes; a new send is still delivered', (tester) async {
      await inTestClock(tester);
      client.promptError = const DshCarrierLostException('reply lost');
      expect(await chat().send('read', attachments: [file]), isFalse);
      final id = client.prompts.single.requestId!;
      client.promptError = null;
      client.events.add(
        SessionLogEvent.fromJson({
          'seq': 1,
          'time': 1792700000001,
          'type': 'user/message',
          'data': msg('accepted', 'read', id),
        }),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      expect(state().items.whereType<UserChatItem>().single.requestId, id);
      expect(await chat().send('read', attachments: [file]), isTrue);
      expect(client.uploads, ['notes.md']);
      expect(client.prompts, hasLength(1));
      expect(state().pending, isEmpty);

      expect(await chat().send('read', attachments: [file]), isTrue);
      expect(client.uploads, ['notes.md', 'notes.md']);
      expect(client.prompts.last.requestId, isNot(id));
    });

    testWidgets('an idempotent retry reconciles an echo received while no pending input existed', (tester) async {
      await inTestClock(tester);
      client.promptError = const DshCarrierLostException('reply lost');
      expect(await chat().send('retry accepted input'), isFalse);
      final id = client.prompts.single.requestId!;
      expect(state().pending, isEmpty);
      client.promptError = null;
      client.events.add(
        SessionLogEvent.fromJson({
          'seq': 1,
          'time': 1792700000001,
          'type': 'user/message',
          'data': msg('accepted', 'retry accepted input', id),
        }),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      expect(state().items.whereType<UserChatItem>().single.requestId, id);
      expect(await chat().send('retry accepted input'), isTrue);
      expect(client.prompts.map((prompt) => prompt.requestId), [id, id]);
      // The real Host's idempotent response does not append a second echo.
      client.events.add(const SessionStatusEvent('s1', false));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      expect(state().pending, isEmpty);
    });

    testWidgets('moving a captured prompt reconciles an echo that already removed it', (tester) async {
      await inTestClock(tester);
      var seq = 0;
      void emit(String type, Map<String, Object?> data) => client.events.add(
        SessionLogEvent.fromJson({'seq': ++seq, 'time': 1792700000000 + seq, 'type': type, 'data': data}),
      );
      emit('turn/start', {'turn': 1});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      expect(await chat().send('captured steer', mode: SendMode.steer), isTrue);
      final id = client.prompts.single.requestId!;
      final input = msg('captured', 'captured steer', id);
      emit('agent/inbox/spliced', {
        'target': 'next-step',
        'start': 0,
        'removedCount': 0,
        'inserted': [input],
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      final captured = state().pending.single;
      expect(captured.inboxId, 'captured');
      emit('agent/inbox/spliced', {'target': 'next-step', 'start': 0, 'removedCount': 1, 'inserted': <Object?>[]});
      emit('user/message', input);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      expect(state().pending, isEmpty);
      client.gone.add('captured');
      expect(await chat().sendNow(captured), isEmpty);
      expect(state().pending, isEmpty);
      expect(client.prompts, hasLength(1));
      expect(client.cancels, 0);
    });

    for (final fate in ['claimed', 'canceled', 'echoed', 'restored']) {
      test('a snapshot reconstructs an entirely missed request outcome: $fate', () async {
        await chat().send('missed during disconnect', attachments: [image, file]);
        final requestId = client.prompts.single.requestId!;
        await chat().send('newer unclaimed input');
        final newerId = client.prompts.last.requestId!;
        var seq = 0;
        Map<String, Object?> record(String type, Map<String, Object?> data) => {
          'type': 'event',
          'event': {'seq': ++seq, 'time': 1792700000000 + seq, 'type': type, 'data': data},
        };
        final records = [
          // Replayed endings older than this request must not consume it.
          record('turn/end', {
            'turn': 0,
            'reason': {'kind': 'completed'},
          }),
          record('agent/inbox/spliced', {
            'target': 'next-turn',
            'start': 0,
            'removedCount': 0,
            'inserted': [msg('missed', 'missed during disconnect', requestId)],
          }),
          record('turn/start', {'turn': 1}),
          record('agent/inbox/spliced', {
            'target': 'next-turn',
            'start': 0,
            'removedCount': 1,
            'inserted': <Object?>[],
            if (fate == 'canceled') 'outcome': 'canceled',
          }),
          if (fate == 'echoed') record('user/message', msg('missed', 'missed during disconnect', requestId)),
          if (fate == 'restored')
            record('agent/inbox/spliced', {
              'target': 'next-turn',
              'start': 0,
              'removedCount': 0,
              'inserted': [msg('missed', 'missed during disconnect', requestId)],
            }),
          record('turn/end', {
            'turn': 1,
            'reason': {'kind': 'error'},
          }),
        ];
        client.events.add(SessionSnapshotEvent.fromJson('s1', {'cursor': seq, 'records': records}, isResync: true));
        await settle();
        final pending = state().pending;
        expect(pending.last.requestId, newerId);
        expect(pending.last.failed, isFalse, reason: 'An unrelated unclaimed request is not settled by turn/end.');
        if (fate == 'canceled' || fate == 'echoed') {
          expect(pending.map((p) => p.requestId), [newerId]);
        } else {
          expect(pending.first.requestId, requestId);
          expect(pending.first.failed, fate == 'claimed');
          expect(pending.first.attachments, [image, file]);
        }
        expect(client.prompts, hasLength(2), reason: 'Snapshot recovery does not trigger a retry.');
      });
    }

    Future<PendingPrompt> failedSubmission() async {
      await chat().send('original input', attachments: [image, file]);
      final requestId = client.prompts.single.requestId!;
      final records = [
        (
          'agent/inbox/spliced',
          <String, Object?>{
            'target': 'next-turn',
            'start': 0,
            'removedCount': 0,
            'inserted': [msg('original', 'original input', requestId)],
          },
        ),
        ('turn/start', <String, Object?>{'turn': 1}),
        (
          'agent/inbox/spliced',
          <String, Object?>{'target': 'next-turn', 'start': 0, 'removedCount': 1, 'inserted': <Object?>[]},
        ),
        (
          'turn/end',
          <String, Object?>{
            'turn': 1,
            'reason': {'kind': 'error'},
          },
        ),
      ];
      for (var i = 0; i < records.length; i++) {
        client.events.add(
          SessionLogEvent.fromJson({
            'seq': i + 1,
            'time': 1792700000000 + i,
            'type': records[i].$1,
            'data': records[i].$2,
          }),
        );
      }
      await settle();
      return state().pending.single;
    }

    test('editing a failed submission preserves attachments and uses a new identity', () async {
      final failed = await failedSubmission();
      expect(await chat().retryFailed(failed, 'edited input'), isTrue);
      expect(client.calls.last, 'prompt:queue:edited input');
      expect(client.prompts.last.requestId, isNot(failed.requestId));
      expect(client.prompts.last.images, 1);
      expect(client.prompts.last.receipts, ['receipt-notes.md']);
      expect(state().pending.single.text, 'edited input');
      expect(state().pending.single.attachments, [image, file]);
      expect(state().pending.single.failed, isFalse);
    });

    test('a failed manual resend keeps the edited text and attachments', () async {
      final failed = await failedSubmission();
      client.promptError = const DshCarrierLostException('offline');
      expect(await chat().retryFailed(failed, 'edited input'), isFalse);
      expect(state().pending.single.requestId, failed.requestId);
      expect(state().pending.single.text, 'edited input');
      expect(state().pending.single.attachments, [image, file]);
      expect(state().pending.single.failed, isTrue);
      final unsettled = client.prompts.last.requestId;
      client.promptError = null;
      expect(await chat().retryFailed(state().pending.single, 'edited input'), isTrue);
      expect(client.prompts.last.requestId, unsettled, reason: 'Unknown network outcomes retain normal dedup.');
    });

    for (final receipt in ['user/message', 'agent/inbox/spliced']) {
      test('a late $receipt for an edited retry settles the original card', () async {
        final failed = await failedSubmission();
        client.promptError = const DshCarrierLostException('unknown');
        expect(await chat().retryFailed(failed, 'edited input'), isFalse);
        final attempt = client.prompts.last.requestId!;
        final card = state().pending.single;
        expect(card.requestId, failed.requestId);
        expect(chat().awaitingPromptOutcome(attempt), isTrue);
        final message = msg('edited', 'edited input', attempt);
        client.events.add(
          SessionLogEvent.fromJson({
            'seq': 5,
            'time': 1792700000005,
            'type': receipt,
            'data': receipt == 'user/message'
                ? message
                : {
                    'target': 'next-turn',
                    'start': 0,
                    'removedCount': 0,
                    'inserted': [message],
                  },
          }),
        );
        await waitForChat((next) => next.pending.every((p) => !p.failed));
        expect(await chat().retryFailed(card, 'edited input'), isFalse);
        expect(client.prompts, hasLength(2));
        expect(chat().awaitingPromptOutcome(attempt), isFalse);
        if (receipt == 'user/message') {
          expect(state().pending, isEmpty);
        } else {
          expect(state().pending.single.requestId, attempt);
          expect(state().pending.single.attachments, [image, file]);
        }
      });
    }

    for (final uploadFails in [true, false]) {
      test('restored original keeps local attachments during manual retry, uploadFails=$uploadFails', () async {
        final failed = await failedSubmission();
        client.receiptResult = Completer<FileReceipt>();
        final retry = chat().retryFailed(failed, failed.text);
        await pumpEventQueue();
        expect(client.uploads, hasLength(2));
        client.events.add(
          SessionLogEvent.fromJson({
            'seq': 5,
            'time': 1792700000005,
            'type': 'agent/inbox/spliced',
            'data': {
              'target': 'next-turn',
              'start': 0,
              'removedCount': 0,
              'inserted': [msg('restored', failed.text, failed.requestId)],
            },
          }),
        );
        await waitForChat((next) => next.pending.any((p) => p.inboxId == 'restored'));
        if (uploadFails) {
          client.receiptResult!.completeError(const DshRemoteException('UPLOAD_LIMIT', 'refused'));
        } else {
          client.receiptResult!.complete(const FileReceipt('late', FileAttachment()));
        }
        await retry;
        expect(client.prompts, hasLength(1), reason: 'The restored original already belongs to the Host.');
        final restored = state().pending.single;
        expect(restored.requestId, failed.requestId);
        expect(restored.attachments, [image, file]);
        expect(restored.inboxId, 'restored');
        expect(restored.resendable, isTrue);
        expect(restored.failed, isFalse);
      });
    }

    for (final fallback in [false, true]) {
      for (final editedAttempt in [false, true]) {
        test('late inbox during file staging keeps local bytes, fallback=$fallback, editedAttempt=$editedAttempt', () async {
          var card = await failedSubmission();
          if (editedAttempt) {
            client.promptError = const DshCarrierLostException('unknown edited retry');
            expect(await chat().retryFailed(card, 'edited input'), isFalse);
            client.promptError = null;
            card = state().pending.single;
            expect(card.retryRequestId, isNot(card.requestId));
          }
          final restoredId = client.prompts.last.requestId!;
          final sent = client.prompts.length;
          final gate = Completer<FileReceipt>();
          if (fallback) {
            client.textOnlyModel = true;
            client.imageReceiptResult = gate;
          } else {
            client.receiptResult = gate;
          }
          final retry = chat().retryFailed(card, card.text);
          await pumpEventQueue();
          expect(client.uploads.last, fallback ? 'cat.png' : 'notes.md');
          expect(client.prompts, hasLength(sent + (fallback ? 1 : 0)));
          client.events.add(
            SessionLogEvent.fromJson({
              'seq': 5,
              'time': 1792700000005,
              'type': 'agent/inbox/spliced',
              'data': {
                'target': 'next-turn',
                'start': 0,
                'removedCount': 0,
                'inserted': [msg('restored', card.text, restoredId)],
              },
            }),
          );
          await waitForChat((next) => next.pending.any((p) => p.inboxId == 'restored'));
          gate.complete(const FileReceipt('late', FileAttachment()));
          await retry;
          expect(client.prompts, hasLength(sent + (fallback ? 1 : 0)), reason: 'The Host already holds this input.');
          final restored = state().pending.single;
          expect(restored.requestId, restoredId);
          expect(restored.attachments, [image, file]);
          expect(restored.inboxId, 'restored');
          expect(restored.resendable, isTrue);
          expect(restored.failed, isFalse);
          expect(chat().awaitingPromptOutcome(restoredId), isFalse);
        });
      }
    }

    for (final edited in [false, true]) {
      for (final fate in ['claimed', 'snapshot-claimed', 'canceled', 'completed', 'error']) {
        test('image fallback respects a restored $fate request before its echo, edited=$edited', () async {
          var card = await failedSubmission();
          if (edited) {
            client.promptError = const DshCarrierLostException('unknown edited retry');
            expect(await chat().retryFailed(card, 'edited input'), isFalse);
            client.promptError = null;
            card = state().pending.single;
          }
          final restoredId = client.prompts.last.requestId!;
          final expectedCalls = client.prompts.length + 1;
          final gate = client.imageReceiptResult = Completer<FileReceipt>();
          client.textOnlyModel = true;
          final retry = chat().retryFailed(card, card.text);
          await pumpEventQueue();
          expect(client.uploads.last, 'cat.png');
          expect(client.prompts, hasLength(expectedCalls));

          var seq = 4;
          Map<String, Object?> event(String type, Map<String, Object?> data) => {
            'seq': ++seq,
            'time': 1792700000000 + seq,
            'type': type,
            'data': data,
          };
          final events = [
            event('agent/inbox/spliced', {
              'target': 'next-turn',
              'start': 0,
              'removedCount': 0,
              'inserted': [msg('restored', card.text, restoredId)],
            }),
            if (fate != 'canceled') event('turn/start', {'turn': 2}),
            event('agent/inbox/spliced', {
              'target': 'next-turn',
              'start': 0,
              'removedCount': 1,
              'inserted': <Object?>[],
              if (fate == 'canceled') 'outcome': 'canceled',
            }),
            if (fate == 'completed' || fate == 'error')
              event('turn/end', {
                'turn': 2,
                'reason': {'kind': fate},
              }),
          ];
          if (fate == 'snapshot-claimed') {
            client.events.add(
              SessionSnapshotEvent.fromJson('s1', {
                'cursor': seq,
                'records': [for (final e in events) {'type': 'event', 'event': e}],
              }, isResync: true),
            );
          } else {
            for (final e in events) {
              client.events.add(SessionLogEvent.fromJson(e));
            }
          }
          await settle();
          gate.complete(const FileReceipt('late', FileAttachment()));
          await retry;
          expect(client.prompts, hasLength(expectedCalls), reason: 'The restored request has already left the queue.');
          expect(chat().awaitingPromptOutcome(restoredId), isFalse);
          if (fate == 'canceled' || fate == 'completed') {
            expect(state().pending, isEmpty);
          } else {
            final pending = state().pending.single;
            expect(pending.requestId, restoredId);
            expect(pending.attachments, [image, file]);
            expect(pending.failed, fate == 'error');
            if (fate != 'error') {
              client.events.add(SessionLogEvent.fromJson(event('user/message', msg('echo', card.text, restoredId))));
              await waitForChat((next) => next.pending.isEmpty);
            }
          }
        });
      }
    }

    test('a replacement Host can reuse the original ID without inheriting the staged card', () async {
      final card = await failedSubmission();
      final gate = client.imageReceiptResult = Completer<FileReceipt>();
      client.textOnlyModel = true;
      final retry = chat().retryFailed(card, card.text);
      await pumpEventQueue();
      expect(client.uploads.last, 'cat.png');
      final other = _FakeClient();
      addTearDown(other.events.close);
      container.read(activeHostProvider.notifier).select(const HostRef.relay('B'));
      container.updateOverrides([
        operatingSystemProvider.overrideWithValue('ios'),
        activeConnectionProvider.overrideWithValue(
          AsyncData(HostConnection(client: other, isLocal: false, kind: HostKind.relay, hostId: 'B')),
        ),
      ]);
      await container.pump();
      other.events.add(
        SessionSnapshotEvent.fromJson('s1', {
          'header': {'id': 's1'},
          'cursor': -1,
          'records': <Object?>[],
          'projections': {'asOfSeq': -1, 'values': <String, Object?>{}},
        }),
      );
      await waitForChat((next) => next.controlReady);
      other.events.add(
        SessionLogEvent.fromJson({
          'seq': 1,
          'time': 1792700000001,
          'type': 'agent/inbox/spliced',
          'data': {
            'target': 'next-turn',
            'start': 0,
            'removedCount': 0,
            'inserted': [msg('remote', 'Host B input', card.requestId)],
          },
        }),
      );
      await waitForChat((next) => next.pending.any((p) => p.inboxId == 'remote'));
      gate.complete(const FileReceipt('late', FileAttachment()));
      expect(await retry, isFalse);
      expect(client.prompts, hasLength(2));
      expect(other.prompts, isEmpty);
      expect(state().pending.single.text, 'Host B input');
      expect(state().pending.single.attachments, isEmpty);
      expect(state().error, isNull);
    });

    for (final outcome in ['queued', 'failed claim', 'inline refusal', 'unknown response']) {
      test('restoration during prompt RPC keeps the new submission independent: $outcome', () async {
        final original = await failedSubmission();
        final result = client.promptResult = Completer<String>();
        client.promptWaiting = Completer<void>();
        final retry = chat().retryFailed(original, 'edited input');
        await client.promptWaiting!.future;
        final newId = client.prompts.last.requestId!;
        expect(newId, isNot(original.requestId));
        expect(client.prompts.last.images, 1);
        expect(client.prompts.last.receipts, ['receipt-notes.md']);

        var seq = 4;
        void emit(String type, Map<String, Object?> data) => client.events.add(
          SessionLogEvent.fromJson({'seq': ++seq, 'time': 1792700000000 + seq, 'type': type, 'data': data}),
        );
        void enqueue(int index, String inboxId, String text, String requestId) => emit('agent/inbox/spliced', {
          'target': 'next-turn',
          'start': index,
          'removedCount': 0,
          'inserted': [
            {
              ...msg(inboxId, text, requestId),
              'content': [
                {'type': 'text', 'text': text},
                {
                  'type': 'file',
                  'attachment': {'name': 'notes.md', 'bytes': 2},
                },
              ],
            },
          ],
        });
        void claim() => emit('agent/inbox/spliced', {
          'target': 'next-turn',
          'start': 0,
          'removedCount': 1,
          'inserted': <Object?>[],
        });

        // The Host restores interrupted A before appending B in the same
        // wake-up. B has already crossed the wire, but its RPC is still open.
        enqueue(0, 'original', original.text, original.requestId);
        await waitForChat((next) => next.pending.any((p) => p.inboxId == 'original'));
        client.promptResult = null;
        client.promptWaiting = null;
        if (outcome == 'inline refusal') {
          result.completeError(
            const DshRemoteException(
              'session/attachment-invalid',
              'Model "deepseek-v4-pro" does not support image input.',
              {'reason': 'MODEL_DOES_NOT_SUPPORT_IMAGES'},
            ),
          );
          await retry;
          expect(client.prompts, hasLength(2));
          expect(client.uploads, ['notes.md', 'notes.md'], reason: 'No fallback upload after A was restored.');
          expect(state().pending.single.requestId, original.requestId);
          expect(state().pending.single.attachments, [image, file]);
          return;
        }

        if (outcome == 'unknown response') {
          result.completeError(const DshTransportException('timeout'));
          expect(await retry, isFalse);
          final failed = state().pending.singleWhere((p) => p.requestId == newId);
          expect(failed.failed, isTrue);
          expect(failed.retryRequestId, newId);
          expect(failed.attachments, [image, file]);
          expect(state().pending.singleWhere((p) => p.requestId == original.requestId).inboxId, 'original');
          enqueue(1, 'edited', 'edited input', newId);
          await waitForChat((next) => next.pending.any((p) => p.inboxId == 'edited'));
          expect(state().pending, hasLength(2));
          expect(state().pending.any((p) => p.failed), isFalse);
          expect(client.prompts, hasLength(2));
          return;
        }

        enqueue(1, 'edited', 'edited input', newId);
        await waitForChat((next) => next.pending.any((p) => p.inboxId == 'edited'));
        result.complete(newId);
        expect(await retry, isTrue);
        expect(client.prompts, hasLength(2));
        if (outcome == 'queued') {
          final queued = state().pending.singleWhere((p) => p.requestId == newId);
          expect(queued.inboxId, 'edited');
          expect(queued.text, 'edited input');
          expect(queued.attachments, [image, file]);
          expect(queued.resendable, isTrue);
          expect(state().pending.singleWhere((p) => p.requestId == original.requestId).attachments, [image, file]);
          return;
        }

        emit('turn/start', {'turn': 2});
        claim();
        emit('user/message', msg('original', original.text, original.requestId));
        emit('turn/end', {
          'turn': 2,
          'reason': {'kind': 'completed'},
        });
        emit('turn/start', {'turn': 3});
        claim();
        emit('turn/end', {
          'turn': 3,
          'reason': {'kind': 'error'},
        });
        await waitForChat((next) => next.pending.isEmpty || next.pending.any((p) => p.failed));
        expect(state().pending, hasLength(1), reason: 'The unacknowledged B claim must keep its local retry card.');
        final failed = state().pending.single;
        expect(failed.requestId, newId);
        expect(failed.failed, isTrue);
        expect(failed.text, 'edited input');
        expect(failed.attachments, [image, file]);
        expect(failed.resendable, isTrue);
        expect(await chat().retryFailed(failed, failed.text), isTrue);
        expect(client.prompts.last.requestId, isNot(newId));
        expect(client.prompts.last.images, 1);
        expect(client.prompts.last.receipts, ['receipt-notes.md']);
      });
    }

    test('a restored queue item retires an open failed editor without a duplicate send', () async {
      final failed = await failedSubmission();
      client.events.add(
        SessionLogEvent.fromJson({
          'seq': 5,
          'time': 1792700000005,
          'type': 'agent/inbox/spliced',
          'data': {
            'target': 'next-turn',
            'start': 0,
            'removedCount': 0,
            'inserted': [msg('original', 'original input', failed.requestId)],
          },
        }),
      );
      await settle();
      expect(await chat().retryFailed(failed, 'edited input'), isFalse);
      expect(client.prompts, hasLength(1));
      expect(state().pending.single.failed, isFalse);
      expect(state().pending.single.attachments, [image, file]);
    });

    test('a late echo retires an open failed editor without replaying an older prompt', () async {
      final failed = await failedSubmission();
      client.events.add(
        SessionLogEvent.fromJson({
          'seq': 5,
          'time': 1792700000005,
          'type': 'user/message',
          'data': msg('original', 'original input', failed.requestId),
        }),
      );
      await settle();
      expect(await chat().retryFailed(failed, 'edited input'), isFalse);
      expect(client.prompts, hasLength(1));
      expect(state().pending, isEmpty);
    });

    test('an explicitly cancelled queue item is not a failed claim', () async {
      await chat().send('cancel this', mode: SendMode.queue);
      final requestId = client.prompts.single.requestId!;
      client.events.add(
        SessionLogEvent.fromJson({
          'seq': 1,
          'time': 1792700000001,
          'type': 'agent/inbox/spliced',
          'data': {
            'target': 'next-turn',
            'start': 0,
            'removedCount': 0,
            'inserted': [msg('cancelled', 'cancel this', requestId)],
          },
        }),
      );
      client.events.add(
        SessionLogEvent.fromJson({
          'seq': 2,
          'time': 1792700000002,
          'type': 'agent/inbox/spliced',
          'data': {
            'target': 'next-turn',
            'start': 0,
            'removedCount': 1,
            'inserted': <Object?>[],
            'outcome': 'canceled',
          },
        }),
      );
      client.events.add(
        SessionLogEvent.fromJson({
          'seq': 3,
          'time': 1792700000003,
          'type': 'turn/end',
          'data': {
            'turn': 1,
            'reason': {'kind': 'aborted'},
          },
        }),
      );
      await settle();
      expect(state().pending, isEmpty);
    });

    test('pending prompts take their slot; prompts from elsewhere show too', () async {
      client.events.add(const SessionStatusEvent('s1', true));
      await settle();
      await chat().send('之后再说', mode: SendMode.queue);
      final mine = client.prompts.single.requestId!;

      client.events.add(
        SessionLogEvent.fromJson({
          'seq': 1,
          'time': 1792700000000,
          'type': 'agent/inbox/spliced',
          'data': {
            'target': 'next-turn',
            'start': 0,
            'removedCount': 0,
            'inserted': [msg('q1', '之后再说', mine), msg('q2', '电脑上发的', 'other-device')],
          },
        }),
      );
      await settle();

      final pending = state().pending;
      expect(
        [for (final p in pending) (p.text, p.inboxId, p.slot)],
        [('之后再说', 'q1', InboxSlot.nextTurn), ('电脑上发的', 'q2', InboxSlot.nextTurn)],
      );

      expect(await chat().steerQueued(pending.first), isTrue);
      expect(await chat().withdrawQueued(pending.last), isTrue);
      expect(client.queue, [('q1', false, true), ('q2', true, false)]);
    });

    // Withdrawn elsewhere (canceled), turned into a steer (canceled, then
    // re-added to next-step) or claimed by the agent (no outcome).
    for (final outcome in ['canceled', 'steered', 'claimed']) {
      test('an inbox $outcome keeps the bubble only while it is due', () async {
        client.events.add(const SessionStatusEvent('s1', true));
        await settle();
        await chat().send('图片', attachments: [image], mode: SendMode.queue);
        final id = client.prompts.single.requestId!;
        var seq = 0;
        void splice(
          String target, {
          int removed = 0,
          List<Map<String, Object?>> inserted = const [],
          bool canceled = false,
        }) => client.events.add(
          SessionLogEvent.fromJson({
            'seq': ++seq,
            'time': 1792700000000 + seq,
            'type': 'agent/inbox/spliced',
            'data': {
              'target': target,
              'start': 0,
              'removedCount': removed,
              'inserted': inserted,
              if (canceled) 'outcome': 'canceled',
            },
          }),
        );
        splice('next-turn', inserted: [msg('q1', '图片', id)]);
        await settle();
        splice('next-turn', removed: 1, canceled: outcome != 'claimed');
        if (outcome == 'steered') {
          splice('next-step', inserted: [msg('q1', '图片', id)]);
        }
        await settle();
        if (outcome == 'canceled') {
          expect(state().pending, isEmpty);
          return;
        }
        expect(state().pending.single.attachments, [image]);
        if (outcome == 'steered') {
          expect(state().pending.single.slot, InboxSlot.nextStep);
          splice('next-step', removed: 1);
        }
        client.events.add(
          SessionLogEvent.fromJson({
            'seq': ++seq,
            'time': 1792700000000 + seq,
            'type': 'user/message',
            'data': msg('u', '图片', id),
          }),
        );
        await settle();
        expect(state().pending, isEmpty);
      });
    }

    test('nothing to act on before the Host reports the item', () async {
      await chat().send('你好');
      final p = state().pending.single;
      expect(p.inboxId, isNull);
      expect(await chat().steerQueued(p), isFalse);
      expect(await chat().withdrawQueued(p), isFalse);
      expect(client.queue, isEmpty);
    });
  });

  // DSH keeps the inbox across a stop but starts no turn for it: what waits
  // goes again under its own request id, which wakes the agent.
  group('sending what waits right away', () {
    var seq = 0;
    Map<String, Object?> msg(String id, String text, String rpcId, {bool file = false}) => {
      'id': id,
      'role': 'user',
      'content': [
        {'type': 'text', 'text': text},
        if (file)
          {
            'type': 'file',
            'attachment': {'name': 'a.pdf'},
          },
      ],
      'source': {'kind': 'user', 'rpcId': rpcId},
    };
    void log(String type, Map<String, Object?> data) => client.events.add(
      SessionLogEvent.fromJson({'seq': ++seq, 'time': 1792700000000 + seq, 'type': type, 'data': data}),
    );
    void splice(
      String target, {
      int start = 0,
      int removed = 0,
      List<Map<String, Object?>> inserted = const [],
      bool canceled = false,
    }) => log('agent/inbox/spliced', {
      'target': target,
      'start': start,
      'removedCount': removed,
      'inserted': inserted,
      if (canceled) 'outcome': 'canceled',
    });
    PendingPrompt bubble(String text) => state().pending.firstWhere((p) => p.text == text);

    setUp(() => seq = 0);

    /// A running turn with [steps] (interjections) and [turns] (queued)
    /// sent from here and placed in the inbox as `i-<text>`; their request
    /// ids in that order.
    Future<List<String>> waiting(List<String> steps, [List<String> turns = const []]) async {
      client.events.add(const SessionStatusEvent('s1', true));
      await waitForChat((next) => next.running);
      final ids = <String, String>{};
      for (final text in [...steps, ...turns]) {
        await chat().send(text, mode: steps.contains(text) ? SendMode.now : SendMode.queue);
        ids[text] = client.prompts.last.requestId!;
      }
      splice('next-step', inserted: [for (final t in steps) msg('i-$t', t, ids[t]!)]);
      splice('next-turn', inserted: [for (final t in turns) msg('i-$t', t, ids[t]!)]);
      await waitForChat(
        (next) => ids.entries.every(
          (entry) => next.pending.any(
            (prompt) =>
                prompt.requestId == entry.value &&
                prompt.inboxId == 'i-${entry.key}' &&
                prompt.slot == (steps.contains(entry.key) ? InboxSlot.nextStep : InboxSlot.nextTurn),
          ),
        ),
      );
      client.calls.clear();
      return ids.values.toList();
    }

    Future<List<PendingPrompt>> sendNowAfterStop(PendingPrompt prompt) async {
      final sending = chat().sendNow(prompt);
      await waitForChat((next) => next.stopping);
      client.events.add(const SessionStatusEvent('s1', false));
      return sending;
    }

    testWidgets('waiting waits for a delayed inbox publication before send-now', (tester) async {
      var publishes = 0;
      await runZoned(
        () async {
          await inTestClock(tester);
          try {
            var prepared = false;
            final waitingReady = waiting(['插话一', '插话二'], ['排队']).then((ids) {
              prepared = true;
              return ids;
            });
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 60));
            await tester.pump(const Duration(milliseconds: 60));
            expect(state().running, isTrue);
            expect(state().pending.map((p) => p.inboxId), [null, null, null]);
            final returnedBeforePublication = prepared;
            final callsBefore = [...client.calls];
            expect(await chat().sendNow(bubble('插话一')), isEmpty);
            expect(client.calls, callsBefore, reason: 'An unpublished inbox item cannot be acted on.');

            await tester.pump(const Duration(milliseconds: 120));
            await waitingReady;
            expect(returnedBeforePublication, isFalse, reason: 'waiting must observe the public inbox, not a delay.');
            expect(bubble('插话一').inboxId, 'i-插话一');
            final sending = sendNowAfterStop(bubble('插话一'));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 32));
            expect(await sending, isEmpty);
            expect(client.calls, ['remove:i-插话一', 'cancel', 'remove:i-排队', 'prompt:steer:插话一', 'prompt:queue:排队']);
          } finally {
            container.dispose();
          }
        },
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            // Running is published normally; only the following inbox batch
            // arrives after the old fixture's fixed 60ms wait has elapsed.
            if (duration == const Duration(milliseconds: 32) && ++publishes == 2) {
              duration = const Duration(milliseconds: 120);
            }
            return parent.createTimer(zone, duration, callback);
          },
        ),
      );
    });

    test('立即发送: cancel acknowledgement alone cannot start the next turn', () async {
      log('turn/start', {'turn': 1});
      final ids = await waiting(['用中文']);
      final sending = chat().sendNow(bubble('用中文'));
      await waitForChat((next) => next.stopping);
      await container.pump();
      expect(client.calls, ['remove:i-用中文', 'cancel']);

      log('turn/end', {
        'turn': 1,
        'reason': {
          'kind': 'aborted',
          'reason': {'kind': 'user'},
        },
      });
      log('turn/start', {'turn': 2});
      await container.pump();
      expect(client.calls, ['remove:i-用中文', 'cancel'], reason: 'The Host is still busy after the earlier turn ends.');
      client.events.add(const SessionStatusEvent('s1', false));
      expect(await sending, isEmpty);
      expect(client.calls, ['remove:i-用中文', 'cancel', 'prompt:steer:用中文']);
      // Back in under a new request id: the Host would only acknowledge the old one.
      expect(client.prompts.last.requestId, isNot(ids.single));
      expect(state().stopping, isFalse);
    });

    test('立即发送: the bubble stays put while it is out', () async {
      final ids = await waiting(['用中文']);
      client.promptResult = Completer<String>();
      final sending = chat().sendNow(bubble('用中文'));
      await settle();
      // The removal comes back as a canceled splice, like a withdrawal.
      splice('next-step', removed: 1, canceled: true);
      await settle();
      final out = state().pending.single;
      expect(out.requestId, ids.single);
      expect(out.inboxId, isNull);
      expect(out.mode, SendMode.now);
      // Back before the inbox says so: still there.
      client.events.add(const SessionStatusEvent('s1', false));
      await settle();
      // Back in under a new request id: the Host would only acknowledge the old one.
      final reissued = client.prompts.last.requestId!;
      expect(reissued, isNot(ids.single));
      client.promptResult!.complete(reissued);
      expect(await sending, isEmpty);
      await settle();
      // The bubble follows it, and its echo lands there.
      expect(state().pending.single.requestId, reissued);
      splice('next-step', inserted: [msg('i2', '用中文', reissued)]);
      await settle();
      expect(state().pending.single.inboxId, 'i2');
      expect(state().pending.single.slot, InboxSlot.nextStep);
    });

    test('立即发送: already read by the agent, nothing is stopped', () async {
      await waiting(['用中文']);
      client.gone.add('i-用中文');
      expect(await chat().sendNow(bubble('用中文')), isEmpty);
      expect(client.calls, ['remove:i-用中文']);
      expect(state().stopping, isFalse);
      expect(state().error, isNull);
      expect(state().pending.single.inboxId, 'i-用中文');
    });

    test('立即发送: files go up again, images inline', () async {
      client.events.add(const SessionStatusEvent('s1', true));
      await settle();
      await chat().send('看看这个', attachments: [file, image]);
      final id = client.prompts.single.requestId!;
      splice('next-step', inserted: [msg('i1', '看看这个', id)]);
      await settle();
      client.calls.clear();
      expect(await sendNowAfterStop(bubble('看看这个')), isEmpty);
      // Taking it out retired the receipt of the first upload.
      expect(client.calls, ['remove:i1', 'cancel', 'upload:notes.md', 'prompt:steer:看看这个']);
      expect(client.prompts.last.receipts, ['receipt-notes.md']);
      expect(client.prompts.last.images, 1);
      // Back in under a new request id: the Host would only acknowledge the old one.
      expect(client.prompts.last.requestId, isNot(id));
    });

    test('立即发送: the queue behind it goes back after it', () async {
      await waiting(['插话'], ['先排的', '后排的']);
      expect(await sendNowAfterStop(bubble('先排的')), isEmpty);
      expect(client.calls, ['remove:i-先排的', 'cancel', 'remove:i-后排的', 'prompt:queue:先排的', 'prompt:queue:后排的']);
    });

    test('立即发送 on an interjection: the whole queue goes after it', () async {
      await waiting(['插话一', '插话二'], ['排队']);
      expect(await sendNowAfterStop(bubble('插话一')), isEmpty);
      expect(client.calls, ['remove:i-插话一', 'cancel', 'remove:i-排队', 'prompt:steer:插话一', 'prompt:queue:排队']);
    });

    test('立即发送: a failed stop keeps a retry card even if the removal event is late', () async {
      final ids = await waiting(['用中文'], ['后排的']);
      client.cancelError = StateError('raw');
      expect(await chat().sendNow(bubble('用中文')), isEmpty);
      expect(client.calls, ['remove:i-用中文', 'cancel']);
      expect(state().stopping, isFalse);
      expect(state().error, '没能停下，再试一次');
      splice('next-turn', start: 1, inserted: [msg('new', '另一条', 'new-request')]);
      await waitForChat((next) => next.pending.any((p) => p.inboxId == 'new'));
      splice('next-step', removed: 1, canceled: true);
      await waitForChat((next) => next.pending.every((p) => p.inboxId != 'i-用中文'));
      final failed = bubble('用中文');
      expect(failed.failed, isTrue);
      expect(failed.requestId, ids.first);
      expect(bubble('后排的').inboxId, 'i-后排的');
    });

    test('立即发送: replacing the same Host follow during stop retains the removed message', () async {
      final ids = await waiting(['用中文']);
      final sending = chat().sendNow(bubble('用中文'));
      await waitForChat((next) => next.stopping);
      await container.pump();
      splice('next-step', removed: 1, canceled: true);
      client.events.add(SessionSyncEvent(SessionFollowEpoch()));
      expect(await sending, isEmpty);
      expect(client.calls, ['remove:i-用中文', 'cancel']);
      expect(state().controlReady, isFalse);
      expect(bubble('用中文').failed, isTrue);
      expect(bubble('用中文').requestId, ids.single);
    });

    test('立即发送: recovery retains the message after the old card was pruned', () async {
      final ids = await waiting(['用中文']);
      client.cancelResult = Completer<void>();
      final sending = chat().sendNow(bubble('用中文'));
      await waitForChat((next) => next.stopping);
      splice('next-step', removed: 1, canceled: true);
      client.events.add(SessionSyncEvent(SessionFollowEpoch()));
      await waitForChat((next) => !next.controlReady && next.pending.isEmpty);
      client.cancelResult!.complete();
      expect(await sending, isEmpty);
      expect(client.calls, ['remove:i-用中文', 'cancel']);
      expect(bubble('用中文').failed, isTrue);
      expect(bubble('用中文').requestId, ids.single);
    });

    testWidgets('立即发送: a stop timeout never resends the message', (tester) async {
      await inTestClock(tester);
      try {
        final ready = waiting(['用中文']);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 32));
        await tester.pump(const Duration(milliseconds: 32));
        final ids = await ready;
        final sending = chat().sendNow(bubble('用中文'));
        await tester.pump();
        splice('next-step', removed: 1, canceled: true);
        await tester.pump(const Duration(milliseconds: 32));
        expect(state().stopping, isTrue);

        await tester.pump(const Duration(seconds: 10));
        expect(await sending, isEmpty);
        expect(client.calls, ['remove:i-用中文', 'cancel']);
        expect(state().stopping, isFalse);
        expect(state().error, '没能停下，再试一次');
        expect(bubble('用中文').failed, isTrue);
        expect(bubble('用中文').requestId, ids.single);
      } finally {
        container.dispose();
      }
    });

    test('立即发送: not back in goes to the caller, bubble gone', () async {
      await waiting(['用中文']);
      client.promptError = const DshRemoteException('session/agent-busy', 'busy', {'reason': 'x'});
      final prompt = bubble('用中文');
      // What DSH reports for the removal.
      splice('next-step', removed: 1, canceled: true);
      final lost = await sendNowAfterStop(prompt);
      expect([for (final p in lost) p.text], ['用中文']);
      await settle();
      expect(state().pending, isEmpty);
      expect(state().error, '发送失败：AI 正忙，稍后再试');
    });

    test('立即发送: an unknown outcome keeps the request id for a retry', () async {
      final ids = await waiting(['用中文']);
      client.promptError = const DshCarrierLostException('gone');
      expect(await sendNowAfterStop(bubble('用中文')), hasLength(1));
      // It went back in under a new id; that one may have landed, so the retry keeps it.
      final reissued = client.prompts.last.requestId;
      expect(reissued, isNot(ids.single));
      client.promptError = null;
      await chat().send('用中文');
      expect(client.prompts.last.requestId, reissued);
    });

    for (final unknown in [false, true]) {
      test('立即发送: a queue failure preserves an unrelated composer retry, unknown=$unknown', () async {
        await waiting([], ['排队 B']);
        client.promptErrors['草稿 A'] = const DshCarrierLostException('unknown A');
        expect(await chat().send('草稿 A'), isFalse);
        final draftId = client.prompts.last.requestId!;
        client.promptErrors['排队 B'] = unknown
            ? const DshCarrierLostException('unknown B')
            : const DshRemoteException('session/agent-busy', 'busy');
        final returned = await sendNowAfterStop(bubble('排队 B'));
        final queueId = client.prompts.last.requestId!;
        splice('next-turn', removed: 1, canceled: true);
        await waitForChat((next) => next.pending.every((p) => p.inboxId == null));
        client.promptErrors.clear();
        expect(await chat().send('草稿 A'), isTrue);
        expect(client.prompts.last.requestId, draftId);
        expect(returned, isEmpty, reason: 'The composer already owns a different draft.');
        final queued = bubble('排队 B');
        expect(queued.failed, isTrue);
        expect(await chat().retryFailed(queued, queued.text), isTrue);
        expect(client.prompts.last.requestId, unknown ? queueId : isNot(queueId));
      });
    }

    test('立即发送: identical failed drafts keep independent ids even when the card retries first', () async {
      client.events.add(const SessionStatusEvent('s1', true));
      await waitForChat((next) => next.running);
      for (var i = 0; i < 2; i++) {
        await chat().send('同一句', mode: SendMode.queue);
      }
      splice('next-turn', inserted: [
        msg('first', '同一句', client.prompts.first.requestId!),
        msg('second', '同一句', client.prompts.last.requestId!),
      ]);
      await waitForChat((next) => next.pending.every((p) => p.inboxId != null));

      client.promptError = const DshCarrierLostException('unknown');
      final returned = await sendNowAfterStop(state().pending.first);
      final firstId = client.prompts[2].requestId!;
      final secondId = client.prompts[3].requestId!;
      expect(firstId, isNot(secondId));
      expect(returned.single.requestId, firstId);
      expect(chat().awaitingPromptOutcome(firstId), isTrue);
      splice('next-turn', removed: 2, canceled: true);
      await waitForChat((next) => next.pending.length == 1);
      final card = state().pending.single;
      expect(card.failed, isTrue);
      expect(card.requestId, secondId);
      expect(chat().awaitingPromptOutcome(secondId), isTrue);
      expect(await chat().retryFailed(card, card.text), isFalse);
      expect(client.prompts.last.requestId, secondId);
      expect(state().pending.single.failed, isTrue);
      expect(chat().awaitingPromptOutcome(firstId), isTrue);

      client.promptError = null;
      expect(await chat().retryFailed(state().pending.single, card.text), isTrue);
      expect(client.prompts.last.requestId, secondId);
      expect(state().pending.single.failed, isFalse);
      expect(await chat().send(returned.single.text), isTrue);
      expect(client.prompts.last.requestId, firstId);
      expect(state().pending.map((p) => p.requestId), [secondId, firstId]);
    });

    test('立即发送: remaining failures keep attachments, and editing sends a new request', () async {
      client.events.add(const SessionStatusEvent('s1', true));
      await waitForChat((next) => next.running);
      await chat().send('第一条', mode: SendMode.queue);
      await chat().send('第二条', mode: SendMode.queue, attachments: [image, file]);
      await chat().send('第三条', mode: SendMode.queue);
      splice('next-turn', inserted: [
        msg('first', '第一条', client.prompts[0].requestId!),
        msg('second', '第二条', client.prompts[1].requestId!),
        msg('third', '第三条', client.prompts[2].requestId!),
      ]);
      await waitForChat((next) => next.pending.every((p) => p.inboxId != null));
      client.promptError = const DshCarrierLostException('unknown');
      client.promptErrors['第三条'] = const DshRemoteException('session/agent-busy', 'busy');
      final returned = await sendNowAfterStop(bubble('第一条'));
      final ids = client.prompts.skip(3).map((p) => p.requestId).toList();
      expect(returned.single.requestId, ids.first);
      splice('next-turn', removed: 3, canceled: true);
      await waitForChat((next) => next.pending.length == 2);
      expect(state().pending.map((p) => p.text), ['第二条', '第三条']);
      expect(state().pending.every((p) => p.failed), isTrue);
      expect(bubble('第二条').attachments, [image, file]);

      client.promptError = null;
      client.promptErrors.clear();
      expect(await chat().send(returned.single.text), isTrue);
      expect(client.prompts.last.requestId, ids.first);
      expect(await chat().retryFailed(bubble('第二条'), '修改过的第二条'), isTrue);
      expect(client.prompts.last.requestId, isNot(ids[1]));
      expect(client.prompts.last.images, 1);
      expect(client.prompts.last.receipts, ['receipt-notes.md']);
      expect(await chat().retryFailed(bubble('第三条'), '第三条'), isTrue);
      expect(client.prompts.last.requestId, isNot(ids[2]), reason: 'A definite refusal has no uncertain identity.');
      expect(state().pending.any((p) => p.failed), isFalse);
    });

    test('立即发送: a late echo while restoring the tail promotes the next failed draft', () async {
      await waiting([], ['已收到', '待重试']);
      client.promptErrors['已收到'] = const DshCarrierLostException('unknown');
      client.promptResult = Completer<String>();
      client.promptWaiting = Completer<void>();
      final sending = sendNowAfterStop(bubble('已收到'));
      await client.promptWaiting!.future;
      final first = client.prompts[2].requestId!;
      final second = client.prompts[3].requestId!;
      splice('next-turn', removed: 2, canceled: true);
      log('user/message', msg('echo', '已收到', first));
      await waitForChat((next) => next.pending.length == 1 && next.pending.single.requestId == second);
      client.promptResult!.completeError(const DshCarrierLostException('unknown'));
      final returned = await sending;
      expect(returned.single.requestId, second);
      expect(state().pending, isEmpty);
      client.promptResult = null;
      expect(await chat().send(returned.single.text), isTrue);
      expect(client.prompts.last.requestId, second);
    });

    for (final edited in [false, true]) {
      test('立即发送: a canceled snapshot retires an uncertain retry card, edited=$edited', () async {
        await waiting([], ['首条', '队尾']);
        client.promptError = const DshCarrierLostException('unknown');
        final drafts = await sendNowAfterStop(bubble('首条'));
        splice('next-turn', removed: 2, canceled: true);
        await waitForChat((next) => next.pending.length == 1);
        if (edited) {
          expect(await chat().retryFailed(state().pending.single, '队尾修改'), isFalse);
        }
        final card = state().pending.single;
        final id = client.prompts.last.requestId!;
        expect(card.retryRequestId, id);
        expect(chat().awaitingPromptOutcome(id), isTrue);
        Map<String, Object?> record(Map<String, Object?> data) => {
          'type': 'event',
          'event': {'seq': ++seq, 'time': 1792700000000 + seq, 'type': 'agent/inbox/spliced', 'data': data},
        };
        final records = [
          record({
            'target': 'next-turn',
            'start': 0,
            'removedCount': 0,
            'inserted': [msg('restored', card.text, id)],
          }),
          record({
            'target': 'next-turn',
            'start': 0,
            'removedCount': 1,
            'inserted': <Object?>[],
            'outcome': 'canceled',
          }),
        ];
        client.events.add(SessionSnapshotEvent.fromJson('s1', {'cursor': seq, 'records': records}, isResync: true));
        await settle();
        expect(state().pending, isEmpty);
        expect(chat().awaitingPromptOutcome(id), isFalse);
        expect(chat().awaitingPromptOutcome(drafts.single.requestId), isTrue);
        expect(await chat().retryFailed(card, card.text), isFalse);
      });
    }

    test('立即发送: a withdrawn reissue stays gone across same-host resync', () async {
      await waiting([], ['已撤回', '待确认']);
      client.promptErrors['已撤回'] = const DshCarrierLostException('unknown');
      client.promptResult = Completer<String>();
      client.promptWaiting = Completer<void>();
      final sending = sendNowAfterStop(bubble('已撤回'));
      await client.promptWaiting!.future;
      final first = client.prompts[2].requestId!;
      final second = client.prompts[3].requestId!;
      splice('next-turn', removed: 2, canceled: true);
      splice('next-turn', inserted: [msg('restored', '已撤回', first)]);
      await waitForChat((next) => next.pending.any((p) => p.inboxId == 'restored'));
      splice('next-turn', removed: 1, canceled: true);
      await waitForChat((next) => next.pending.length == 1 && next.pending.single.requestId == second);
      client.events.add(SessionSyncEvent(SessionFollowEpoch()));
      await waitForChat((next) => !next.controlReady);
      client.promptResult!.completeError(const DshCarrierLostException('retired'));
      expect(await sending, isEmpty);
      expect(state().pending.map((p) => p.requestId), [second]);
      expect(state().pending.single.retryRequestId, second);
      expect(chat().awaitingPromptOutcome(first), isFalse);
    });

    test('立即发送: a new follow on the same host keeps failed and unsent messages as cards', () async {
      await waiting([], ['未知一', '未知二', '未投递']);
      client.promptErrors['未知一'] = const DshCarrierLostException('unknown');
      client.promptResult = Completer<String>();
      client.promptWaiting = Completer<void>();
      final sending = sendNowAfterStop(bubble('未知一'));
      await client.promptWaiting!.future;
      splice('next-turn', removed: 3, canceled: true);
      client.events.add(SessionSyncEvent(SessionFollowEpoch()));
      await waitForChat((next) => !next.controlReady);
      client.promptResult!.completeError(const DshCarrierLostException('retired'));
      expect(await sending, isEmpty);
      expect(client.prompts, hasLength(5));
      expect(state().pending.map((p) => p.text), ['未知一', '未知二', '未投递']);
      expect(state().pending.every((p) => p.failed), isTrue);
      expect(state().pending.map((p) => p.retryRequestId), [
        client.prompts[3].requestId,
        client.prompts[4].requestId,
        null,
      ]);
    });

    test('立即发送: a host change during restoration cannot hand any old draft to the new host', () async {
      await waiting([], ['私人消息', '尚未确认', '尚未重发']);
      client.promptErrors['私人消息'] = const DshCarrierLostException('unknown');
      client.promptResult = Completer<String>();
      client.promptWaiting = Completer<void>();
      final sending = sendNowAfterStop(bubble('私人消息'));
      await client.promptWaiting!.future;
      final oldId = client.prompts[3].requestId!;
      final other = _FakeClient();
      addTearDown(other.events.close);
      container.read(activeHostProvider.notifier).select(const HostRef.relay('B'));
      container.updateOverrides([
        operatingSystemProvider.overrideWithValue('ios'),
        activeConnectionProvider.overrideWithValue(
          AsyncData(HostConnection(client: other, isLocal: false, kind: HostKind.relay, hostId: 'B')),
        ),
      ]);
      await container.pump();
      other.events.add(
        SessionSnapshotEvent.fromJson('s1', {
          'header': {'id': 's1'},
          'cursor': -1,
          'records': <Object?>[],
          'projections': {'asOfSeq': -1, 'values': <String, Object?>{}},
        }),
      );
      await waitForChat((next) => next.controlReady);
      client.promptResult!.completeError(const DshCarrierLostException('retired'));
      expect(await sending, isEmpty);
      expect(client.prompts, hasLength(5));
      expect(other.prompts, isEmpty);
      expect(state().pending, isEmpty);
      expect(chat().awaitingPromptOutcome(oldId), isFalse);
      expect(await chat().send('私人消息'), isTrue);
      expect(other.prompts.single.requestId, isNot(oldId));
    });

    testWidgets('plain text from elsewhere can go now; attachments cannot', (tester) async {
      await inTestClock(tester);
      Future<void> publish() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 32));
      }

      client.events.add(const SessionStatusEvent('s1', true));
      await publish();
      splice('next-turn', inserted: [msg('i1', '电脑上发的', 'other'), msg('i2', '带附件的', 'other-file', file: true)]);
      await publish();
      expect(bubble('电脑上发的').resendable, isTrue);
      expect(bubble('带附件的').resendable, isFalse);
      expect(await chat().sendNow(bubble('带附件的')), isEmpty);
      expect(client.calls, isEmpty);

      client.promptResult = Completer<String>();
      final sending = chat().sendNow(bubble('电脑上发的'));
      await publish();
      splice('next-turn', removed: 1, canceled: true);
      await publish();
      // Ours while it is out: the bubble stays.
      expect(bubble('电脑上发的').requestId, 'other');
      client.events.add(const SessionStatusEvent('s1', false));
      await publish();
      client.promptResult!.complete('other');
      await sending;
      expect(client.calls, ['remove:i1', 'cancel', 'prompt:queue:电脑上发的']);
      // Back in under a new request id: the Host would only acknowledge the old one.
      expect(client.prompts.last.requestId, isNot('other'));
      // testWidgets checks pending timers before the outer tearDown runs.
      container.dispose();
    });

    test('发送 with no turn running wakes it without a stop', () async {
      splice('next-turn', inserted: [msg('i1', '卡住的', 'r-old')]);
      await settle();
      expect(state().running, isFalse);
      expect(await chat().sendNow(bubble('卡住的')), isEmpty);
      expect(client.calls, ['remove:i1', 'prompt:queue:卡住的']);
    });

    test('stop: the last waiting prompt goes out and back, order kept', () async {
      final ids = await waiting(['插话一', '插话二'], ['排队一', '排队二']);
      expect(await chat().cancel(), isEmpty);
      expect(client.calls, ['cancel', 'remove:i-排队二', 'prompt:queue:排队二']);
      // Back in under a new request id: the Host would only acknowledge the old one.
      expect(client.prompts.last.requestId, isNot(ids.last));
    });

    test('stop: interjections only, the last one goes back as one', () async {
      await waiting(['插话一', '插话二']);
      await chat().cancel();
      expect(client.calls, ['cancel', 'remove:i-插话二', 'prompt:steer:插话二']);
    });

    test('stop: an empty inbox, or a failed stop, just stops', () async {
      client.events.add(const SessionStatusEvent('s1', true));
      await settle();
      await chat().cancel();
      expect(client.calls, ['cancel']);

      client.events.add(const SessionStatusEvent('s1', false));
      await settle();
      await waiting(['插话']);
      client.cancelError = StateError('raw');
      await chat().cancel();
      expect(client.calls, ['cancel']);
      expect(state().error, '没能停下，再试一次');
    });

    test('stop: a last prompt that cannot go again stays put', () async {
      client.events.add(const SessionStatusEvent('s1', true));
      await settle();
      splice('next-turn', inserted: [msg('i1', '带附件的', 'other', file: true)]);
      await settle();
      await chat().cancel();
      expect(client.calls, ['cancel']);
    });

    test('stopping ends with the turn, even when the next starts at once', () async {
      client.events.add(const SessionStatusEvent('s1', true));
      await settle();
      await chat().cancel();
      expect(state().stopping, isTrue);
      log('turn/end', {
        'turn': 1,
        'reason': {
          'kind': 'aborted',
          'reason': {'kind': 'user'},
        },
      });
      log('turn/start', {'turn': 2});
      await settle();
      expect(state().running, isTrue);
      expect(state().stopping, isFalse);
    });
  });
}
