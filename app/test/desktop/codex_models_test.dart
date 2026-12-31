import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/desktop/codex_models.dart';
import 'package:dsh_app/desktop/local_computer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  if (Platform.isWindows) return;

  late Directory bin;
  late File calls;
  late Map<String, String> environment;
  setUp(() {
    bin = Directory.systemTemp.createTempSync('dsh codex ; ');
    calls = File('${bin.path}/calls');
    environment = {'PATH': ':.:bin:${bin.path}', 'CODEX_EXECUTABLE': '', 'CALLS': calls.path};
  });
  tearDown(() => bin.deleteSync(recursive: true));

  Future<void> fakeCli(String script) async {
    final cli = File('${bin.path}/codex');
    cli.writeAsStringSync(
      r'''#!/bin/sh
[ "$#" = 1 ] && [ "$1" = app-server ] || exit 2
read_rpc() {
  IFS= read -r line || exit 3
  printf '%s\n' "$line" >> "$CALLS"
}
read_rpc
echo '{"method":"notification"}'
echo '{"id":1,"result":{}}'
read_rpc
read_rpc
''' +
          script,
    );
    expect((await Process.run('/bin/chmod', ['+x', cli.path])).exitCode, 0);
  }

  test('pages through model/list without opening a session and keeps each model’s own efforts', () async {
    await fakeCli(r'''
echo '{"id":2,"result":{"nextCursor":"more","data":[{"model":"m1","displayName":"First","description":"A","supportedReasoningEfforts":[{"reasoningEffort":"low"},{"reasoningEffort":"low"},{}]},{"id":"hidden","hidden":true},{"id":"off","available":false},null,{}]}}'
read_rpc
echo '{"id":3,"result":{"data":[{"model":"m1"},{"id":"m2","isDefault":true,"supportedReasoningEfforts":[{"reasoningEffort":"high","description":"B"}]}]}}'
while read_rpc; do :; done
''');
    final result = await listCodexModels(environment);
    expect(result.models.map((m) => m.id), ['m1', 'm2']);
    expect(result.models.first.label, 'First');
    expect(result.models.first.description, 'A');
    expect(result.models.last.label, 'm2');
    expect(result.defaultModel, 'm2');
    expect(result.effortsByModel['m1']!.single.id, 'low');
    expect(result.effortsByModel['m2']!.single.description, 'B');
    final requests = calls.readAsLinesSync().map(jsonDecode).toList();
    expect(requests.map((m) => m['method']), ['initialize', 'initialized', 'model/list', 'model/list']);
    expect(requests[2]['params'], {'limit': 100, 'includeHidden': false});
    expect(requests[3]['params']['cursor'], 'more');
  });

  test('rejects a missing executable and a list with no selectable models', () async {
    await expectLater(listCodexModels(environment), throwsStateError);
    await fakeCli('''echo '{"id":2,"result":{"data":[{"model":"hidden","hidden":true},{"id":"  "}]}}' ''');
    await expectLater(listCodexModels(environment), throwsStateError);
  });

  test('rejects RPC failures without exposing diagnostics', () async {
    await fakeCli('''echo private >&2
echo '{"id":2,"error":{"message":"private"}}' ''');
    await expectLater(
      listCodexModels(environment),
      throwsA(isA<StateError>().having((e) => e.toString(), 'message', isNot(contains('private')))),
    );
  });

  test('times out and closes a stalled app-server', () async {
    await fakeCli('''while read_rpc; do :; done''');
    await expectLater(
      listCodexModels(environment, timeout: const Duration(milliseconds: 250)),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('lists models from this Mac’s Codex CLI without sending a prompt', () async {
    final result = await listCodexModels(LocalHostPlace.ofThisComputer().environment);
    expect(result.models, isNotEmpty);
    expect(result.effortsByModel.keys, result.models.map((model) => model.id));
    if (result.defaultModel != null) expect(result.effortsByModel, contains(result.defaultModel));
  }, skip: !Platform.isMacOS || !const bool.fromEnvironment('DSH_TEST_LOCAL_CODEX'));
}
