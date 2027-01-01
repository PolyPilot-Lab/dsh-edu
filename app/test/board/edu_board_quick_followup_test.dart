import 'dart:async';
import 'dart:math' as math;

import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/state/adaptive_layout_state.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/composer_quote.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/board/edu_board_followup_box.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

const _baseBoardFence = r'''
```dsh-board
{
  "id": "board-deriv-quick",
  "title": "导数切线精讲",
  "subject": "高数",
  "reveal": "step",
  "columns": [
    {
      "id": "c1",
      "title": "求导",
      "steps": [
        {
          "id": "s1",
          "kind": "problem",
          "title": "求切线斜率",
          "body": "求 $f(x)=x^2$ 在 $x=1$ 处的斜率。",
          "formula": "f'(x)=2x",
          "say": "我们先对 x 平方求导，得到导函数 2x。"
        },
        {
          "id": "s2",
          "kind": "concept",
          "title": "代入求值",
          "body": "把 $x=1$ 代入导函数。",
          "formula": "f'(1)=2",
          "say": "把 x 等于 1 代入，斜率就是 2。"
        }
      ]
    }
  ]
}
```
''';

const _streamingPatchStep1Closed = r'''
```dsh-board-patch
{
  "op": "branch_from",
  "from": "s1",
  "title": "追问精讲",
  "steps": [
    {
      "id": "b1",
      "title": "幂函数求导法则",
      "body": "按 $(x^n)'=nx^{n-1}$，指数 2 落到前面、次数减 1。",
      "formula": "(x^2)' = 2x^{2-1} = 2x",
      "say": "记住幂函数求导法则，指数 2 提到前面，次数减 1，所以导数就是 2x。"
    },
    {
      "id": "b2",
      "title": "极限定义验证"
''';

const _streamingPatchTwoStepsComplete = r'''
```dsh-board-patch
{
  "op": "branch_from",
  "from": "s1",
  "title": "追问精讲",
  "steps": [
    {
      "id": "b1",
      "title": "幂函数求导法则",
      "body": "按 $(x^n)'=nx^{n-1}$，指数 2 落到前面、次数减 1。",
      "formula": "(x^2)' = 2x^{2-1} = 2x",
      "say": "记住幂函数求导法则，指数 2 提到前面，次数减 1，所以导数就是 2x。"
    },
    {
      "id": "b2",
      "title": "极限定义验证",
      "body": "用差商取极限：$\\lim_{h\\to 0}\\frac{(x+h)^2-x^2}{h}=2x$。",
      "formula": "\\lim_{h\\to 0}(2x+h)=2x",
      "say": "从定义也能直接算出来，把 h 趋近于 0，剩下的就是 2x。"
    }
  ]
}
```
''';

class _FakeWorkspaces extends WorkspacesController {
  @override
  WorkspacesState build() => const WorkspacesState();
}

class _FixedLayoutPrefs extends LayoutPrefsController {
  @override
  LayoutPrefs build() => const LayoutPrefs(sidebarOpen: true, panelOpen: true, loaded: true);

  @override
  Future<void> setPanelOpen(bool open) async => state = state.copyWith(panelOpen: open);

  @override
  Future<void> setSidebarOpen(bool open) async => state = state.copyWith(sidebarOpen: open);

  @override
  Future<void> togglePanel() => setPanelOpen(!state.panelOpen);
}

void _useTabletView(WidgetTester tester, {Size size = const Size(1280, 818)}) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding.zero;
  tester.view.viewPadding = FakeViewPadding.zero;
  addTearDown(tester.view.reset);
}

