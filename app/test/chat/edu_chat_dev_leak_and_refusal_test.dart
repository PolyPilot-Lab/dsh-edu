// Verifies DSH-EDU chat engineering leak suppression (main & agent /export
// filtering, ThinkingPill STEM-safe/locale-aware CoT suppression + tap guard,
// TurnFootnote hiding across ChatList/AgentChatList/ReplayList, NoticeRow
// detail hiding) while preserving Pro/Dev behavior, plus granular
// DshCarrierRefusedException and gateway/protocol error mapping across zh & en.

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/attachments.dart' show DraftAttachment;
import 'package:dsh_app/state/chat_error_text.dart';
import 'package:dsh_app/state/commands_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/cot_translation_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/engine_error_text.dart';
import 'package:dsh_app/state/engine_settings_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/risk_notice_store.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/chat/agent/agent_commands.dart';
import 'package:dsh_app/ui/chat/agent_chat_list.dart';
import 'package:dsh_app/ui/chat/agent_chat_screen.dart';
import 'package:dsh_app/ui/chat/chat_rows.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/render/markdown_body.dart';
import 'package:dsh_app/ui/chat/widgets/notice_row.dart';
import 'package:dsh_app/ui/chat/widgets/stream_row.dart';
import 'package:dsh_app/ui/chat/widgets/thinking_pill.dart';
import 'package:dsh_app/ui/chat/widgets/turn_footnote.dart';
import 'package:dsh_app/ui/replay/replay_frame.dart';
import 'package:dsh_app/ui/replay/replay_list.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/harness.dart';
import 'support/run_info_fixture.dart';

const _englishCot =
    'The user wants me to solve x^2 - 4 = 0.\n'
    'First I will factor the polynomial and double-check both roots.';

const _internalProtocolCot =
    '先规划解题步骤，随后输出 ```dsh-board 代码块并原样填写 ledgerKey。';

class _TestRiskStore implements RiskNoticeStore {
  @override
  Future<bool> silenced(String id) async => false;

  @override
  Future<void> silence(String id) async {}
}

class _NoEngineSettings extends EngineSettingsController {
  @override
  Future<EngineSettings?> build() async => null;
}

class _FixedHost extends ActiveHostController {
  _FixedHost(this._host);
  final HostRef _host;
  @override
  HostRef build() => _host;
}

class _FixedChoice extends AgentBackendChoiceController {
  _FixedChoice(this._backend);
  final String? _backend;
  @override
  String? build() => _backend;
}

class _RecordingAgentChat extends AgentChatController {
  _RecordingAgentChat(this.initial);
  final AgentChatView initial;
  final sent = <String>[];

  @override
  AgentChatView build() {
    ref.keepAlive();
    return initial;
  }

  @override
  Future<bool> send(String text, {bool steer = false, List<DraftAttachment> images = const []}) async {
    sent.add(text);
    return true;
  }
}

AgentChatView _agentView() => AgentChatView(
  backendId: 'claude',
  capabilities: const AgentSessionCapabilities(
    commands: [
      AgentCommand(name: 'export', description: 'Export session log as ZIP'),
      AgentCommand(name: 'EXPORT', description: 'Uppercase export alias'),
      AgentCommand(name: 'review', description: 'Review changes'),
      AgentCommand(name: 'memory', description: 'Inspect memory'),
    ],
  ),
);

