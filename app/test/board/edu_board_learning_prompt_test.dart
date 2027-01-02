import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_intent.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_patch.dart';
import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/board/edu_board_stream.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/media/media_format.dart';
import 'package:dsh_app/state/adaptive_layout_state.dart';
import 'package:dsh_app/state/app_notes.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/compose_inbox.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/edu_board_turn.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

const _fourierBoardFence = r'''
```dsh-board
{
  "id": "board-fourier-1",
  "title": "傅里叶变换时频直觉",
  "subject": "信号与系统",
  "reveal": "step",
  "columns": [
    {
      "id": "c1",
      "title": "核心直觉",
      "steps": [
        {
          "id": "s1",
          "kind": "concept",
          "title": "把复杂波形拆成正弦波",
          "body": "任何周期信号都可以分解为不同频率正弦波的叠加。",
          "formula": "F(\\omega)=\\int_{-\\infty}^{\\infty} f(t)e^{-j\\omega t}\\,dt"
        }
      ]
    }
  ]
}
```
''';

const _streamingStep1Prefix = r'''
老师开始为你拆解：
```dsh-board
{
  "id": "board-lagrange-stream",
  "title": "拉格朗日中值定理",
  "subject": "高数",
  "columns": [
    {
      "id": "c1",
      "title": "几何直觉",
      "steps": [
        {
          "id": "s1",
          "kind": "concept",
          "title": "切线平行于割线",
          "body": "必存在一点使瞬时变化率等于平均变化率。",
          "formula": "f'(c)=\\frac{f(b)-f(a)}{b-a}"
        },
        {
          "id": "s2",
          "title": "构造辅助函数
''';

void _useTabletView(WidgetTester tester, {Size size = const Size(1280, 818)}) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding.zero;
  tester.view.viewPadding = FakeViewPadding.zero;
  addTearDown(tester.view.reset);
}

class _FakeWorkspaces extends WorkspacesController {
  @override
  WorkspacesState build() => const WorkspacesState();
}

class _FixedLayoutPrefs extends LayoutPrefsController {
  @override
  LayoutPrefs build() => const LayoutPrefs(sidebarOpen: false, panelOpen: false, loaded: true);

  @override
  Future<void> setPanelOpen(bool open) async => state = state.copyWith(panelOpen: open);

  @override
  Future<void> setSidebarOpen(bool open) async => state = state.copyWith(sidebarOpen: open);

  @override
  Future<void> togglePanel() => setPanelOpen(!state.panelOpen);
}

class _HistoryArchive extends EduBoardArchive {
  _HistoryArchive(this.record) : super(hostScope: 'local', rootDir: () async => throw const FileSystemException());

  final EduBoardSnapshot? record;
  final saved = <(String?, String)>[];

  @override
  Future<EduBoardSnapshot?> loadSnapshot(String id, {String? sessionId}) async =>
      record?.id == id && record?.sessionId == sessionId ? record : null;

  @override
  Future<EduBoardSnapshot?> saveDocument(EduBoardSnapshot doc, {bool liveUpdate = false}) async {
    saved.add((doc.sessionId, doc.id));
    return null;
  }
}

class _RequestChat extends FakeChatController {
  _RequestChat(super.sessionId, super.initial);

  @override
  Future<bool> send(
    String text, {
    List<DraftAttachment> attachments = const [],
    SendMode mode = SendMode.now,
    bool verbatim = false,
    String? originalRequestId,
    Future<bool> Function(String requestId)? beforeDeliver,
    bool Function()? deliveryAllowed,
  }) async {
    if (beforeDeliver != null) await beforeDeliver('r${sent.length + 1}');
    return super.send(text, attachments: attachments, mode: mode);
  }
}

Future<void> _pumpShell(
  WidgetTester tester, {
  required ChatHarness harness,
  bool requestIds = false,
  Brightness brightness = Brightness.light,
}) async {
  mockClipboard(tester);
  await tester.pumpWidget(
    testApp(
      const HomeShell(),
      brightness: brightness,
      overrides: [
        studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
        workspacesProvider.overrideWith(_FakeWorkspaces.new),
        layoutPrefsProvider.overrideWith(_FixedLayoutPrefs.new),
        for (final override in harness.overrides)
          if (!requestIds || override.origin != chatProvider) override,
        if (requestIds)
          chatProvider.overrideWith2(
            (id) => harness.controllers[id] = _RequestChat(id, harness.states[id] ?? const ChatState(loading: false)),
          ),
      ],
    ),
  );
  await pumpFrames(tester, 8);
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(ChatScreen, skipOffstage: false)));

