import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/pending_notice_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('SSH reconnect retains history but repointing the profile clears it before the next snapshot', () async {
    SharedPreferences.setMockInitialValues({});
    const profile = SshHostConfig(id: 'school', name: 'Lab', host: 'private.example', user: 'teacher');
    final a = PendingNoticeClient();
    final b = PendingNoticeClient();
    addTearDown(a.events.close);
    addTearDown(b.events.close);
    HostConnection connection(DshClient client) =>
        HostConnection(client: client, isLocal: false, kind: HostKind.ssh, hostId: profile.id);
    AsyncValue<HostConnection?> active = AsyncData(connection(a));
    final container = ProviderContainer(overrides: [activeConnectionProvider.overrideWith((ref) => active)]);
    addTearDown(container.dispose);
    final hosts = container.read(hostsProvider.notifier);
    await hosts.saveSsh(profile);
    container.read(activeHostProvider.notifier).select(const HostRef.ssh('school'));
    final chat = container.listen(chatProvider('s'), (_, _) {});
    final controller = container.read(chatProvider('s').notifier);
    SessionSnapshotEvent snapshot(String text) => SessionSnapshotEvent.fromJson('s', {
      'header': {'id': 's'},
      'cursor': 0,
      'records': [
        {
          'type': 'event',
          'event': {
            'seq': 0,
            'time': 1792700000000,
            'type': 'user/message',
            'data': pendingMessage(text: text, source: {'kind': 'user'}),
          },
        },
      ],
    });

    a.events.add(snapshot('private A'));
    await container.pump();
    expect(await controller.send('pending A'), isTrue);
    controller.setAutoApprove(true);
    await hosts.saveSsh(profile.copyWith(name: 'Renamed'));
    expect(chat.read().controlReady, isTrue);

    // A reconnect can retain the previous client inside AsyncLoading.
    // ignore: invalid_use_of_internal_member
    active = const AsyncLoading<HostConnection?>().copyWithPrevious(active);
    container.invalidate(activeConnectionProvider);
    await container.pump();
    expect(chat.read().controlReady, isFalse);
    expect((chat.read().items.single as UserChatItem).text, 'private A');
    expect(chat.read().pending.single.text, 'pending A');
    expect(chat.read().autoApprove, isTrue);
    await hosts.saveSsh(profile.copyWith(user: 'pupil'));
    await container.pump();
    expect(chat.read().items, isEmpty);
    expect(chat.read().pending, isEmpty);
    expect(chat.read().autoApprove, isFalse);
    expect(controller.header, isNull);
    expect(controller.events, isEmpty);
    a.events.add(snapshot('late A'));
    await container.pump();
    expect(chat.read().items, isEmpty);

    active = AsyncData(connection(b));
    container.invalidate(activeConnectionProvider);
    expect(chat.read().controlReady, isFalse);
    expect(b.events.hasListener, isTrue);
    b.events.add(snapshot('current B'));
    await container.pump();
    expect((chat.read().items.single as UserChatItem).text, 'current B');
    expect(chat.read().controlReady, isTrue);
  });
}
