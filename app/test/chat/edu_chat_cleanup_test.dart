// DSH-EDU's chat screen hides the dev config pills (preset / permission /
// folder) from the empty state and drops 生成 / 语音通话 from the ＋ panel,
// keeping 相册 / 拍照 / 文件. Upstream keeps all of them.

import 'package:dsh_app/desktop/platform.dart' show debugDesktop;
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/media_generation.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/empty_actions.dart' show tipStart;
import 'package:dsh_app/ui/chat/new_chat_options.dart';
import 'package:dsh_app/ui/chat/widgets/attachments.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/composer_fakes.dart' show FakeRpcCarrier;
import 'support/harness.dart';

class _Host {
  late final carrier = FakeRpcCarrier({
    'agentPresets/list': (_) => {
      'presets': [
        {'id': 'standard', 'isDefault': true},
        {'id': 'minimal'},
      ],
    },
    'permissionPresets/catalog': (_) => {
      'options': [
        {'value': 'read-only', 'name': 'Read only'},
        {'value': 'workspace-write', 'name': 'Workspace write'},
        {'value': 'danger-full-access', 'name': 'Full access'},
      ],
      'defaultPreset': 'workspace-write',
    },
    'settings/describe': (_) => {'namespaces': <Object?>[]},
  });
  late final connection = HostConnection(client: DshClient.withCarrier(carrier), isLocal: true);
}

Future<void> _pump(WidgetTester tester, _Host host, {List<Override> extra = const []}) async {
  usePhoneView(tester);
  mockClipboard(tester);
  final harness = ChatHarness(newChatCatalogs: true);
  await tester.pumpWidget(
    testApp(
      const ChatScreen(),
      overrides: [
        activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(host.connection)),
        ...harness.overrides.skip(1),
        ...extra,
      ],
    ),
  );
  await pumpFrames(tester, 8);
}

Future<void> _openAttach(WidgetTester tester) async {
  await tester.tap(find.byType(AttachButton));
  await pumpFrames(tester, 6);
}

void main() {
  setUpAll(() async {
    await loadTestFonts();
    tipStart = (_) => 0;
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    debugDesktop = false;
  });
  tearDown(() => debugDesktop = null);

  testWidgets('DSH-EDU empty state hides the new-chat preset/permission/folder pills', (tester) async {
    await _pump(tester, _Host());
    expect(find.byType(NewChatOptions), findsNothing);
    expect(find.text('标准模式'), findsNothing);
    expect(find.text('工作区内修改'), findsNothing);
  });

  testWidgets('upstream empty state keeps the new-chat option pills', (tester) async {
    await _pump(tester, _Host(), extra: [eduEditionProvider.overrideWithValue(false)]);
    expect(find.byType(NewChatOptions), findsOneWidget);
    expect(find.text('标准模式'), findsOneWidget);
    expect(find.text('工作区内修改'), findsOneWidget);
  });

  testWidgets('DSH-EDU ＋ panel keeps 相册/拍照/文件 and drops 生成/语音通话', (tester) async {
    await _pump(tester, _Host(), extra: [mediaPluginProvider.overrideWithValue(MediaPluginState.ready)]);
    await _openAttach(tester);
    expect(find.text('相册'), findsOneWidget);
    expect(find.text('拍照'), findsOneWidget);
    expect(find.text('文件'), findsOneWidget);
    expect(find.text('生成'), findsNothing);
    expect(find.text('语音通话'), findsNothing);
  });

  testWidgets('upstream ＋ panel still offers 生成 and 语音通话', (tester) async {
    await _pump(
      tester,
      _Host(),
      extra: [
        eduEditionProvider.overrideWithValue(false),
        mediaPluginProvider.overrideWithValue(MediaPluginState.ready),
      ],
    );
    await _openAttach(tester);
    expect(find.text('相册'), findsOneWidget);
    expect(find.text('生成'), findsOneWidget);
    expect(find.text('语音通话'), findsOneWidget);
  });
}
