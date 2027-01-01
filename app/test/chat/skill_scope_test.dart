import 'dart:async';

import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/commands_state.dart';
import 'package:dsh_app/state/composer_insert.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/features_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/mention/mention_chip.dart';
import 'package:dsh_app/ui/chat/mention/mention_text_controller.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/composer_fakes.dart';
import 'support/harness.dart';

class _Hosts extends ActiveHostController {
  @override
  HostRef build() => HostRef.local;
}

class _CatalogClient extends DshClient {
  _CatalogClient(super.carrier) : super.withCarrier();

  final events = StreamController<HostEvent>.broadcast(sync: true);

  @override
  Stream<HostEvent> get hostEvents => events.stream;
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const other = HostRef.ssh('other');
  final field = find.byType(TextField);
  MentionTextController controller(WidgetTester tester) =>
      tester.widget<TextField>(field).controller! as MentionTextController;

  Future<ProviderContainer> mount(WidgetTester tester, ChatHarness harness) async {
    usePhoneView(tester);
    mockClipboard(tester);
    await tester.pumpWidget(testApp(const ChatScreen(), overrides: harness.overrides));
    await pumpFrames(tester);
    return ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
  }

  test('skills/change refreshes the live catalog even without a commands/change event', () async {
    var installed = true;
    final carrier = FakeRpcCarrier({
      'skills/list': (_) => {
        'skills': [
          if (installed) {'name': 'mod', 'description': 'Practice'},
        ],
      },
    });
    final client = _CatalogClient(carrier);
    addTearDown(client.close);
    addTearDown(client.events.close);
    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(_Hosts.new),
        activeConnectionProvider.overrideWithValue(AsyncData(HostConnection(client: client, isLocal: true))),
      ],
    );
    addTearDown(container.dispose);
    final catalog = skillCommandsProvider('s1');
    container.listen(catalog, (_, _) {});
    await container.read(skillsProvider('s1').future);
    expect(container.read(catalog).single.name, 'mod');
    installed = false;
    client.events.add(const UnknownHostEvent('skills/change', {}));
    await container.read(skillsProvider('s1').future);
    expect(container.read(catalog), isEmpty);
    expect(carrier.argsOf('skills/list'), hasLength(2));
  });

  testWidgets('an explicit skill survives a failed send and is retired on success', (tester) async {
    final harness = ChatHarness(session: 's1', extra: [skillsProvider.overrideWith((ref, id) async => const [])]);
    final container = await mount(tester, harness);
    final chat = harness.controllers['s1']!;
    chat.sendResult = Future.value(false);
    container.read(composerInsertProvider.notifier).request(const ComposerInsert.skill('mod', sessionId: 's1'));
    await pumpFrames(tester);
    await tester.tap(find.byIcon(AppIcons.send));
    await pumpFrames(tester);
    expect(controller(tester).tokens.single.label, 'mod');
    chat.sendResult = Future.value(true);
    await tester.tap(find.byIcon(AppIcons.send));
    await pumpFrames(tester);
    expect(chat.sent, ['/mod', '/mod']);
    await tester.enterText(field, '/mod ');
    await pumpFrames(tester);
    expect(controller(tester).tokens, isEmpty);
    await tester.tap(find.byIcon(AppIcons.send));
    await pumpFrames(tester);
    expect(find.text('选择模型'), findsOneWidget);
  });

  testWidgets('catalog skills follow A → B → A and disappear during reload and after uninstall', (tester) async {
    final reload = Completer<List<SkillInfo>>();
    var installed = true;
    final harness = ChatHarness(
      session: 's1',
      states: {
        's1': ChatState(
          loading: false,
          items: [
            UserChatItem(seq: 1, time: DateTime.utc(2026), text: '/mod history', images: const [], files: const []),
          ],
        ),
      },
      extra: [
        activeHostProvider.overrideWith(_Hosts.new),
        skillsProvider.overrideWith((ref, id) async {
          if (ref.watch(activeHostProvider) != HostRef.local) return const [];
          if (!installed) return reload.future;
          return const [SkillInfo(name: 'mod', description: 'Practice')];
        }),
      ],
    );
    final container = await mount(tester, harness);
    final hosts = container.read(activeHostProvider.notifier);
    expect(find.byType(MentionChip), findsOneWidget, reason: 'sent bubble uses the session catalog');
    await tester.enterText(field, '/mod ');
    await pumpFrames(tester);
    expect(controller(tester).tokens.single.label, 'mod');
    expect(find.byType(MentionChip), findsNWidgets(2));

    hosts.select(other);
    await pumpFrames(tester);
    await tester.enterText(field, '/mod ');
    await pumpFrames(tester);
    expect(controller(tester).tokens, isEmpty);
    await tester.tap(find.byIcon(AppIcons.send));
    await pumpFrames(tester);
    expect(harness.sessions.creates, 0);
    expect(find.text('选择模型'), findsOneWidget);
    Navigator.of(tester.element(find.text('选择模型'))).pop();
    await pumpFrames(tester);

    hosts.select(HostRef.local);
    container.read(currentSessionProvider.notifier).select('s1');
    await pumpFrames(tester);
    expect(controller(tester).tokens.single.label, 'mod');
    await tester.tap(find.byIcon(AppIcons.send));
    await pumpFrames(tester);
    expect(harness.controllers['s1']!.sent, ['/mod']);
    await tester.enterText(field, '/mod ');
    await pumpFrames(tester);
    installed = false;
    container.invalidate(skillsProvider('s1'));
    await pumpFrames(tester);
    expect(resolveSlashCommand(container.read(slashCommandsProvider('s1')), 'mod'), isNull);
    expect(controller(tester).tokens, isEmpty);
    reload.complete([]);
    await pumpFrames(tester);
    expect(find.byType(MentionChip), findsNothing);
    await tester.tap(find.byIcon(AppIcons.send));
    await pumpFrames(tester);
    expect(find.text('选择模型'), findsOneWidget);
    expect(harness.controllers['s1']!.sent, ['/mod']);
  });

  testWidgets('a handed skill belongs only to the owning host and draft until removed', (tester) async {
    final harness = ChatHarness(
      extra: [activeHostProvider.overrideWith(_Hosts.new), skillsProvider.overrideWith((ref, id) async => const [])],
    );
    final container = await mount(tester, harness);
    final hosts = container.read(activeHostProvider.notifier);
    final sessions = container.read(currentSessionProvider.notifier);
    container.read(composerInsertProvider.notifier).request(const ComposerInsert.skill('mod', sessionId: null));
    await pumpFrames(tester);
    expect(controller(tester).tokens.single.label, 'mod');
    hosts.select(other);
    await pumpFrames(tester);
    expect(controller(tester).tokens, isEmpty);
    hosts.select(HostRef.local);
    await pumpFrames(tester);
    expect(controller(tester).tokens.single.label, 'mod');
    sessions.select('s2');
    await pumpFrames(tester);
    await tester.enterText(field, '/mod ');
    await pumpFrames(tester);
    expect(controller(tester).tokens, isEmpty);
    sessions.select(null);
    await pumpFrames(tester);
    expect(controller(tester).tokens.single.label, 'mod');
    controller(tester).clear();
    await tester.enterText(field, '/mod ');
    await pumpFrames(tester);
    expect(controller(tester).tokens, isEmpty);
    await tester.tap(find.byIcon(AppIcons.send));
    await pumpFrames(tester);
    expect(find.text('选择模型'), findsOneWidget);
    expect(harness.sessions.creates, 0);
  });
}
