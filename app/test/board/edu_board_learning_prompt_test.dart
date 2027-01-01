import 'dart:async';

import 'package:dsh_app/board/edu_board_intent.dart';
import 'package:dsh_app/state/adaptive_layout_state.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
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

Future<void> _pumpShell(
  WidgetTester tester, {
  required ChatHarness harness,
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
        ...harness.overrides,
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

  group('3-second auto-whiteboard prompt & 3-open fallback', () {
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
      expect(harness.controllers['s1']!.sent, ['我想学傅里叶变换']);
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
