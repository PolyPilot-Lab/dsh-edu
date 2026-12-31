// The Mac picker can choose a Codex model before opening the first thread.
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/agent_model_catalog.dart';
import 'package:dsh_app/state/agent_settings_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/model_channels_state.dart';
import 'package:dsh_app/ui/chat/agent/agent_model_sheet.dart';
import 'package:dsh_app/ui/remote/agent_settings_page.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

class _Host extends ActiveHostController {
  _Host(this.host);
  final HostRef host;
  @override
  HostRef build() => host;
}

class _Chat extends AgentChatController {
  _Chat(this.live);
  final bool live;
  @override
  AgentChatView build() => AgentChatView(
    backendId: 'codex',
    session: live
        ? const AgentLiveSession(key: 'codex/x', backendId: 'codex', sessionId: 'x', cwd: '/', status: 'idle')
        : null,
    capabilities: live
        ? const AgentSessionCapabilities(
            models: [AgentOption(id: 'live', label: 'Session model')],
          )
        : const AgentSessionCapabilities(),
  );
}

const _catalog = CodexModelCatalog(
  models: [
    AgentOption(id: 'a', label: 'First model'),
    AgentOption(id: 'b', label: 'Second model'),
  ],
  effortsByModel: {
    'a': [AgentOption(id: 'high', label: 'high')],
    'b': [AgentOption(id: 'low', label: 'low')],
  },
  defaultModel: 'a',
);

Future<void> _show(
  WidgetTester tester,
  CodexModelLoader load, {
  HostRef host = HostRef.thisComputer,
  bool live = false,
  bool custom = false,
  bool key = false,
  bool settings = false,
}) async {
  final info = AgentBackendInfo(
    id: 'codex',
    label: 'Codex',
    acp: false,
    installed: true,
    auth: 'ok',
    oauth: 'ok',
    activeChannel: custom ? const AgentActiveChannelSummary(id: 'test', name: 'Test') : null,
    apiKey: key ? const AgentApiKey(id: 'test', name: 'Test') : null,
  );
  await tester.pumpWidget(
    testApp(
      settings
          ? const AgentSettingsPage(backendId: 'codex')
          : Scaffold(
              body: Builder(
                builder: (context) =>
                    TextButton(onPressed: () => showAgentModelSheet(context), child: const Text('Choose')),
              ),
            ),
      overrides: [
        activeHostProvider.overrideWith(() => _Host(host)),
        activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(fakeConnection)),
        agentBackendsProvider.overrideWith((ref) async => AgentBackendsSnapshot(backends: [info], live: const [])),
        agentChatProvider.overrideWith(() => _Chat(live)),
        codexModelLoaderProvider.overrideWithValue(load),
        modelChannelsProvider.overrideWith((ref) async => null),
        agentApiKeysProvider.overrideWith((ref, id) async => null),
        agentInventoryProvider.overrideWith((ref, id) async => null),
      ],
    ),
  );
  await pumpFrames(tester);
  if (!settings) {
    await tester.tap(find.text('Choose'));
    await pumpFrames(tester);
  }
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('picks a model and depth before any session and reloads both from storage', (tester) async {
    await _show(tester, () async => _catalog);
    expect(find.text('高'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('b')));
    await pumpFrames(tester);
    expect(find.text('高'), findsNothing);
    await tester.tap(find.text('低'));
    await pumpFrames(tester);
    final stored = await readAgentChatDefaults(HostRef.thisComputer, 'codex');
    expect(stored.model, 'b');
    expect(stored.effort, 'low');
    expect(stored.learned, isFalse);
    await tester.tap(find.text('Choose'));
    await pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('a')));
    await pumpFrames(tester);
    final next = await readAgentChatDefaults(HostRef.thisComputer, 'codex');
    expect(next.model, 'a');
    expect(next.effort, isNull);
  });

  testWidgets('an explicit retry recovers a failed lookup without a thread', (tester) async {
    var calls = 0;
    await _show(tester, () async {
      if (++calls == 1) throw StateError('private');
      return _catalog;
    });
    expect(calls, 1);
    expect(find.textContaining('private'), findsNothing);
    await tester.tap(find.textContaining('重试'));
    await pumpFrames(tester);
    expect(calls, 2);
    expect(find.byKey(const ValueKey('a')), findsOneWidget);
  });

  testWidgets('new-chat defaults offer the same models', (tester) async {
    await _show(tester, () async => _catalog, settings: true);
    await tester.scrollUntilVisible(find.text('模型'), 160);
    await tester.tap(find.text('模型'));
    await pumpFrames(tester);
    await tester.tap(find.text('Second model'));
    await pumpFrames(tester);
    expect((await readAgentChatDefaults(HostRef.thisComputer, 'codex')).model, 'b');
  });

  for (final route in ['live', 'remote', 'channel', 'api key']) {
    testWidgets('does not query this Mac for $route', (tester) async {
      var calls = 0;
      await _show(
        tester,
        () async {
          calls++;
          return _catalog;
        },
        live: route == 'live',
        host: route == 'remote' ? const HostRef.ssh('pc') : HostRef.thisComputer,
        custom: route == 'channel',
        key: route == 'api key',
      );
      expect(calls, 0);
      expect(find.byKey(const ValueKey('a')), findsNothing);
      if (route == 'live') expect(find.byKey(const ValueKey('live')), findsOneWidget);
    });
  }
}