Future<void> _pumpShell(WidgetTester tester, {required ChatHarness harness}) async {
  mockClipboard(tester);
  await tester.pumpWidget(
    testApp(
      const HomeShell(),
      overrides: [
        studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
        workspacesProvider.overrideWith(_FakeWorkspaces.new),
        layoutPrefsProvider.overrideWith(_FixedLayoutPrefs.new),
        ...harness.overrides,
      ],
    ),
  );
  await pumpFrames(tester, 8);
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(ChatScreen, skipOffstage: false)));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    eduBoardSplitClock = DateTime.now;
    SharedPreferences.setMockInitialValues({
      LayoutPrefsController.sidebarKey: true,
      LayoutPrefsController.panelKey: true,
    });
  });

  tearDown(() {
    eduBoardSplitClock = DateTime.now;
  });

  testWidgets('split quick follow-up allows empty submit, streams step 1 to auto-lecture, and extends step 2 seamlessly', (
    tester,
  ) async {
    _useTabletView(tester);
    final baseItem = AssistantChatItem(
      id: 'a1',
      text: '先看白板：\n$_baseBoardFence',
      reasoning: '',
      streaming: false,
      seq: 1,
    );
    final harness = ChatHarness(
      session: 's1',
      states: {
        's1': ChatState(loading: false, items: [baseItem]),
      },
    );

    await _pumpShell(tester, harness: harness);

    // Keep an existing composer draft to ensure direct follow-up never touches it.
    await tester.enterText(find.byType(TextField).first, '原有草稿不受影响');
    await tester.pump();

    // Open split whiteboard.
    await tester.tap(find.byKey(const ValueKey('chat-edu-board')));
    await pumpFrames(tester, 10);
    expect(find.byType(EduBoardPage), findsOneWidget);

    // Tap 追问 on step 1 -> compact floating popover appears.
    await tester.tap(find.byKey(const ValueKey('edu-card-ask-s1')));
    await pumpFrames(tester, 6);
    expect(find.byKey(const ValueKey('edu-board-followup-box')), findsOneWidget);
    expect(find.textContaining('第 1 步'), findsWidgets);

    // Leave input empty and tap right-side 开讲 -> direct send + waiting pill.
    await tester.tap(find.byKey(const ValueKey('edu-board-followup-submit')));
    await pumpFrames(tester, 6);

    expect(find.byKey(const ValueKey('edu-board-followup-box')), findsNothing);
    expect(find.byKey(const ValueKey('edu-board-followup-waiting')), findsOneWidget);

    final ctrl = harness.controllers['s1']!;
    expect(ctrl.sent, hasLength(1));
    final wire = ctrl.sent.single;
    expect(wire, contains('请把白板第 1 步「求切线斜率」再讲细一点'));
    expect(wire, contains('<dsh-note>'));
    expect(wire, contains('"from":"s1"'));
    expect(wire, contains('dsh-board-patch'));
    expect(_container(tester).read(composerQuoteProvider)['s1'], isNull);

    // Stream step 1 closed while step 2 is still open -> renders immediately and starts lecturing!
    ctrl.emit(
      ChatState(
        loading: false,
        running: true,
        items: [
          baseItem,
          AssistantChatItem(
            id: 'a2',
            text: _streamingPatchStep1Closed,
            reasoning: '',
            streaming: true,
            seq: 2,
          ),
        ],
      ),
    );
    await pumpFrames(tester, 8);

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('edu-board-followup-waiting')), findsNothing);
    expect(find.text('幂函数求导法则'), findsOneWidget);
    expect(find.text('暂停讲解'), findsOneWidget);

    // Stream step 2 completion -> extends active lecture without stopping playback.
    ctrl.emit(
      ChatState(
        loading: false,
        running: false,
        items: [
          baseItem,
          AssistantChatItem(
            id: 'a2',
            text: _streamingPatchTwoStepsComplete,
            reasoning: '',
            streaming: false,
            seq: 2,
          ),
        ],
      ),
    );
    await pumpFrames(tester, 8);

    expect(tester.takeException(), isNull);
    // Completing the fence must not reveal the next step before the player reaches it.
    expect(find.byKey(const ValueKey('board-card-b2')), findsNothing);
    expect(find.text('暂停讲解'), findsOneWidget);

    for (var tick = 0; tick < 100 && find.byKey(const ValueKey('board-card-b2')).evaluate().isEmpty; tick++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byKey(const ValueKey('board-card-b2')), findsOneWidget);

    // Cleanly close board so player timers cancel before teardown; original draft survives.
    await tester.tap(find.byKey(const ValueKey('edu-board-close')));
    await pumpFrames(tester, 10);
    expect(tester.widget<TextField>(find.byType(TextField).first).controller!.text, '原有草稿不受影响');
    expect(tester.takeException(), isNull);
  });

  testWidgets('quick follow-up preserves typed question and cancel closes cleanly without sending', (tester) async {
    _useTabletView(tester);
    final harness = ChatHarness(
      session: 's1',
      states: {
        's1': ChatState(
          loading: false,
          items: [
            AssistantChatItem(
              id: 'a1',
              text: _baseBoardFence,
              reasoning: '',
              streaming: false,
              seq: 1,
            ),
          ],
        ),
      },
    );

    await _pumpShell(tester, harness: harness);
    await tester.tap(find.byKey(const ValueKey('chat-edu-board')));
    await pumpFrames(tester, 10);

    // Open and cancel without sending.
    await tester.tap(find.byKey(const ValueKey('edu-card-ask-s1')));
    await pumpFrames(tester, 6);
    expect(find.byKey(const ValueKey('edu-board-followup-box')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edu-board-followup-close')));
    await pumpFrames(tester, 6);
    expect(find.byKey(const ValueKey('edu-board-followup-box')), findsNothing);
    expect(harness.controllers['s1']!.sent, isEmpty);

    // Reopen, type custom question, and tap right-side 开讲.
    await tester.tap(find.byKey(const ValueKey('edu-card-ask-s1')));
    await pumpFrames(tester, 6);
    await tester.enterText(find.byKey(const ValueKey('edu-board-followup-input')), '为什么指数 2 要提到前面？');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('edu-board-followup-submit')));
    await pumpFrames(tester, 6);

    final sent = harness.controllers['s1']!.sent;
    expect(sent, hasLength(1));
    expect(sent.single, contains('针对白板第 1 步「求切线斜率」：为什么指数 2 要提到前面？'));
    expect(sent.single, contains('"from":"s1"'));

    await tester.tap(find.byKey(const ValueKey('edu-board-close')));
    await pumpFrames(tester, 10);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone 390x844 full-screen board stays open on follow-up and auto-starts lecturing when patch streams', (
    tester,
  ) async {
    usePhoneView(tester);
    final baseItem = AssistantChatItem(
      id: 'a1',
      text: _baseBoardFence,
      reasoning: '',
      streaming: false,
      seq: 1,
    );
    final harness = ChatHarness(
      session: 's1',
      states: {
        's1': ChatState(loading: false, items: [baseItem]),
      },
    );

    await _pumpShell(tester, harness: harness);
    await tester.tap(find.byKey(const ValueKey('chat-edu-board')));
    await pumpFrames(tester, 10);
    expect(find.byType(EduBoardPage), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('edu-card-ask-s1')));
    await pumpFrames(tester, 6);
    expect(find.byKey(const ValueKey('edu-board-followup-box')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edu-board-followup-submit')));
    await pumpFrames(tester, 6);

    // Must remain inside the full-screen whiteboard without popping back to chat.
    expect(find.byType(EduBoardPage), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-board-followup-waiting')), findsOneWidget);

    final ctrl = harness.controllers['s1']!;
    ctrl.emit(
      ChatState(
        loading: false,
        running: true,
        items: [
          baseItem,
          AssistantChatItem(
            id: 'a2',
            text: _streamingPatchStep1Closed,
            reasoning: '',
            streaming: true,
            seq: 2,
          ),
        ],
      ),
    );
    await pumpFrames(tester, 8);

    expect(tester.takeException(), isNull);
    expect(find.byType(EduBoardPage), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-board-followup-waiting')), findsNothing);
    expect(find.text('幂函数求导法则'), findsOneWidget);
    // Narrow phone dock shows compact "暂停" label while lecturing is active.
    expect(find.text('暂停'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('edu-board-close')));
    await pumpFrames(tester, 10);
    expect(find.byType(EduBoardPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed follow-up retains the question and only permits one pending request', (tester) async {
    _useTabletView(tester);
    final doc = parseEduBoard(_baseBoardFence.replaceAll('```dsh-board', '').replaceAll('```', '').trim())!;
    final first = Completer<bool>();
    final questions = <String>[];
    await tester.pumpWidget(testApp(EduBoardPage(
      doc: doc,
      embedded: true,
      onFollowUp: (request) async {
        questions.add(request.question);
        if (questions.length == 1) return first.future;
        if (questions.length == 2) throw Exception('disconnected');
        return true;
      },
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-card-ask-s1')));
    await pumpFrames(tester, 10);
    final input = find.byKey(const ValueKey('edu-board-followup-input'));
    final send = find.byKey(const ValueKey('edu-board-followup-submit'));
    const question = '可以分步推导吗？';
    await tester.enterText(input, question);
    await tester.tap(send);
    await tester.pump();
    expect(tester.widget<TextField>(input).readOnly, isTrue);
    await tester.tap(send);
    expect(questions, [question]);
    first.complete(false);
    for (var attempt = 0; attempt < 2; attempt++) {
      await pumpFrames(tester, 8);
      expect(tester.widget<TextField>(input).controller!.text, question);
      expect(tester.widget<TextField>(input).readOnly, isFalse);
      expect(find.byKey(const ValueKey('edu-board-followup-waiting')), findsNothing);
      await tester.tap(send);
    }
    await pumpFrames(tester, 8);
    expect(questions, [question, question, question]);
    expect(input, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('lasso follow-up forwards region label through quick-ask box to onFollowUp', (tester) async {
    _useTabletView(tester);
    final doc = parseEduBoard(
      _baseBoardFence.replaceAll('```dsh-board', '').replaceAll('```', '').trim(),
    )!;
    EduBoardFollowUpRequest? submitted;

    await tester.pumpWidget(
      testApp(
        EduBoardPage(
          doc: doc,
          embedded: true,
          onFollowUp: (req) async {
            submitted = req;
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('tool-lasso')));
    await tester.pump();

    final cardRect = tester.getRect(find.byKey(const ValueKey('board-card-s1')));
    final center = Offset(cardRect.center.dx, cardRect.top + 68);
    final gesture = await tester.startGesture(center + const Offset(60, 0), pointer: 41);
    await tester.pump(const Duration(milliseconds: 16));
    const steps = 14;
    for (var i = 1; i <= steps; i++) {
      final angle = (i / steps) * math.pi * 2.0;
      await gesture.moveTo(center + Offset(60 * math.cos(angle), 24 * math.sin(angle)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('edu-board-lasso-followup')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu-board-followup-box')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('edu-board-followup-submit')));
    await pumpFrames(tester, 6);

    expect(submitted, isNotNull);
    expect(submitted!.steps.map((s) => s.id), ['s1']);
    expect(submitted!.question, isEmpty);
    expect(find.byKey(const ValueKey('edu-board-followup-waiting')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