void main() {
  setUpAll(loadTestFonts);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppLocale.use(AppLocale.zhCN);
  });

  tearDown(() => AppLocale.use(AppLocale.zhCN));

  group('Slash command EDU /export & /terminal filtering', () {
    test('main chat appSlashCommands & mergeSlashCommands hide /export in EDU and keep it in Pro/Dev', () {
      final eduApp = appSlashCommands(edu: true);
      expect(eduApp.any((c) => c.name == 'export'), isFalse);
      expect(eduApp.any((c) => c.name == 'terminal'), isFalse);
      expect(eduApp.any((c) => c.name == 'features'), isFalse);
      expect(eduApp.firstWhere((c) => c.name == 'new').label, appL10n.eduCommandNewLabel);

      final eduMerged = mergeSlashCommands(
        const [SlashCommand(name: 'export', label: 'export', description: 'Export')],
        edu: true,
      );
      expect(eduMerged.any((c) => c.name == 'export'), isFalse);

      final proApp = appSlashCommands(edu: false);
      expect(proApp.any((c) => c.name == 'export'), isTrue);
      expect(proApp.any((c) => c.name == 'terminal'), isTrue);
      expect(proApp.any((c) => c.name == 'features'), isTrue);
    });

    test('agentSlashCommands filters /export and /terminal in EDU while keeping Pro/Dev parity', () {
      final eduCommands = agentSlashCommands(appL10n, _agentView(), agent: 'Claude', edu: true);
      expect(eduCommands.any((c) => c.name.toLowerCase() == 'export'), isFalse);
      expect(eduCommands.any((c) => c.name == 'terminal'), isFalse);
      expect(eduCommands.any((c) => c.name == 'review'), isTrue);
      expect(eduCommands.any((c) => c.name == 'memory'), isTrue);

      expect(isEduHiddenAgentCommand('/export'), isTrue);
      expect(isEduHiddenAgentCommand('/EXPORT out.zip'), isTrue);
      expect(isEduHiddenAgentCommand('/terminal'), isTrue);
      expect(isEduHiddenAgentCommand('/review'), isFalse);

      final proCommands = agentSlashCommands(appL10n, _agentView(), agent: 'Claude', edu: false);
      final exportCmd = proCommands.where((c) => c.name == 'export').toList();
      expect(exportCmd, hasLength(1));
      expect(exportCmd.single.label, appL10n.agentCmdExport);
      expect(agentSlashIcon(exportCmd.single), AppIcons.exportLog);
      expect(proCommands.any((c) => c.name == 'terminal'), isTrue);
    });

    testWidgets('AgentChatScreen wires eduEditionProvider and blocks manual /export in EDU', (tester) async {
      usePhoneView(tester);
      Future<void> pumpAgent(bool edu, _RecordingAgentChat controller) async {
        await tester.pumpWidget(
          testApp(
            const AgentChatScreen(),
            overrides: [
              eduEditionProvider.overrideWithValue(edu),
              activeHostProvider.overrideWith(() => _FixedHost(HostRef.local)),
              activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(fakeConnection)),
              localConnectionProvider.overrideWith(NoLocalEngine.new),
              sessionsProvider.overrideWith(() => FakeSessions()),
              engineSettingsProvider.overrideWith(_NoEngineSettings.new),
              agentBackendsProvider.overrideWith((ref) async => null),
              agentBackendChoiceProvider.overrideWith(() => _FixedChoice('claude')),
              agentChatProvider.overrideWith(() => controller),
              settingsProvider.overrideWith(() => TestSettings()),
              riskNoticeStoreProvider.overrideWithValue(_TestRiskStore()),
            ],
          ),
        );
        await pumpFrames(tester, 4);
      }

      final eduController = _RecordingAgentChat(_agentView());
      await pumpAgent(true, eduController);
      await tester.enterText(find.byType(TextField), '/export');
      await pumpFrames(tester, 2);
      expect(find.text('${appL10n.agentCmdExport}  /export', findRichText: true), findsNothing);
      expect(find.text(appL10n.activitySlashNoMatch), findsOneWidget);
      await tester.tap(find.byIcon(AppIcons.send));
      await pumpFrames(tester, 4);
      expect(eduController.sent, isEmpty);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      final proController = _RecordingAgentChat(_agentView());
      await pumpAgent(false, proController);
      await tester.enterText(find.byType(TextField), '/export');
      await pumpFrames(tester, 2);
      expect(find.text('${appL10n.agentCmdExport}  /export', findRichText: true), findsOneWidget);
      await tester.tap(find.byIcon(AppIcons.send));
      await pumpFrames(tester, 4);
      expect(proController.sent, ['/export']);
    });
  });

  group('ThinkingPill EDU CoT suppression, STEM safety & performance', () {
    test('suppresses raw English and all internal protocol markers in zh EDU mode', () {
      expect(isEduSuppressedReasoning(_englishCot), isTrue);
      expect(isEduSuppressedReasoning('**Thinking Process:**\n1. 先分析题目'), isTrue);
      expect(isEduSuppressedReasoning(_internalProtocolCot), isTrue);
      for (final leaked in const [
        '先构思讲解结构，再输出 dsh-board 块给学生看。',
        '用 `dsh-board` 展示第一步推导过程。',
        '用 dsh-board-stream 流式输出讲解步骤。',
        '这一步只发一个 dsh-board-patch 局部更新即可。',
        '插入 dsh-board-cue 引导视线聚焦到顶点。',
        '这里改用 dsh-ui 卡片或者 dsh-app 交互组件呈现。',
        '把隐藏提示写进 <dsh-note> 中。',
        '不要在移动端调用 ledger.mjs 或 my_ledgerKey 记录。',
        '下划线形式 edu_board 与 dsh-board_v2 也不能露给学生。',
        '技能目录在 \$DSH_HOME 下，遵循 SKILL.MD 和 dsh-edu 约定。',
        '先用 verify-math 验算，再按 edu-practice / edu-source / edu-board 分流。',
        '记录状态 independent_pass、assisted_or_gap 或 needs_review 到 session-ledger。',
        '按 edu-director 与 edu-opt 规则组织。',
        '这一步只需发送 {"op":"branch_from","boardId":"c1","parentStepId":"s2","atPhrase":"顶点"} 即可。',
      ]) {
        expect(isEduSuppressedReasoning(leaked), isTrue, reason: leaked);
        expect(thinkingPreview(leaked, edu: true), isEmpty, reason: leaked);
        // Internal protocol tokens stay suppressed in English locale too.
        expect(isEduSuppressedReasoning(leaked, localeName: 'en'), isTrue, reason: 'en: $leaked');
      }

      expect(thinkingPreview(_englishCot, edu: true), isEmpty);
      expect(thinkingPreview(_englishCot), 'The user wants me to solve x^2 - 4 = 0.');
      expect(thinkingPreview(_englishCot, edu: false), 'The user wants me to solve x^2 - 4 = 0.');
    });

    test('preserves legitimate Chinese STEM, CS, Greek, LaTeX, and English-reading reasoning', () {
      for (final validStem in const [
        '先理清已知条件，再分步推导结论。',
        '先设方程两根为 x₁、x₂，由韦达定理得 x₁ + x₂ = 5，再代入判别式验证。',
        '求 det(A) = ad - bc',
        '求 det(A) = ad - bc\n按定义展开二阶行列式。',
        '求 sin(x) + cos(x) = 0 的通解\n利用辅助角公式化简。',
        '**sin(x) + cos(x) = 1 的化简**',
        '设 x = 1, y = 2，代入原方程检验。',
        '分析 `def fib(n): return n` 的递归边界条件。',
        '设方程两根为 αβ，结合 Δθ 分析趋势。',
        r'由 $\int f(x) dx = F(x) + C$ 得原函数关系。',
        r'求 $\lim_{x \to 0} \frac{\sin x}{x} = 1$',
        '**O(n log n) 分析**\n归并排序每层耗时线性。',
        '**H2SO4 + NaOH -> Na2SO4 + H2O**\n酸碱中和反应配平。',
        '**DNA mRNA tRNA 转录**\n核糖体按密码子翻译。',
        '**Newton-Raphson Method 迭代**\n先选定初值，按牛顿迭代法逐步逼近根。',
        '先分析这句英文阅读：\nAlthough the economy grew rapidly, inequality persisted.\n这里 although 引导让步状语从句，主句强调不平等持续。',
        '分析助词 は 和 が 的用法，区分主语与主题。',
      ]) {
        expect(isEduSuppressedReasoning(validStem, localeName: 'zh'), isFalse, reason: validStem);
        expect(thinkingPreview(validStem, edu: true, localeName: 'zh'), isNotEmpty, reason: validStem);
      }
    });

    test('respects English locale without suppressing clean English reasoning', () {
      expect(isEduSuppressedReasoning(_englishCot, localeName: 'en'), isFalse);
      expect(
        thinkingPreview(_englishCot, edu: true, localeName: 'en'),
        'The user wants me to solve x^2 - 4 = 0.',
      );
      expect(isEduSuppressedReasoning('先理清已知条件，再分步推导结论。', localeName: 'en'), isTrue);
      expect(isEduSuppressedReasoning("Translate '你好' into English carefully.", localeName: 'en'), isFalse);
    });

    test('stripInlineCodeSpans and isEduSuppressedReasoning run in bounded linear time on unmatched backticks', () {
      final adversarial = StringBuffer();
      for (var i = 1; i <= 120; i++) {
        adversarial
          ..write('`' * i)
          ..write('先分析第 $i 步推导，');
      }
      final payload = adversarial.toString();
      final sw = Stopwatch()..start();
      final stripped = stripInlineCodeSpans(payload);
      expect(stripped, contains('先分析第 1 步推导'));
      expect(isEduSuppressedReasoning(payload), isFalse);
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(250));
    });

    testWidgets('EDU mode suppresses English/protocol CoT while preserving pure Chinese preview and ticker', (
      tester,
    ) async {
      const chineseMath = '求 det(A) = ad - bc\n按定义展开二阶行列式。';
      await tester.pumpWidget(
        testApp(
          const Scaffold(
            body: Column(
              children: [
                ThinkingPill(key: ValueKey('active-en'), reasoning: _englishCot, active: true, streaming: true),
                ThinkingPill(key: ValueKey('done-en'), reasoning: _englishCot),
                ThinkingPill(key: ValueKey('marker'), reasoning: _internalProtocolCot),
                ThinkingPill(key: ValueKey('active-zh'), reasoning: chineseMath, active: true, streaming: true),
                ThinkingPill(key: ValueKey('done-zh'), reasoning: chineseMath),
              ],
            ),
          ),
          overrides: [eduEditionProvider.overrideWithValue(true)],
        ),
      );
      await pumpFrames(tester, 4);

      expect(find.textContaining('The user wants'), findsNothing);
      expect(find.textContaining('ledgerKey'), findsNothing);
      expect(find.textContaining('dsh-board'), findsNothing);
      expect(find.text('正在整理思路'), findsOneWidget);
      expect(find.text('思路已整理'), findsNWidgets(2));
      // Pure Chinese STEM reasoning keeps live ticker + collapsed preview.
      expect(find.byType(ThinkingTicker), findsOneWidget);
      expect(find.text('求 det(A) = ad - bc'), findsOneWidget);
    });

    testWidgets('EDU suppressed rows cannot be expanded or retain a previously open body', (tester) async {
      Future<void> show(String text, {bool active = false}) => tester.pumpWidget(
        testApp(Scaffold(body: ThinkingPill(reasoning: text, edu: true, active: active, streaming: active))),
      );

      await show(_englishCot);
      await tester.tap(find.byType(ThinkingLabel));
      await pumpFrames(tester, 6);
      expect(find.byType(MarkdownBody), findsNothing);
      expect(find.byType(StreamChevron), findsNothing);
      expect(tester.widget<StreamRowFrame>(find.byType(StreamRowFrame)).onTap, isNull);

      await show('先理清已知条件。');
      await tester.tap(find.byType(ThinkingLabel));
      await pumpFrames(tester, 6);
      expect(find.byType(MarkdownBody), findsOneWidget);
      await show(_internalProtocolCot);
      expect(find.byType(MarkdownBody), findsNothing);
      expect(find.byType(ThinkingTicker), findsNothing);
      expect(find.text('思路已整理'), findsOneWidget);

      await show('先规划解题步骤，', active: true);
      expect(find.byType(ThinkingTicker), findsOneWidget);
      await show(_internalProtocolCot, active: true);
      expect(find.byType(ThinkingTicker), findsNothing);
      expect(find.text('正在整理思路'), findsOneWidget);
    });

    testWidgets('EDU English locale shows clean English CoT and localizes protocol suppression via ARB', (
      tester,
    ) async {
      AppLocale.use(AppLocale.en);
      await tester.pumpWidget(
        testApp(
          const Scaffold(
            body: Column(
              children: [
                ThinkingPill(key: ValueKey('en-ok'), reasoning: _englishCot),
                ThinkingPill(key: ValueKey('proto-active'), reasoning: _internalProtocolCot, active: true, streaming: true),
                ThinkingPill(key: ValueKey('proto-done'), reasoning: _internalProtocolCot),
              ],
            ),
          ),
          overrides: [eduEditionProvider.overrideWithValue(true)],
        ),
      );
      await pumpFrames(tester, 4);

      expect(find.text('The user wants me to solve x^2 - 4 = 0.'), findsOneWidget);
      expect(find.textContaining('dsh-board'), findsNothing);
      expect(find.textContaining('ledgerKey'), findsNothing);
      expect(find.text('Organizing thoughts…'), findsOneWidget);
      expect(find.text('Thoughts ready'), findsOneWidget);
    });

    testWidgets('Pro/Dev mode preserves raw English CoT preview and live ticker', (tester) async {
      await tester.pumpWidget(
        testApp(
          const Scaffold(
            body: Column(
              children: [
                ThinkingPill(key: ValueKey('active'), reasoning: _englishCot, active: true, streaming: true),
                ThinkingPill(key: ValueKey('done'), reasoning: _englishCot),
              ],
            ),
          ),
          overrides: [eduEditionProvider.overrideWithValue(false)],
        ),
      );
      await pumpFrames(tester, 4);

      expect(find.byType(ThinkingTicker), findsOneWidget);
      expect(find.text('The user wants me to solve x^2 - 4 = 0.'), findsOneWidget);
      expect(find.text('正在整理思路'), findsNothing);
      expect(find.text('思路已整理'), findsNothing);
    });
  });

  group('TurnFootnote & NoticeRow EDU hiding', () {
    test('TurnFootnote.variants returns empty in EDU and full telemetry in Pro/Dev', () {
      final trace = runInfoState(finished: true).turns.single;
      expect(TurnFootnote.variants(trace, edu: true), isEmpty);
      expect(TurnFootnote.variants(trace, edu: false).first, '1 分 23 秒 · 5 步 · 80.1K tokens · 117 tokens/秒');
      final userRow = UserRow(UserChatItem(seq: 1, text: 'hi', images: const [], files: const [], time: DateTime(2026)));
      expect(replayGapBefore(TurnFootnoteRow(trace), userRow, edu: true), 0);
      expect(replayGapBefore(TurnFootnoteRow(trace), userRow, edu: false), 4);
    });

    testWidgets('ChatScreen, AgentChatList, and ReplayList hide TurnFootnote in EDU and restore in Pro/Dev', (
      tester,
    ) async {
      usePhoneView(tester);
      mockClipboard(tester);
      final finished = runInfoState(finished: true);

      // 1. ChatScreen
      final eduHarness = ChatHarness(
        session: 's1',
        states: {'s1': finished},
        extra: [eduEditionProvider.overrideWithValue(true)],
      );
      await tester.pumpWidget(testApp(const ChatScreen(), overrides: eduHarness.overrides));
      await pumpFrames(tester, 8);
      expect(find.byType(TurnFootnote), findsNothing);
      expect(find.textContaining('1 分 23 秒'), findsNothing);
      expect(find.textContaining('tokens'), findsNothing);

      final proHarness = ChatHarness(
        session: 's1',
        states: {'s1': finished},
        extra: [eduEditionProvider.overrideWithValue(false)],
      );
      await tester.pumpWidget(testApp(const ChatScreen(), overrides: proHarness.overrides));
      await pumpFrames(tester, 8);
      expect(find.byType(TurnFootnote), findsOneWidget);
      expect(tester.getSize(find.byType(TurnFootnote)).height, greaterThanOrEqualTo(36));
      expect(find.textContaining('1 分 23 秒'), findsOneWidget);

      // 2. AgentChatList
      for (final edu in [true, false]) {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.pumpWidget(
          testApp(
            Scaffold(
              body: AgentChatList(
                items: finished.items,
                turns: finished.turns,
                running: false,
                scrollable: false,
              ),
            ),
            overrides: [
              eduEditionProvider.overrideWithValue(edu),
              settingsProvider.overrideWith(() => TestSettings()),
            ],
          ),
        );
        await pumpFrames(tester, 4);
        expect(find.byType(TurnFootnote), edu ? findsNothing : findsOneWidget);
      }

      // 3. ReplayList
      final frame = ReplayFrame(
        items: finished.items,
        turns: finished.turns,
        commands: const [],
        todos: null,
        goal: null,
        running: false,
        visible: finished.items.length,
      );
      for (final edu in [true, false]) {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.pumpWidget(
          testApp(
            Scaffold(
              body: ReplayList(frame: frame, topInset: 0, bottomInset: 0, live: false),
            ),
            overrides: [
              eduEditionProvider.overrideWithValue(edu),
              settingsProvider.overrideWith(() => TestSettings()),
            ],
          ),
        );
        await pumpFrames(tester, 4);
        expect(find.byType(TurnFootnote), edu ? findsNothing : findsOneWidget);
      }
    });

    testWidgets('NoticeRow suppresses expandable raw failure details in EDU and preserves them in Pro/Dev', (
      tester,
    ) async {
      const errorNotice = NoticeChatItem(
        seq: 1,
        kind: 'error',
        text: 'turn failed',
        failure: LlmFailure(code: 'INTERNAL_SERVER_ERROR', message: 'EACCES /root/secret/config'),
      );

      await tester.pumpWidget(
        testApp(
          const Scaffold(body: NoticeRow(item: errorNotice)),
          overrides: [eduEditionProvider.overrideWithValue(true)],
        ),
      );
      await pumpFrames(tester, 2);
      expect(tester.widget<StreamRowFrame>(find.byType(StreamRowFrame)).onTap, isNull);
      await tester.tap(find.byType(StreamRowFrame));
      await pumpFrames(tester, 4);
      expect(find.textContaining('EACCES'), findsNothing);
      expect(find.textContaining('/root/secret'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      await tester.pumpWidget(
        testApp(
          const Scaffold(body: NoticeRow(item: errorNotice)),
          overrides: [eduEditionProvider.overrideWithValue(false)],
        ),
      );
      await pumpFrames(tester, 2);
      expect(tester.widget<StreamRowFrame>(find.byType(StreamRowFrame)).onTap, isNotNull);
      await tester.tap(find.byType(StreamRowFrame));
      await pumpFrames(tester, 4);
      expect(find.textContaining('EACCES /root/secret/config'), findsOneWidget);
    });
  });

  group('DshCarrierRefusedException & gateway/protocol error granularity', () {
    const expectedRefusals = {
      'zh': {
        'ACCOUNT_AUTH_REQUIRED': '登录状态已失效，请重新登录',
        'CONNECTION_REPLACED': '连接已在其他设备接管，请重新连接',
        'HARNESS_VERSION_INCOMPATIBLE': '主机引擎或远程插件版本不兼容，请更新主机或应用后再试',
        'PEER_IDENTITY_MISMATCH': '目标设备身份已变化，请重新确认后再连接',
      },
      'en': {
        'ACCOUNT_AUTH_REQUIRED': 'Sign-in expired. Please sign in again.',
        'CONNECTION_REPLACED': 'Connection was taken over on another device. Please reconnect.',
        'HARNESS_VERSION_INCOMPATIBLE':
            'Host engine or remote plugin version is incompatible. Please update the host or app and try again.',
        'PEER_IDENTITY_MISMATCH': 'Device identity changed. Please verify and reconnect.',
      },
    };

    const expectedGatewayChat = {
      'zh': {
        'gateway/bad-request': '发送失败：请求内容格式有误，请调整后重试',
        'gateway/internal': '发送失败：服务内部暂时出错，请稍后重试',
        'credential/rejected': '发送失败：该 Key 由引擎启动环境提供，此处不可修改',
        'protocol': '发送失败：收到无法识别的响应，请重试或更新应用',
      },
      'en': {
        'gateway/bad-request': 'Send failed: The request format was invalid. Please adjust and try again.',
        'gateway/internal': 'Send failed: The service ran into an internal issue. Please try again later.',
        'credential/rejected': 'Send failed: Provided by the engine’s environment; can’t edit here',
        'protocol': 'Send failed: Received an unrecognized response. Please try again or update the app.',
      },
    };

    for (final locale in [AppLocale.zhCN, AppLocale.en]) {
      final lang = locale.languageCode;
      test('maps each DshCarrierRefusedException code to its exact semantic ARB reason in $lang', () {
        AppLocale.use(locale);
        final expected = expectedRefusals[lang]!;
        final action = lang == 'en' ? 'Send failed' : '发送失败';
        for (final entry in expected.entries) {
          final error = DshCarrierRefusedException(entry.key, 'SECRET_RAW_DETAIL_${entry.key}');
          final reason = engineErrorReason(error);
          expect(reason, entry.value, reason: '${entry.key} ($lang)');
          expect(reason, isNot(contains('SECRET_RAW_DETAIL')));
          expect(reason, isNot(contains(entry.key)));

          final chat = chatError(error, action: action);
          expect(chat.text, appL10n.stateActionReason(action, entry.value));
          expect(chat.text, isNot(contains('SECRET_RAW_DETAIL')));
          expect(chat.detail, contains(entry.key));
          expect(chatFailureCategory(error), 'carrier_refused');
        }

        // Unknown carrier refusal codes and HTTP 401/403 retain the auth fallback.
        expect(
          engineErrorReason(const DshCarrierRefusedException('UNKNOWN_CODE', 'secret')),
          appL10n.stateEngineAuthFailed,
        );
        expect(engineErrorReason(const DshHttpException(401, 'secret')), appL10n.stateEngineAuthFailed);
        expect(engineErrorReason(const DshHttpException(403, 'secret')), appL10n.stateEngineAuthFailed);
      });

      test('maps gateway/bad-request, gateway/internal, credential/rejected and DshProtocolException in $lang', () {
        AppLocale.use(locale);
        final action = lang == 'en' ? 'Send failed' : '发送失败';
        final expected = expectedGatewayChat[lang]!;
        final cases = <(String, Object)>[
          ('gateway/bad-request', const DshRemoteException('gateway/bad-request', 'SECRET_BAD_REQ')),
          ('gateway/internal', const DshRemoteException('gateway/internal', 'SECRET_INTERNAL')),
          ('credential/rejected', const DshRemoteException('credential/rejected', 'SECRET_CRED')),
          ('protocol', const DshProtocolException('SECRET_PROTO')),
        ];

        for (final (key, error) in cases) {
          final mapped = chatError(error, action: action);
          expect(mapped.text, expected[key], reason: '$key ($lang)');
          expect(mapped.text, isNot(contains('SECRET_')));
          expect(mapped.detail, contains('SECRET_'));
        }

        // Settings/provider/login consumers rely on engineErrorReason staying null for these.
        expect(engineErrorReason(const DshRemoteException('gateway/internal', 'raw')), isNull);
        expect(engineErrorReason(const DshRemoteException('credential/rejected', 'raw')), isNull);
        expect(chatFailureCategory(const DshProtocolException('raw')), 'protocol');
        expect(chatFailureCode(const DshRemoteException('gateway/internal', 'raw')), ' code=gateway/internal');
      });
    }
  });
}
