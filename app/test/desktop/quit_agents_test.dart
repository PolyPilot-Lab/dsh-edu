// Quitting DSH Go ends the agent sessions on this computer. The Host kept them after the app had
// quit, and a Codex thread stays locked to the process that has it open: ChatGPT's Codex then could
// not open the same thread. Closing to the tray keeps them, and ⌘Q on a Mac (which closes no window)
// goes the same way out as the tray's 退出.

import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:dsh_app/desktop/ui/quit_agents.dart';
import 'package:dsh_app/desktop/window.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/themes/semantic_colors.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const windowManager = MethodChannel('window_manager');
  late List<String> windowCalls;
  late List<int> exits;

  setUp(() {
    AppLocale.use(AppLocale.zhCN);
    DesktopWindow.instance.debugReset();
    DesktopWindow.instance.debugQuitGrace = Duration.zero;
    windowCalls = [];
    exits = [];
    DesktopWindow.instance.debugExit = exits.add;
    messenger.setMockMethodCallHandler(windowManager, (call) async {
      windowCalls.add(call.method);
      return call.method == 'isMinimized' || call.method == 'isMaximized' ? false : null;
    });
  });

  tearDown(() {
    DesktopWindow.instance.debugReset();
    messenger.setMockMethodCallHandler(windowManager, null);
  });

  group('DesktopWindow.quit', () {
    test('asks beforeQuit first: staying keeps the app, going on exits once', () async {
      final answers = [false, true];
      var asked = 0;
      DesktopWindow.instance.beforeQuit = () async => answers[asked++];

      await DesktopWindow.instance.quit();
      expect(asked, 1);
      expect(windowCalls, isNot(contains('destroy')));
      expect(exits, isEmpty);

      await DesktopWindow.instance.quit();
      expect(asked, 2);
      expect(windowCalls, contains('destroy'));
      expect(exits, [0]);
    });

    test('a Mac quit request takes quit, asks once, and lets quit\'s own destroy through', () async {
      final answer = Completer<bool>();
      var asked = 0;
      DesktopWindow.instance.beforeQuit = () {
        asked++;
        return answer.future;
      };

      expect(await DesktopWindow.instance.didRequestAppExit(), AppExitResponse.cancel);
      // ⌘Q again while the question is up: no second question, and still no exit.
      expect(await DesktopWindow.instance.didRequestAppExit(), AppExitResponse.cancel);
      expect(asked, 1);
      expect(exits, isEmpty);

      answer.complete(true);
      await pumpEventQueue();
      expect(exits, [0]);
      // On a Mac, window_manager's destroy is NSApp.terminate, which asks again.
      expect(await DesktopWindow.instance.didRequestAppExit(), AppExitResponse.exit);
    });
  });

  group('endAgentsBeforeQuit', () {
    late _Host host;

    setUp(() => host = _Host());

    /// Taps 退出 once; what endAgentsBeforeQuit answered so far (null while it asks).
    Future<bool? Function()> quit(WidgetTester tester, {bool connected = true}) async {
      final client = DshClient.withCarrier(host);
      addTearDown(client.close);
      bool? result;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            remoteConnectionProvider(HostRef.thisComputer).overrideWith(
              () => _Connected(
                HostConnection(client: client, isLocal: false, kind: HostKind.computer, hostId: 'this'),
              ),
            ),
          ],
          child: MaterialApp(
            theme: ThemeData(extensions: const [DshColors.light]),
            home: Consumer(
              builder: (context, ref, _) {
                // In the app the screens keep this computer's connection; here only when connected.
                if (connected) ref.watch(remoteConnectionProvider(HostRef.thisComputer));
                return TextButton(
                  onPressed: () async => result = await endAgentsBeforeQuit(context, ref),
                  child: const Text('quit'),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('quit'));
      await tester.pumpAndSettle();
      return () => result;
    }

    testWidgets('idle sessions end without a question', (tester) async {
      host.live = [_session('codex/a', 'idle'), _session('claude/b', 'idle')];
      final result = await quit(tester);
      expect(result(), isTrue);
      expect(find.byType(AlertDialog), findsNothing);
      expect(host.ops, ['list', 'close-all']);
    });

    testWidgets('nothing alive: nothing to end', (tester) async {
      final result = await quit(tester);
      expect(result(), isTrue);
      expect(host.ops, ['list']);
    });

    testWidgets('never connected in this run: the Host is not touched', (tester) async {
      host.live = [_session('codex/a', 'idle')];
      final result = await quit(tester, connected: false);
      expect(result(), isTrue);
      expect(host.ops, isEmpty);
    });

    testWidgets('working sessions are asked about; staying ends nothing', (tester) async {
      host.live = [_session('codex/a', 'running'), _session('claude/b', 'requires-action'), _session('codex/c', 'idle')];
      final l10n = AppLocale.l10n;
      final result = await quit(tester);
      expect(result(), isNull, reason: 'the question is up');
      expect(find.text(l10n.desktopQuitAgentsTitle), findsOneWidget);
      expect(find.textContaining(l10n.desktopQuitAgentsBody(2)), findsOneWidget);
      expect(windowCalls, containsAll(['show', 'focus']), reason: 'quitting from the tray brings the question forward');

      await tester.tap(find.text(l10n.commonCancel));
      await tester.pumpAndSettle();
      expect(result(), isFalse);
      expect(host.ops, ['list']);
    });

    testWidgets('working sessions are asked about; stopping ends them all', (tester) async {
      host.live = [_session('codex/a', 'running'), _session('codex/c', 'idle')];
      final result = await quit(tester);
      await tester.tap(find.text(AppLocale.l10n.desktopQuitAgentsStop));
      await tester.pumpAndSettle();
      expect(result(), isTrue);
      expect(host.ops, ['list', 'close-all']);
    });
  });
}

Map<String, Object?> _session(String key, String status) => {
  'key': key,
  'backendId': key.split('/').first,
  'sessionId': key.split('/').last,
  'cwd': '/work',
  'status': status,
  'clients': 0,
};

/// This computer's Host, as far as quitting asks it: its live sessions, and ending them.
class _Host extends DshCarrier {
  List<Map<String, Object?>> live = const [];
  final ops = <String>[];

  @override
  String get kind => 'fake-host';

  @override
  DshTracer? get tracer => null;

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async {
    final op = (args['request'] as Map<String, Object?>?)?['op'] as String?;
    if (op != null) ops.add(op);
    return switch (op) {
      'list' => RpcOk({'ok': true, 'result': {'backends': const [], 'live': live}}),
      'close-all' => RpcOk({'ok': true, 'result': {'closed': live.length}}),
      _ => const RpcOk({'ok': true, 'result': {}}),
    };
  }

  @override
  Future<DshMuxLink> openLink(MuxOptions options) => Completer<DshMuxLink>().future;

  @override
  Future<void> close() async {}
}

class _Connected extends RemoteConnectionController {
  _Connected(this.found) : super(HostRef.thisComputer);
  final HostConnection found;
  @override
  Future<HostConnection?> build() async => found;
}