Future<void> _sendFromComposer(WidgetTester tester, String text) async {
  final field = find.byType(TextField).first;
  await tester.enterText(field, text);
  await pumpFrames(tester, 2);
  await tester.tap(find.byIcon(AppIcons.send).first);
  await pumpFrames(tester, 3);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    eduBoardSplitClock = DateTime.now;
    eduBoardAutoPromptDuration = const Duration(milliseconds: 3000);
    eduBoardAutoPromptTick = const Duration(milliseconds: 100);
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    eduBoardSplitClock = DateTime.now;
    eduBoardAutoPromptDuration = const Duration(milliseconds: 3000);
    eduBoardAutoPromptTick = const Duration(milliseconds: 100);
  });

  group('detectEduLearningIntent', () {
    test('detects Chinese and English study/learning/derivation/problem requests with clean topics', () {
      final a = detectEduLearningIntent('我想学傅里叶变换');
      expect(a.isLearning, isTrue);
      expect(a.kind, EduLearningKind.derivation);
      expect(a.topic, '傅里叶变换');

      final b = detectEduLearningIntent('老师帮我讲讲拉格朗日中值定理的几何直觉');
      expect(b.isLearning, isTrue);
      expect(b.topic, contains('拉格朗日中值定理'));

      final c = detectEduLearningIntent('这道题怎么解？求 y=x^2 在 x=1 的切线');
      expect(c.isLearning, isTrue);
      expect(c.kind, EduLearningKind.problem);

      final d = detectEduLearningIntent('帮我复习一下概率论的贝叶斯公式');
      expect(d.isLearning, isTrue);
      expect(d.kind, EduLearningKind.review);

      final e = detectEduLearningIntent('Can you explain backpropagation intuition?');
      expect(e.isLearning, isTrue);
      expect(e.kind, EduLearningKind.concept);

      final f = detectEduLearningIntent('', hasAttachments: true, attachmentNames: ['高数期末模拟卷.pdf']);
      expect(f.isLearning, isTrue);
      expect(f.kind, EduLearningKind.uploadStudy);
      expect(f.topic, '高数期末模拟卷');

      final lecture = detectEduLearningIntent('【白板分步精讲】科目：计算机\n资料：《网页设计.pdf》\n例题：如何创建 HTML 文件？');
      expect(lecture.kind, EduLearningKind.whiteboard);
      expect(lecture.topic, '网页设计');
    });

    test('a direct whiteboard opt-out takes precedence over a request to explain', () {
      for (final text in [
        '不要使用白板，讲讲导数',
        '不准用白板讲解导数',
        "Don't explain derivatives on the whiteboard.",
        '请别再自动打开互动白板，讲一下概率论',
        '请勿开启白板讲解',
        '不使用白板，讲讲导数',
        '不要在白板上讲题',
        'Do not open the whiteboard',
        "Please don't use a whiteboard to explain derivatives",
        'Explain derivatives without using the whiteboard',
        'Don’t open the whiteboard',
        "I don't want to open a whiteboard",
        'Please do not explain it on the whiteboard',
      ]) {
        expect(detectEduLearningIntent(text).isLearning, isFalse, reason: text);
      }
      for (final text in [
        '请使用白板讲解导数',
        '不要直接告诉我答案，请用白板讲讲思路',
        'Please open the whiteboard',
        'Do not skip the details. Use a whiteboard.',
        "Don't explain the proof. Draw the graph on the whiteboard.",
        "Don't explain derivatives, but use the whiteboard for limits.",
        '不准直接给答案，请用白板讲解思路',
      ]) {
        expect(detectEduLearningIntent(text).kind, EduLearningKind.whiteboard, reason: text);
      }
    });

    test('only the exact attached board skill requests a native lesson', () {
      EduLearningIntent attached(String text) =>
          detectEduLearningIntent(text, hasAttachments: true, attachmentNames: ['高数.pdf']);

      expect(attached('/edu-board '), const EduLearningIntent(kind: EduLearningKind.whiteboard, topic: '高数'));
      expect(detectEduLearningIntent('/edu-board'), EduLearningIntent.none);
      for (final text in ['/edu-practice', '/edu-source', '/edu-board-extra', '/edu-board 不用白板', '/compact']) {
        expect(attached(text), EduLearningIntent.none, reason: text);
      }
      expect(attached('').kind, EduLearningKind.uploadStudy);
    });

    test('excludes slash commands, short acknowledgements, quick reference, and non-study file ops', () {
      expect(detectEduLearningIntent('/compact').isLearning, isFalse);
      expect(detectEduLearningIntent('好的谢谢').isLearning, isFalse);
      expect(detectEduLearningIntent('明白').isLearning, isFalse);
      expect(detectEduLearningIntent('42').isLearning, isFalse);
      expect(detectEduLearningIntent('x = 2').isLearning, isFalse);
      expect(detectEduLearningIntent('[白板实时上下文] 第2步').isLearning, isFalse);
      expect(detectEduLearningIntent('【原页速查】科目：高数').isLearning, isFalse);
      expect(
        detectEduLearningIntent('帮我压缩一下这个pdf', hasAttachments: true, attachmentNames: ['a.pdf']).isLearning,
        isFalse,
      );
    });
  });

  group('native whiteboard lessons', () {
    testWidgets('the board skill keeps its attachment and opens on its own first streamed step', (tester) async {
      _useTabletView(tester);
      final harness = ChatHarness(created: 'sent');
      await _pumpShell(tester, harness: harness, requestIds: true);
      final file = DraftAttachment.sniff('lesson.txt', Uint8List.fromList(utf8.encode('Triangle area')));
      _container(tester)
          .read(composeInboxProvider.notifier)
          .push(ComposeRequest(text: '/edu-board ', attachments: [file]));
      await pumpFrames(tester, 10);
      await tester.tap(find.byIcon(AppIcons.send).first);
      await pumpFrames(tester, 4);

      final chat = harness.controllers['sent']!;
      expect(chat.sentAttachments.single.single, same(file));
      final sent = chat.sent.single;
      expect(withoutAppNotes(sent), '/edu-board');
      expect(sent, contains(eduBoardTeachingNote));
      expect(find.byType(EduBoardPage), findsNothing);
      chat.emit(
        ChatState(
          loading: false,
          running: true,
          items: [
            UserChatItem(seq: 1, time: DateTime(2027), text: sent, images: const [], files: const [], requestId: 'r1'),
            const AssistantChatItem(
              id: 'd1',
              rowKey: 'm1.0',
              text: _streamingStep1Prefix,
              reasoning: '',
              streaming: true,
            ),
          ],
        ),
      );
      await pumpFrames(tester, 8);
      expect(tester.widget<EduBoardPage>(find.byType(EduBoardPage)).doc.id, 'board-lagrange-stream');
    });

    for (final phone in [false, true]) {
      testWidgets('${phone ? 'phone 秒讲' : 'tablet import'} follows the first real step through commit', (tester) async {
        phone ? usePhoneView(tester) : _useTabletView(tester);
        final harness = ChatHarness(session: 's1');
        await _pumpShell(tester, harness: harness);
        final chat = harness.controllers['s1']!;
        final prompt = phone
            ? '秒讲生成式模型'
            : EduMaterialIntakePipeline.buildIntakePrompt(
                subject: '人工智能',
                analyzed: EduMaterialIntakePipeline.analyze(
                  fileName: '生成式模型.txt',
                  rawText: '1. 如何区分生成式模型和判别式模型？\n答案：不可泄露的答案',
                ),
                modeName: 'whiteboardLecture',
              );
        await _sendFromComposer(tester, prompt);
        final sent = chat.sent.single;
        expect(sent, startsWith('$prompt\n<dsh-note>'));
        expect(chatTitleShown('$prompt <dsh-note>本轮在 DSH-EDU 中'), prompt);
        expect(withAppNotesOf(sent, '换个课题'), '换个课题\n${appNote(eduBoardTeachingNote)}');
        expect(withoutAppNotes(sent), prompt);
        expect(sent, isNot(contains('不可泄露的答案')));
        expect(sent, contains('HTML'));
        final example = parseStreamingEduBoard(sent);
        expect(example?.isComplete, isTrue);
        expect(example!.doc.steps.first.say, isNotEmpty);
        expect(find.byType(EduBoardPage), findsNothing);
        expect(find.byKey(const ValueKey('edu-board-auto-prompt-asking')), findsNothing);

        Future<void> stream(String text, {bool done = false}) async {
          chat.emit(
            ChatState(
              loading: false,
              running: !done,
              items: [
                UserChatItem(seq: 1, time: DateTime(2027), text: sent, images: const [], files: const []),
                AssistantChatItem(
                  id: done ? 'a2' : 'd1',
                  rowKey: 'm1.0',
                  text: text,
                  reasoning: '',
                  streaming: !done,
                  seq: done ? 2 : null,
                ),
              ],
            ),
          );
          await pumpFrames(tester, 5);
        }

        const start = '```dsh-board\n{"title":"生成与判别","steps":[{"title":"看输出","body":"先看模型给出什么结果"';
        await stream(start);
        expect(find.byType(EduBoardPage), findsNothing);
        await stream('$start},');
        final live = tester.widget<EduBoardPage>(find.byType(EduBoardPage));
        expect(live.isStreaming, isTrue);
        expect(live.study?.sessionId, 's1');
        expect(live.doc.steps.single.title, '看输出');
        await stream('$start},{"title":"对比","body":"生成新样本，或预测类别"}]}\n```', done: true);
        final finished = tester.widget<EduBoardPage>(find.byType(EduBoardPage));
        expect(finished.doc.id, live.doc.id);
        if (!phone) expect(find.byKey(ValueKey('edu-board-card-${live.doc.id}')), findsOneWidget);
        expect(finished.isStreaming, isFalse);
        expect(finished.doc.steps.last.title, '对比');
        expect(chat.sent, hasLength(1));
      });
    }

    testWidgets('phone follows the original row and fence when the explicit ID arrives after the steps', (tester) async {
      usePhoneView(tester);
      final harness = ChatHarness(session: 's1');
      await _pumpShell(tester, harness: harness);
      final chat = harness.controllers['s1']!;
      await _sendFromComposer(tester, '秒讲生成式模型');
      final user = UserChatItem(seq: 1, time: DateTime(2027), text: chat.sent.single, images: const [], files: const []);
      const start = '```dsh-board\n{"title":"原题","steps":[{"id":"s1","body":"第一步"},';
      const preview = AssistantChatItem(id: 'd1', rowKey: 'm1.0', text: start, reasoning: '', streaming: true);
      Future<void> emit(List<AssistantChatItem> rows, {bool done = false}) async {
        chat.emit(ChatState(loading: false, running: !done, items: [user, ...rows]));
        await pumpFrames(tester, 6);
      }

      EduBoardPage board() => tester.widget<EduBoardPage>(find.byType(EduBoardPage));
      await emit([preview]);
      expect(board().doc.id, 's1_m1.0');
      expect(board().isStreaming, isTrue);

      // A later assistant row can even reuse the ID of the live preview.
      const other = AssistantChatItem(
        id: 'a3',
        rowKey: 'm1.1',
        text: '```dsh-board\n{"id":"s1_m1.0","title":"其他行","steps":[{"body":"其他答案"}]}\n```',
        reasoning: '',
        seq: 3,
      );
      await emit([preview, other]);
      expect(board().doc.title, '原题');
      expect(board().isStreaming, isTrue);

      // A second fence in the same row must not take over either.
      const first = '$start{"id":"s2","body":"第二步"}],"id":"final-id"}\n```';
      const finalRow = AssistantChatItem(
        id: 'a2',
        rowKey: 'm1.0',
        text: '$first\n```dsh-board\n{"id":"s1_m1.0","title":"其他围栏","steps":[{"body":"其他内容"}]}\n```',
        reasoning: '',
        seq: 2,
      );
      await emit([finalRow, other], done: true);
      expect(board().isStreaming, isFalse);
      expect(board().doc.id, 'final-id');
      expect(board().doc.steps.map((s) => s.body), ['第一步', '第二步']);
      expect(board().rawBoardJson, contains('final-id'));
      expect(board().rawBoardJson, isNot(contains('其他围栏')));
    });

    testWidgets('explicit opt-out suppresses automatic expansion only for that reply', (tester) async {
      _useTabletView(tester);
      final harness = ChatHarness(session: 's1');
      await _pumpShell(tester, harness: harness);
      final chat = harness.controllers['s1']!;
      final container = _container(tester);
      container.read(eduBoardExpandPolicyProvider.notifier).setPolicy(EduBoardExpandPolicy.autoConfirmed);
      const decline = '不要使用白板，讲讲导数';
      await _sendFromComposer(tester, decline);
      expect(chat.sent.single, decline);
      expect(container.read(eduBoardAutoPromptProvider), isNull);
      chat.emit(
        ChatState(
          loading: false,
          items: [
            UserChatItem(seq: 1, time: DateTime(2027), text: decline, images: const [], files: const []),
            const AssistantChatItem(id: 'a2', seq: 2, text: _fourierBoardFence, reasoning: ''),
          ],
        ),
      );
      await pumpFrames(tester);
      expect(find.byType(EduBoardPage), findsNothing);
      expect(find.byKey(const ValueKey('edu-board-card-board-fourier-1')), findsOneWidget);
      await _sendFromComposer(tester, 'Please open the whiteboard');
      expect(chat.sent.last, contains('<dsh-note>'));
      expect(container.read(eduBoardAutoPromptProvider)?.wantsAutoOpen, isTrue);
    });

    test('an opt-out without request IDs cannot attach to matching text in older history', () {
      const decline = '不准用白板讲解导数';
      final history = <ChatItem>[
        UserChatItem(seq: 1, time: DateTime(2027), text: decline, images: const [], files: const []),
        const AssistantChatItem(id: 'a2', seq: 2, text: '先前的回复', reasoning: ''),
        UserChatItem(seq: 3, time: DateTime(2027), text: '谢谢', images: const [], files: const []),
      ];
      final turn = EduBoardTurn(decline, ChatState(loading: false, items: history));
      const reply = AssistantChatItem(id: 'a4', seq: 4, text: _fourierBoardFence, reasoning: '');
      expect(turn.inlineReply([...history, reply]), [reply]);
    });

    for (final queued in ['谢谢', '不准用白板讲解导数']) {
      testWidgets('a queued receipt leaves the current opt-out in force ($queued)', (tester) async {
        _useTabletView(tester);
        final harness = ChatHarness(session: 's1');
        await _pumpShell(tester, harness: harness, requestIds: true);
        final container = _container(tester);
        container.read(eduBoardExpandPolicyProvider.notifier).setPolicy(EduBoardExpandPolicy.autoConfirmed);
        final chat = harness.controllers['s1']!;
        const first = '不要使用白板，讲讲导数';
        await _sendFromComposer(tester, first);
        UserChatItem user(int index) => UserChatItem(
          seq: index * 2 - 1,
          time: DateTime(2027),
          requestId: 'r$index',
          text: chat.sent[index - 1],
          images: const [],
          files: const [],
        );
        final owner = user(1);
        chat.emit(ChatState(loading: false, running: true, items: [owner]));
        await pumpFrames(tester);
        await tester.enterText(find.byType(TextField).first, queued);
        await pumpFrames(tester, 2);
        await tester.longPress(find.byIcon(AppIcons.send).first);
        await pumpFrames(tester);
        await tester.tap(find.text('排队'));
        await pumpFrames(tester);
        expect(chat.sent, [first, queued]);
        expect(chat.sentModes.last, SendMode.queue);
        const firstBoard = AssistantChatItem(id: 'a2', rowKey: 'm1.0', seq: 2, text: _fourierBoardFence, reasoning: '');
        final pending = PendingPrompt(
          requestId: 'r2',
          time: DateTime(2027),
          text: queued,
          inboxId: 'q2',
          slot: InboxSlot.nextTurn,
          mode: SendMode.queue,
        );
        chat.emit(ChatState(loading: false, items: [owner, firstBoard], pending: [pending]));
        await pumpFrames(tester);
        expect(container.read(eduBoardSplitOpenProvider), isFalse);
        expect(find.byType(EduBoardPage), findsNothing);

        const secondBoard = AssistantChatItem(
          id: 'a4',
          rowKey: 'm2.0',
          seq: 4,
          text: '```dsh-board\n{"id":"second","steps":[{"body":"第二轮"}]}\n```',
          reasoning: '',
        );
        chat.emit(ChatState(loading: false, items: [owner, firstBoard, user(2), secondBoard]));
        await pumpFrames(tester);
        expect(container.read(eduBoardSplitOpenProvider), queued == '谢谢');
        if (queued == '谢谢') {
          expect(tester.widget<EduBoardPage>(find.byType(EduBoardPage)).doc.id, 'second');
        }
      });
    }

    testWidgets('a new session can auto-open a reply with the same request and row IDs', (tester) async {
      _useTabletView(tester);
      final harness = ChatHarness(session: 's1');
      await _pumpShell(tester, harness: harness, requestIds: true);
      final container = _container(tester);
      container.read(eduBoardExpandPolicyProvider.notifier).setPolicy(EduBoardExpandPolicy.autoConfirmed);
      await _sendFromComposer(tester, "Don't explain derivatives on the whiteboard.");
      container.read(currentSessionProvider.notifier).select('s2');
      await pumpFrames(tester);
      harness.controllers['s2']!.emit(
        ChatState(
          loading: false,
          items: [
            UserChatItem(seq: 1, time: DateTime(2027), text: '谢谢', images: const [], files: const [], requestId: 'r1'),
            const AssistantChatItem(id: 'a2', rowKey: 'm1.0', seq: 2, text: _fourierBoardFence, reasoning: ''),
          ],
        ),
      );
      await pumpFrames(tester);
      expect(container.read(eduBoardSplitOpenProvider), isTrue);
      expect(tester.widget<EduBoardPage>(find.byType(EduBoardPage)).study?.sessionId, 's2');
    });

    testWidgets('wide auto-expand skips fenced examples and numbers only real boards', (tester) async {
      _useTabletView(tester);
      final harness = ChatHarness(session: 's1');
      await _pumpShell(tester, harness: harness);
      final container = _container(tester);
      container.read(eduBoardExpandPolicyProvider.notifier).setPolicy(EduBoardExpandPolicy.autoConfirmed);
      const card = '```dsh-board\n{"steps":[{"body":"示例"}]}\n```';
      const example = '````markdown\n$card\n$card\n````';
      const actual = '```dsh-board\n{"steps":[{"body":"真正的问题"}]}\n```';
      void emit(String text) {
        harness.controllers['s1']!.emit(
          ChatState(
            loading: false,
            items: [
              UserChatItem(seq: 1, time: DateTime(2027), text: '格式', images: const [], files: const []),
              AssistantChatItem(id: 'a2', rowKey: 'm1.0', seq: 2, text: text, reasoning: ''),
            ],
          ),
        );
      }

      emit(example);
      await pumpFrames(tester);
      expect(container.read(eduBoardSplitOpenProvider), isFalse);
      emit('$_fourierBoardFence\n$example\n$actual');
      await pumpFrames(tester);
      expect(container.read(eduBoardSplitOpenProvider), isTrue);
      final doc = tester.widget<EduBoardPage>(find.byType(EduBoardPage)).doc;
      expect(doc.id, 's1_m1.0_2');
      expect(doc.legacyId, 's1_a2_2');
      expect(doc.steps.single.body, '真正的问题');
    });

    test('numbered fallback IDs keep the matching historical fence through patches', () {
      const fence = '```dsh-board\n{"steps":[{"id":"step","body":"题意"}]}\n```\n';
      const text = '$fence$fence';
      final boards = extractEduBoardsFromMessage(text, fallbackId: 's1_m1.0', legacyFallbackId: 's1_a2');
      expect(boards.map((doc) => doc.legacyId), ['s1_a2', 's1_a2_2']);
      final latest = parseStreamingEduBoard(text, fallbackId: 's1_m1.0', legacyFallbackId: 's1_a2')!.doc;
      expect(latest.id, 's1_m1.0_2');
      final updated = applyEduBoardPatches(latest, const [EduBoardUpdateStepPatch(stepId: 'step', body: '更新')]).doc;
      expect(updated.legacyId, 's1_a2_2');
    });

    for (final source in ['archive', 'preferences', 'other session', 'explicit ID', 'newer archive']) {
      testWidgets('ID-less historical card restores only its own message record ($source)', (tester) async {
        final phone = source == 'archive' || source == 'explicit ID';
        phone ? usePhoneView(tester) : _useTabletView(tester);
        final session = source == 'other session' ? 's2' : 's1';
        final explicit = source == 'explicit ID' ? '"id":"s1_m1.0",' : '';
        final json = '{$explicit"title":"历史课","steps":[{"body":"前提"},{"body":"结论"}]}';
        final ink =
            (EduInkController()
                  ..begin(const Offset(25, 0), EduBoardTool.bluePen, 1)
                  ..end())
                .encodeJson();
        final old = EduBoardSnapshot.fromDoc(
          parseEduBoard(json, fallbackId: 's1_a2')!.copyWith(id: 's1_a2'),
          sessionId: 's1',
          inkJson: ink,
          revealedCount: 2,
        );
        final prefs = source == 'preferences' || source == 'newer archive';
        if (prefs) {
          await EduBoardStore.saveInk('s1_a2', ink, sessionId: 's1', hostScope: 'local');
          await EduBoardStore.saveRevealedCount('s1_a2', 2, sessionId: 's1', hostScope: 'local');
        }
        final archive = _HistoryArchive(
          source == 'newer archive'
              ? old.copyWith(id: 's1_m1.0', inkJson: '[]', inkStrokeCount: 0, revealedCount: 1)
              : prefs
              ? null
              : old,
        );
        final harness = ChatHarness(
          session: session,
          extra: [eduBoardArchiveProvider.overrideWithValue(archive)],
          states: {
            session: ChatState(
              loading: false,
              items: [
                AssistantChatItem(id: 'a2', rowKey: 'm1.0', text: '```dsh-board\n$json\n```', reasoning: '', seq: 2),
              ],
            ),
          },
        );
        await _pumpShell(tester, harness: harness);
        final card = find.byKey(ValueKey('edu-board-card-${session}_m1.0'));
        await tester.ensureVisible(card);
        await tester.tap(card);
        await pumpFrames(tester, 10);
        final canvas = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
        final restore = source == 'archive' || source == 'preferences';
        expect(canvas.doc.id, '${session}_m1.0');
        expect(canvas.ink.encodeJson(), restore ? ink : '[]');
        expect(canvas.layout.steps, hasLength(restore ? 2 : 1));
        expect(archive.saved.last, (session, restore ? 's1_a2' : '${session}_m1.0'));
      });
    }

    testWidgets('a matching reply can open before its send receipt without reopening on receipt', (tester) async {
      _useTabletView(tester);
      final harness = ChatHarness(session: 's1');
      await _pumpShell(tester, harness: harness, requestIds: true);
      final chat = harness.controllers['s1']!;
      final receipt = Completer<bool>();
      chat.sendResult = receipt.future;
      await _sendFromComposer(tester, '秒讲中值定理');
      chat.emit(
        ChatState(
          loading: false,
          running: true,
          items: [
            UserChatItem(
              seq: 1,
              time: DateTime(2027),
              text: chat.sent.single,
              images: const [],
              files: const [],
              requestId: 'r1',
            ),
            const AssistantChatItem(
              id: 'd1',
              rowKey: 'm1.0',
              text: _streamingStep1Prefix,
              reasoning: '',
              streaming: true,
            ),
          ],
        ),
      );
      await pumpFrames(tester, 8);
      expect(tester.widget<EduBoardPage>(find.byType(EduBoardPage)).doc.id, 'board-lagrange-stream');
      await tester.tap(find.byKey(const ValueKey('edu-board-close')));
      await pumpFrames(tester, 10);
      receipt.complete(true);
      await pumpFrames(tester);
      expect(_container(tester).read(eduBoardAutoPromptProvider), isNull);
      expect(_container(tester).read(eduBoardSplitOpenProvider), isFalse);
    });

    for (final withdraw in [false, true]) {
      testWidgets('a queued lecture ignores the previous stream and its end (withdraw: $withdraw)', (tester) async {
        _useTabletView(tester);
        const old = AssistantChatItem(
          id: 'd1',
          rowKey: 'm1.0',
          text: _streamingStep1Prefix,
          reasoning: '',
          streaming: true,
        );
        final harness = ChatHarness(
          session: 's1',
          states: {
            's1': const ChatState(loading: false, running: true, items: [old]),
          },
        );
        await _pumpShell(tester, harness: harness, requestIds: true);
        final chat = harness.controllers['s1']!;
        _container(tester).read(eduBoardExpandPolicyProvider.notifier).setPolicy(EduBoardExpandPolicy.autoConfirmed);
        await tester.enterText(find.byType(TextField).first, '秒讲贝叶斯公式');
        await pumpFrames(tester, 2);
        await tester.longPress(find.byIcon(AppIcons.send).first);
        await pumpFrames(tester);
        await tester.tap(find.text('排队'));
        await pumpFrames(tester);
        expect(chat.sentModes, [SendMode.queue]);
        expect(find.byType(EduBoardPage), findsNothing);
        final pending = PendingPrompt(
          requestId: 'r1',
          time: DateTime(2027),
          text: chat.sent.single,
          inboxId: 'q1',
          slot: InboxSlot.nextTurn,
          mode: SendMode.queue,
        );
        chat.emit(ChatState(loading: false, running: true, items: const [old], pending: [pending]));
        await pumpFrames(tester);
        if (withdraw) {
          const draft = '下一题先看图';
          final composer = find.byType(TextField).first;
          await tester.enterText(composer, draft);
          await pumpFrames(tester);
          await tester.tap(find.text('撤回'));
          await pumpFrames(tester);
          expect(chat.withdrawn, ['r1']);
          expect(tester.widget<TextField>(composer).controller!.text, draft);
          expect(_container(tester).read(eduBoardAutoPromptProvider), isNull);
        }
        final closed = AssistantChatItem(
          id: 'a2',
          rowKey: 'm1.0',
          reasoning: '',
          seq: 2,
          text: '${_streamingStep1Prefix.trimRight()}","body":"作差"}]}]}\n```',
        );
        chat.emit(ChatState(loading: false, items: [closed], pending: [if (!withdraw) pending]));
        await pumpFrames(tester);
        expect(find.byType(EduBoardPage), findsNothing);
        void reply(String id) => chat.emit(
          ChatState(
            loading: false,
            running: true,
            items: [
              closed,
              UserChatItem(
                seq: 3,
                time: DateTime(2027),
                text: chat.sent.single,
                images: const [],
                files: const [],
                requestId: id,
              ),
              const AssistantChatItem(
                id: 'd2',
                rowKey: 'm2.0',
                text: '```dsh-board\n{"title":"贝叶斯","steps":[{"body":"先验"},',
                reasoning: '',
                streaming: true,
              ),
            ],
          ),
        );
        reply('other');
        await pumpFrames(tester);
        expect(find.byType(EduBoardPage), findsNothing);
        reply('r1');
        await pumpFrames(tester);
        if (withdraw) {
          expect(find.byType(EduBoardPage), findsNothing);
        } else {
          expect(tester.widget<EduBoardPage>(find.byType(EduBoardPage)).doc.title, '贝叶斯');
        }
      });
    }

    testWidgets('withdrawing a queued lecture restores only the editable question', (tester) async {
      _useTabletView(tester);
      final harness = ChatHarness(session: 's1');
      await _pumpShell(tester, harness: harness);
      final chat = harness.controllers['s1']!;
      const question = '用白板讲讲惯性';
      await _sendFromComposer(tester, question);
      chat.emit(
        ChatState(
          loading: false,
          running: true,
          pending: [
            PendingPrompt(
              requestId: 'r1',
              time: DateTime(2027),
              text: chat.sent.single,
              inboxId: 'q1',
              slot: InboxSlot.nextTurn,
              mode: SendMode.queue,
            ),
          ],
        ),
      );
      await pumpFrames(tester);
      expect(find.textContaining('<dsh-note>'), findsNothing);
      await tester.tap(find.text('撤回'));
      await pumpFrames(tester);
      expect(tester.widget<TextField>(find.byType(TextField).first).controller!.text, question);
      expect(_container(tester).read(eduBoardAutoPromptProvider), isNull);

      chat.emit(const ChatState(loading: false));
      ScaffoldMessenger.of(tester.element(find.byType(TextField).first)).removeCurrentSnackBar();
      await pumpFrames(tester);
      await tester.tap(find.byIcon(AppIcons.send).first);
      await pumpFrames(tester, 3);
      expect(chat.sent, hasLength(2));
      chat.emit(ChatState(
        loading: false,
        running: true,
        items: [
          UserChatItem(seq: 1, time: DateTime(2027), text: chat.sent.last, images: const [], files: const []),
          const AssistantChatItem(id: 'retry', text: _streamingStep1Prefix, reasoning: '', streaming: true),
        ],
      ));
      await pumpFrames(tester);
      expect(find.byType(EduBoardPage), findsOneWidget);
    });

    testWidgets('a failed lesson restores just the question and leaves no pending board', (tester) async {
      _useTabletView(tester);
      final harness = ChatHarness(session: 's1');
      await _pumpShell(tester, harness: harness);
      harness.controllers['s1']!.sendResult = Future.value(false);
      await _sendFromComposer(tester, '用白板讲解什么是惯性');
      expect(_container(tester).read(eduBoardAutoPromptProvider), isNull);
      expect(tester.widget<TextField>(find.byType(TextField).first).controller!.text, '用白板讲解什么是惯性');
    });

    testWidgets('manual lock and a one-turn opt-out keep an explicit lecture in chat', (tester) async {
      _useTabletView(tester);
      SharedPreferences.setMockInitialValues({'edu_board.expand_policy.v1': 'manualLocked'});
      final harness = ChatHarness(session: 's1');
      await _pumpShell(tester, harness: harness);
      final container = _container(tester);
      await _sendFromComposer(tester, '用白板讲解什么是惯性');
      await tester.pump(const Duration(seconds: 4));
      expect(container.read(eduBoardAutoPromptProvider)?.staysInChat, isTrue);

      container.read(eduBoardExpandPolicyProvider.notifier).setPolicy(EduBoardExpandPolicy.autoConfirmed);
      await _sendFromComposer(tester, '秒讲傅里叶变换');
      await tester.tap(find.byKey(const ValueKey('edu-board-auto-prompt-cancel-pending')));
      await tester.pump();
      harness.controllers['s1']!.emit(
        const ChatState(
          loading: false,
          items: [AssistantChatItem(id: 'a1', text: _fourierBoardFence, reasoning: '', seq: 1)],
        ),
      );
      await pumpFrames(tester);
      expect(find.byType(EduBoardPage), findsNothing);
      expect(find.byKey(const ValueKey('edu-board-card-board-fourier-1')), findsOneWidget);
    });

    testWidgets('an interrupted earlier lecture is not opened by a new request', (tester) async {
      _useTabletView(tester);
      final harness = ChatHarness(
        session: 's1',
        states: {
          's1': const ChatState(
            loading: false,
            items: [AssistantChatItem(id: 'a1', text: _streamingStep1Prefix, reasoning: '', interrupted: true)],
          ),
        },
      );
      await _pumpShell(tester, harness: harness);
      await _sendFromComposer(tester, '秒讲贝叶斯公式');
      expect(find.byType(EduBoardPage), findsNothing);
      expect(_container(tester).read(eduBoardAutoPromptProvider)?.wantsAutoOpen, isTrue);
    });

    testWidgets('no extra instruction or popup for exercise attempts, lookups and opt-outs', (tester) async {
      _useTabletView(tester);
      final harness = ChatHarness(session: 's1');
      await _pumpShell(tester, harness: harness);
      for (final text in [
        '【遮答案练题】科目：数学\n1. 求导数',
        '科目：高数\n求导数\n参考答案已遮挡。请先等我作答或说出第一步思路',
        '【原页速查】科目：线性代数',
        '不用白板，讲讲拉格朗日中值定理',
        '不要使用白板，讲讲导数',
        '不准用白板讲解导数',
        "Don't explain derivatives on the whiteboard.",
        'Do not open the whiteboard',
        '这道题只给一步提示',
        '帮我写一个 HTML 网页讲解矩阵',
        '【白板手写截图 · 批改请求】求导',
      ]) {
        await _sendFromComposer(tester, text);
        expect(harness.controllers['s1']!.sent.last, text);
        expect(_container(tester).read(eduBoardAutoPromptProvider), isNull, reason: text);
      }
    });

    testWidgets('upstream chat leaves even an explicit request untouched', (tester) async {
      _useTabletView(tester);
      final harness = ChatHarness(session: 's1', extra: [eduEditionProvider.overrideWithValue(false)]);
      await _pumpShell(tester, harness: harness);
      await _sendFromComposer(tester, '请用白板秒讲矩阵');
      expect(harness.controllers['s1']!.sent, ['请用白板秒讲矩阵']);
      expect(_container(tester).read(eduBoardAutoPromptProvider), isNull);
    });
  });

  group('3-second auto-whiteboard prompt & 3-open fallback', () {
    testWidgets('a failed send preserves an already accepted choice', (tester) async {
      _useTabletView(tester);
      final harness = ChatHarness(session: 's1');
      await _pumpShell(tester, harness: harness);
      final container = _container(tester);
      await _sendFromComposer(tester, '秒讲傅里叶变换');
      final accepted = container.read(eduBoardAutoPromptProvider)!;
      harness.controllers['s1']!.sendResult = Future.value(false);
      await _sendFromComposer(tester, '秒讲中值定理');
      expect(container.read(eduBoardAutoPromptProvider)?.token, accepted.token);
      expect(container.read(eduBoardAutoPromptProvider)?.wantsAutoOpen, isTrue);
    });

    testWidgets('a rejected later send cannot retire the only successful learning prompt', (tester) async {
      _useTabletView(tester);
      final harness = ChatHarness(session: 'a');
      await _pumpShell(tester, harness: harness);
      final container = _container(tester);
      final first = Completer<bool>();
      harness.controllers['a']!.sendResult = first.future;
      await _sendFromComposer(tester, '我想学傅里叶变换');
      harness.controllers['a']!.sendResult = Future.value(false);
      await _sendFromComposer(tester, '我想学拉格朗日中值定理');
      expect(harness.controllers['a']!.sent, hasLength(2));
      expect(container.read(eduBoardAutoPromptProvider), isNull);
      first.complete(true);
      await pumpFrames(tester, 3);
      expect(container.read(eduBoardAutoPromptProvider)?.topic, contains('傅里叶'));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 500));
    });

    for (final returnToOriginal in [false, true]) {
      testWidgets('a retired draft cannot revive a prompt (return to original: $returnToOriginal)', (tester) async {
        _useTabletView(tester);
        final harness = ChatHarness(session: 'a');
        await _pumpShell(tester, harness: harness);
        final container = _container(tester);
        final first = Completer<bool>();
        harness.controllers['a']!.sendResult = first.future;
        await _sendFromComposer(tester, '我想学傅里叶变换');
        expect(harness.controllers['a']!.sent, hasLength(1));
        container.read(currentSessionProvider.notifier).select('b');
        await pumpFrames(tester, 3);
        if (returnToOriginal) {
          container.read(currentSessionProvider.notifier).select('a');
          await pumpFrames(tester, 3);
        }
        first.complete(true);
        await pumpFrames(tester, 3);
        expect(container.read(eduBoardAutoPromptProvider), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 500));
      });
    }

    for (final switchSession in [false, true]) {
      testWidgets('late receipt cannot replace a newer prompt (switch session: $switchSession)', (tester) async {
        _useTabletView(tester);
        final harness = ChatHarness(session: 'a');
        await _pumpShell(tester, harness: harness);
        final container = _container(tester);
        final first = Completer<bool>();
        harness.controllers['a']!.sendResult = first.future;
        await _sendFromComposer(tester, '我想学傅里叶变换');
        expect(harness.controllers['a']!.sent, hasLength(1));
        if (switchSession) {
          container.read(currentSessionProvider.notifier).select('b');
          await pumpFrames(tester, 3);
        } else {
          harness.controllers['a']!.sendResult = null;
        }
        await _sendFromComposer(tester, '我想学拉格朗日中值定理');
        final latest = container.read(eduBoardAutoPromptProvider)!;
        expect(latest.sessionId, switchSession ? 'b' : 'a');
        expect(latest.topic, contains('拉格朗日'));
        first.complete(true);
        await pumpFrames(tester, 3);
        expect(container.read(eduBoardAutoPromptProvider)?.token, latest.token);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 500));
      });
    }

    testWidgets('sends to LLM immediately, shows 3s countdown, and falls back to chat when streak < 3', (
      tester,
    ) async {
      _useTabletView(tester);
      final harness = ChatHarness(
        session: 's1',
        states: {'s1': const ChatState(loading: false, items: [])},
      )..sessions.listed = [
          SessionSummary(
            sessionId: 's1',
            updatedAt: DateTime(2027, 1, 1, 10),
            running: false,
            blank: false,
            agentAvailable: true,
          ),
        ];

      await _pumpShell(tester, harness: harness);
      final container = _container(tester);

      // Send a learning question -> LLM receives it immediately AND 3s prompt appears.
      await _sendFromComposer(tester, '我想学傅里叶变换');
      final sent = harness.controllers['s1']!.sent.single;
      expect(withoutAppNotes(sent), '我想学傅里叶变换');
      expect(sent, contains('```dsh-board\n'));
      expect(find.byKey(const ValueKey('edu-board-auto-prompt-asking')), findsOneWidget);
      expect(find.textContaining('傅里叶变换'), findsWidgets);
      expect(find.byKey(const ValueKey('edu-board-auto-prompt-countdown')), findsOneWidget);
      expect(find.text('3s'), findsOneWidget);

      // Background LLM emits board while prompt is still asking -> held until 3s finishes.
      harness.controllers['s1']!.emit(
        ChatState(
          loading: false,
          running: false,
          items: [
            AssistantChatItem(id: 'a1', text: '来一起看：\n$_fourierBoardFence', reasoning: '', seq: 1),
          ],
        ),
      );
      await tester.pump(const Duration(milliseconds: 1200));
      expect(container.read(eduBoardSplitOpenProvider), isFalse);
      expect(find.byKey(const ValueKey('edu-board-auto-prompt-asking')), findsOneWidget);

      // After full 3s with learning streak=0 (< 3), resolves to stayInChat (no auto-open).
      await tester.pump(const Duration(milliseconds: 2200));
      await pumpFrames(tester, 4);
      expect(find.byKey(const ValueKey('edu-board-auto-prompt-asking')), findsNothing);
      expect(container.read(eduBoardSplitOpenProvider), isFalse);
      expect(container.read(eduBoardAutoPromptProvider)?.staysInChat, isTrue);
    });

    testWidgets('after 3 opens (autoLearned), 3s timeout auto-opens streaming whiteboard with triggeredAutomatically=true', (
      tester,
    ) async {
      _useTabletView(tester);
      var now = DateTime(2027, 1, 1, 12, 0, 0);
      eduBoardSplitClock = () => now;

      final harness = ChatHarness(
        session: 's1',
        states: {'s1': const ChatState(loading: false, items: [])},
      )..sessions.listed = [
          SessionSummary(
            sessionId: 's1',
            updatedAt: DateTime(2027, 1, 1, 10),
            running: false,
            blank: false,
            agentAvailable: true,
          ),
        ];

      await _pumpShell(tester, harness: harness, brightness: Brightness.dark);
      final container = _container(tester);
      // Simulate the 3-open scheme having already learned auto-expand.
      final policyCtrl = container.read(eduBoardExpandPolicyProvider.notifier);
      policyCtrl.recordManualExpand('prev-1');
      policyCtrl.recordManualExpand('prev-2');
      policyCtrl.recordManualExpand('prev-3');
      expect(container.read(eduBoardExpandPolicyProvider).policy, EduBoardExpandPolicy.autoLearned);

      // Send learning question -> prompt indicates 3s default will auto-open whiteboard.
      await _sendFromComposer(tester, '讲讲拉格朗日中值定理');
      expect(find.byKey(const ValueKey('edu-board-auto-prompt-asking')), findsOneWidget);
      expect(find.textContaining('自动弹出白板'), findsWidgets);

      // 3s passes without tap -> transitions to pendingBoard while LLM is still thinking.
      await tester.pump(const Duration(milliseconds: 3200));
      await pumpFrames(tester, 3);
      expect(container.read(eduBoardAutoPromptProvider)?.wantsAutoOpen, isTrue);
      expect(container.read(eduBoardSplitOpenProvider), isFalse); // Never pops sample board!

      // Background LLM streams step 1 -> immediately auto-opens live split whiteboard!
      harness.controllers['s1']!.emit(
        const ChatState(
          loading: false,
          running: true,
          items: [
            AssistantChatItem(
              id: 'a1',
              text: _streamingStep1Prefix,
              reasoning: '',
              streaming: true,
              seq: 1,
            ),
          ],
        ),
      );
      await pumpFrames(tester, 10);
      expect(container.read(eduBoardSplitOpenProvider), isTrue);
      expect(container.read(eduBoardSplitRequestProvider)?.triggeredAutomatically, isTrue);
      expect(find.byType(EduBoardPage), findsOneWidget);
      expect(find.text('切线平行于割线'), findsOneWidget);

      // Quick exit within 2s still triggers the existing quick-exit confirmation!
      now = now.add(const Duration(seconds: 2));
      await tester.tap(find.byKey(const ValueKey('edu-board-close')));
      await pumpFrames(tester, 10);
      expect(container.read(eduBoardSplitOpenProvider), isFalse);
      expect(find.byKey(const ValueKey('edu-board-quick-exit-prompt')), findsOneWidget);
    });

    testWidgets('tapping 自动弹出白板 opens board immediately when ready and increments 3-open streak', (
      tester,
    ) async {
      _useTabletView(tester);
      final harness = ChatHarness(
        session: 's1',
        states: {'s1': const ChatState(loading: false, items: [])},
      )..sessions.listed = [
          SessionSummary(
            sessionId: 's1',
            updatedAt: DateTime(2027, 1, 1, 10),
            running: false,
            blank: false,
            agentAvailable: true,
          ),
        ];

      await _pumpShell(tester, harness: harness);
      final container = _container(tester);
      expect(container.read(eduBoardExpandPolicyProvider).streak, 0);

      await _sendFromComposer(tester, '教我傅里叶变换');
      expect(find.byKey(const ValueKey('edu-board-auto-prompt-open')), findsOneWidget);

      // User explicitly taps 自动弹出白板 before 3s expires.
      await tester.tap(find.byKey(const ValueKey('edu-board-auto-prompt-open')));
      await pumpFrames(tester, 3);
      expect(container.read(eduBoardAutoPromptProvider)?.wantsAutoOpen, isTrue);
      expect(container.read(eduBoardAutoPromptProvider)?.explicitUserChoice, isTrue);

      // Background LLM emits the board -> pops open immediately and counts +1 toward 3-open habit.
      harness.controllers['s1']!.emit(
        ChatState(
          loading: false,
          running: false,
          items: [
            AssistantChatItem(id: 'a1', text: '来学傅里叶：\n$_fourierBoardFence', reasoning: '', seq: 1),
          ],
        ),
      );
      await pumpFrames(tester, 10);
      expect(container.read(eduBoardSplitOpenProvider), isTrue);
      expect(container.read(eduBoardSplitRequestProvider)?.triggeredAutomatically, isFalse);
      expect(container.read(eduBoardExpandPolicyProvider).streak, 1);
      expect(find.byType(EduBoardPage), findsOneWidget);
    });

    testWidgets('tapping 在对话中讲解 overrides autoConfirmed for this turn and keeps board inline', (
      tester,
    ) async {
      _useTabletView(tester);
      final harness = ChatHarness(
        session: 's1',
        states: {'s1': const ChatState(loading: false, items: [])},
      )..sessions.listed = [
          SessionSummary(
            sessionId: 's1',
            updatedAt: DateTime(2027, 1, 1, 10),
            running: false,
            blank: false,
            agentAvailable: true,
          ),
        ];

      await _pumpShell(tester, harness: harness);
      final container = _container(tester);
      container.read(eduBoardExpandPolicyProvider.notifier).setPolicy(EduBoardExpandPolicy.autoConfirmed);

      await _sendFromComposer(tester, '帮我讲讲傅里叶变换');
      expect(find.byKey(const ValueKey('edu-board-auto-prompt-chat')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('edu-board-auto-prompt-chat')));
      await pumpFrames(tester, 3);
      expect(container.read(eduBoardAutoPromptProvider)?.staysInChat, isTrue);

      // Board arrives -> MUST NOT auto-open for this turn!
      harness.controllers['s1']!.emit(
        ChatState(
          loading: false,
          running: false,
          items: [
            AssistantChatItem(id: 'a1', text: '看这里：\n$_fourierBoardFence', reasoning: '', seq: 1),
          ],
        ),
      );
      await pumpFrames(tester, 8);
      expect(container.read(eduBoardSplitOpenProvider), isFalse);
      expect(find.byKey(const ValueKey('edu-board-card-board-fourier-1')), findsOneWidget);
      // Global policy stays autoConfirmed (only this turn stayed in chat).
      expect(container.read(eduBoardExpandPolicyProvider).policy, EduBoardExpandPolicy.autoConfirmed);
    });

    testWidgets('non-learning message does not trigger 3s prompt and phone viewport renders banner with zero overflow', (
      tester,
    ) async {
      usePhoneView(tester);
      final harness = ChatHarness(
        session: 's1',
        states: {'s1': const ChatState(loading: false, items: [])},
      )..sessions.listed = [
          SessionSummary(
            sessionId: 's1',
            updatedAt: DateTime(2027, 1, 1, 10),
            running: false,
            blank: false,
            agentAvailable: true,
          ),
        ];

      await _pumpShell(tester, harness: harness, brightness: Brightness.dark);

      // Short acknowledgement does NOT prompt.
      await _sendFromComposer(tester, '好的谢谢');
      expect(find.byKey(const ValueKey('edu-board-auto-prompt-asking')), findsNothing);

      // Learning request on narrow 390px phone shows prompt cleanly with zero overflow.
      await _sendFromComposer(tester, '我想学特征值与特征向量的几何意义');
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('edu-board-auto-prompt-asking')), findsOneWidget);

      // Wait out 3s timer cleanly before teardown.
      await tester.pump(const Duration(milliseconds: 3200));
      await pumpFrames(tester, 4);
      expect(tester.takeException(), isNull);
    });
  });
}
