// Verifies DSH-EDU chat engineering leak suppression (agent /export filtering,
// ThinkingPill English/internal CoT preview suppression, TurnFootnote hiding)
// while preserving Pro/Dev behavior, plus granular DshCarrierRefusedException
// and gateway/protocol error mapping across Chinese and English locales.

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/chat_error_text.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/engine_error_text.dart';
import 'package:dsh_app/ui/chat/agent/agent_commands.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/render/markdown_body.dart';
import 'package:dsh_app/ui/chat/widgets/stream_row.dart';
import 'package:dsh_app/ui/chat/widgets/thinking_pill.dart';
import 'package:dsh_app/ui/chat/widgets/turn_footnote.dart';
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

void main() {
  setUpAll(loadTestFonts);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppLocale.use(AppLocale.zhCN);
  });

  tearDown(() => AppLocale.use(AppLocale.zhCN));

  group('agent_commands EDU /export filter', () {
    AgentChatView makeView() => AgentChatView(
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

    test('filters out /export in EDU mode while keeping other agent commands', () {
      final eduContainer = ProviderContainer(overrides: [eduEditionProvider.overrideWithValue(true)]);
      addTearDown(eduContainer.dispose);
      final commands = agentSlashCommands(
        appL10n,
        makeView(),
        agent: 'Claude',
        edu: eduContainer.read(eduEditionProvider),
      );
      expect(commands.any((c) => c.name.toLowerCase() == 'export'), isFalse);
      expect(commands.any((c) => c.name == 'review'), isTrue);
      expect(commands.any((c) => c.name == 'memory'), isTrue);
    });

    test('preserves /export in Pro/Dev mode when edu is false', () {
      final proContainer = ProviderContainer(overrides: [eduEditionProvider.overrideWithValue(false)]);
      addTearDown(proContainer.dispose);
      final commands = agentSlashCommands(
        appL10n,
        makeView(),
        agent: 'Claude',
        edu: proContainer.read(eduEditionProvider),
      );
      final exportCmd = commands.where((c) => c.name == 'export').toList();
      expect(exportCmd, hasLength(1));
      expect(exportCmd.single.label, appL10n.agentCmdExport);
      expect(agentSlashIcon(exportCmd.single), AppIcons.exportLog);
    });
  });

  group('ThinkingPill EDU CoT preview suppression', () {
    test('thinkingPreview suppresses raw English and internal-protocol CoT only in EDU mode', () {
      expect(isEduSuppressedReasoning(_englishCot), isTrue);
      expect(isEduSuppressedReasoning('**Thinking Process:**\n1. 先分析题目'), isTrue);
      expect(isEduSuppressedReasoning(_internalProtocolCot), isTrue);
      for (final leaked in const [
        '先构思讲解结构，再输出 dsh-board 块给学生看。',
        '用 `dsh-board` 展示第一步推导过程。',
        '这一步只发一个 dsh-board-patch 局部更新即可。',
        '用 `dsh-board-patch` 补画辅助线。',
        '插入 dsh-board-cue 引导视线聚焦到顶点。',
        '用 `dsh-board-cue` 高亮关键等式。',
        '这里改用 dsh-ui 卡片或者 `dsh-ui` 表格呈现。',
        '把隐藏提示写进 <dsh-note> 或 `dsh-note` 中。',
        '不要在移动端调用 ledger.mjs 或 `ledger.mjs` 记录。',
      ]) {
        expect(isEduSuppressedReasoning(leaked), isTrue, reason: leaked);
        expect(thinkingPreview(leaked, edu: true), isEmpty, reason: leaked);
      }
      const pureChineseMath = '先设方程两根为 x₁、x₂，由韦达定理得 x₁ + x₂ = 5，再代入判别式验证。';
      expect(isEduSuppressedReasoning('先理清已知条件，再分步推导结论。'), isFalse);
      expect(isEduSuppressedReasoning(pureChineseMath), isFalse);
      expect(thinkingPreview(pureChineseMath, edu: true), pureChineseMath);

      expect(thinkingPreview(_englishCot, edu: true), isEmpty);
      expect(thinkingPreview(_internalProtocolCot, edu: true), isEmpty);
      expect(thinkingPreview(_englishCot), 'The user wants me to solve x^2 - 4 = 0.');
      expect(thinkingPreview(_englishCot, edu: false), 'The user wants me to solve x^2 - 4 = 0.');
    });

    testWidgets('EDU mode suppresses collapsed English CoT preview and active ticker with calm copy', (tester) async {
      await tester.pumpWidget(
        testApp(
          const Scaffold(
            body: Column(
              children: [
                ThinkingPill(key: ValueKey('active'), reasoning: _englishCot, active: true, streaming: true),
                ThinkingPill(key: ValueKey('done'), reasoning: _englishCot),
                ThinkingPill(key: ValueKey('marker'), reasoning: _internalProtocolCot),
              ],
            ),
          ),
          overrides: [eduEditionProvider.overrideWithValue(true)],
        ),
      );
      await pumpFrames(tester, 4);

      expect(find.textContaining('The user wants'), findsNothing);
      expect(find.textContaining('factor the polynomial'), findsNothing);
      expect(find.textContaining('ledgerKey'), findsNothing);
      expect(find.textContaining('dsh-board'), findsNothing);
      expect(find.byType(ThinkingTicker), findsNothing);
      expect(find.text('正在整理思路'), findsOneWidget);
      expect(find.text('思路已整理'), findsNWidgets(2));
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

    testWidgets('EDU mode calm copy follows English locale', (tester) async {
      AppLocale.use(AppLocale.en);
      await tester.pumpWidget(
        testApp(
          const Scaffold(
            body: Column(
              children: [
                ThinkingPill(reasoning: _englishCot, active: true, streaming: true),
                ThinkingPill(reasoning: _englishCot),
              ],
            ),
          ),
          overrides: [eduEditionProvider.overrideWithValue(true)],
        ),
      );
      await pumpFrames(tester, 4);

      expect(find.textContaining('The user wants'), findsNothing);
      expect(find.byType(ThinkingTicker), findsNothing);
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

  group('TurnFootnote EDU telemetry hiding', () {
    test('variants returns empty in EDU mode and full telemetry in Pro/Dev mode', () {
      final trace = runInfoState(finished: true).turns.single;
      expect(TurnFootnote.variants(trace, edu: true), isEmpty);
      expect(TurnFootnote.variants(trace, edu: false).first, '1 分 23 秒 · 5 步 · 80.1K tokens · 117 tokens/秒');
    });

    testWidgets('TurnFootnote hides telemetry in EDU mode and shows it in Pro/Dev mode', (tester) async {
      final trace = runInfoState(finished: true).turns.single;

      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: TurnFootnote(trace: trace, edu: true, onTap: () {}),
          ),
        ),
      );
      await tester.pump();
      expect(tester.getSize(find.byType(TurnFootnote)), Size.zero);
      expect(find.textContaining('秒'), findsNothing);
      expect(find.textContaining('tokens'), findsNothing);
      expect(find.byIcon(AppIcons.disclosure), findsNothing);

      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: TurnFootnote(trace: trace, edu: false, onTap: () {}),
          ),
        ),
      );
      await tester.pump();
      expect(tester.getSize(find.byType(TurnFootnote)).height, greaterThanOrEqualTo(36));
      expect(find.textContaining('1 分 23 秒'), findsOneWidget);
      expect(find.byIcon(AppIcons.disclosure), findsOneWidget);
    });

    testWidgets('ChatScreen hides TurnFootnote telemetry when eduEditionProvider is true and restores when false', (
      tester,
    ) async {
      usePhoneView(tester);
      mockClipboard(tester);
      final finished = runInfoState(finished: true);

      final eduHarness = ChatHarness(
        session: 's1',
        states: {'s1': finished},
        extra: [eduEditionProvider.overrideWithValue(true)],
      );
      await tester.pumpWidget(testApp(const ChatScreen(), overrides: eduHarness.overrides));
      await pumpFrames(tester, 8);
      expect(find.byType(TurnFootnote), findsOneWidget);
      expect(tester.getSize(find.byType(TurnFootnote)), Size.zero);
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
    });
  });

  group('DshCarrierRefusedException & gateway/protocol error granularity', () {
    const refusalCodes = [
      'ACCOUNT_AUTH_REQUIRED',
      'CONNECTION_REPLACED',
      'HARNESS_VERSION_INCOMPATIBLE',
      'PEER_IDENTITY_MISMATCH',
    ];

    for (final locale in [AppLocale.zhCN, AppLocale.en]) {
      test('distinguishes all 4 DshCarrierRefusedException codes in ${locale.languageCode}', () {
        AppLocale.use(locale);
        final reasons = <String, String>{};
        for (final code in refusalCodes) {
          final error = DshCarrierRefusedException(code, 'SECRET_RAW_DETAIL_$code');
          final reason = engineErrorReason(error);
          expect(reason, isNotNull, reason: code);
          expect(reason, isNot(appL10n.stateEngineAuthFailed), reason: '$code must not collapse to generic auth');
          expect(reason, isNot(contains('SECRET_RAW_DETAIL')));
          expect(reason, isNot(contains(code)));
          expect(reason, isNot(matches(RegExp(r'[A-Za-z]+(?:Exception|Error)'))));
          reasons[code] = reason!;

          final chat = chatError(error, action: locale == AppLocale.en ? 'Send failed' : '发送失败');
          expect(chat.text, contains(reason));
          expect(chat.text, isNot(contains('SECRET_RAW_DETAIL')));
          expect(chat.detail, contains(code));
          expect(chatFailureCategory(error), 'carrier_refused');
        }
        expect(reasons.values.toSet(), hasLength(refusalCodes.length));

        // Unknown carrier refusal codes and HTTP 401/403 retain the auth fallback.
        expect(
          engineErrorReason(const DshCarrierRefusedException('UNKNOWN_CODE', 'secret')),
          appL10n.stateEngineAuthFailed,
        );
        expect(engineErrorReason(const DshHttpException(401, 'secret')), appL10n.stateEngineAuthFailed);
        expect(engineErrorReason(const DshHttpException(403, 'secret')), appL10n.stateEngineAuthFailed);
      });

      test('maps gateway/bad-request, gateway/internal, credential/rejected and DshProtocolException in ${locale.languageCode}', () {
        AppLocale.use(locale);
        final action = locale == AppLocale.en ? 'Send failed' : '发送失败';
        final errors = <Object>[
          const DshRemoteException('gateway/bad-request', 'SECRET_BAD_REQ'),
          const DshRemoteException('gateway/internal', 'SECRET_INTERNAL'),
          const DshRemoteException('credential/rejected', 'SECRET_CRED'),
          const DshProtocolException('SECRET_PROTO'),
        ];

        final texts = <String>{};
        for (final error in errors) {
          final mapped = chatError(error, action: action);
          expect(mapped.text, isNot(action), reason: '$error must carry a recovery reason');
          expect(mapped.text, isNot(contains('SECRET_')));
          expect(mapped.text, isNot(matches(RegExp(r'[A-Za-z]+(?:Exception|Error)'))));
          expect(mapped.detail, contains('SECRET_'));
          texts.add(mapped.text);
        }
        expect(texts, hasLength(errors.length));

        // Settings/provider/login consumers rely on engineErrorReason staying null for these.
        expect(engineErrorReason(const DshRemoteException('gateway/internal', 'raw')), isNull);
        expect(engineErrorReason(const DshRemoteException('credential/rejected', 'raw')), isNull);
        expect(chatFailureCategory(const DshProtocolException('raw')), 'protocol');
        expect(chatFailureCode(const DshRemoteException('gateway/internal', 'raw')), ' code=gateway/internal');
      });
    }
  });
}
