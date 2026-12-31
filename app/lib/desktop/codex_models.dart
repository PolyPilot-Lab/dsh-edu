import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';

import '../state/agent_model_catalog.dart';

/// The Mac's official Codex route. No thread or turn is needed for model/list.
Future<CodexModelCatalog> listCodexModels(
  Map<String, String> environment, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  try {
    final executable = _codexExecutable({...Platform.environment, ...environment});
    final process = await Process.start(executable, const ['app-server'], environment: environment);
    // CLI diagnostics and RPC error bodies may contain private information.
    process.stderr.drain<void>().ignore();
    process.stdin.done.ignore();
    final lines = StreamIterator(process.stdout.transform(utf8.decoder).transform(const LineSplitter()));
    try {
      return await _readCatalog(process.stdin, lines).timeout(timeout);
    } finally {
      process.stdin.close().ignore();
      await lines.cancel();
      await process.exitCode.timeout(
        const Duration(milliseconds: 250),
        onTimeout: () {
          process.kill(ProcessSignal.sigkill);
          return process.exitCode;
        },
      );
    }
  } on TimeoutException {
    throw TimeoutException('Codex model/list timed out');
  } on Object {
    throw StateError('Codex model/list unavailable');
  }
}

String _codexExecutable(Map<String, String> env) {
  final configured = env['CODEX_EXECUTABLE'];
  if (configured != null && configured.isNotEmpty) {
    if (!configured.startsWith('/')) throw StateError('Expected an absolute Codex path');
    return configured;
  }
  // Finder's PATH is extended by LocalHostPlace. Never search the current directory.
  for (final dir in (env['PATH'] ?? '').split(':')) {
    if (!dir.startsWith('/')) continue;
    final file = File('$dir/codex');
    final stat = file.statSync();
    const executeBits = 0x49; // POSIX user, group and other.
    if (stat.type == FileSystemEntityType.file && stat.mode & executeBits != 0) return file.path;
  }
  throw StateError('Codex not found');
}

Future<CodexModelCatalog> _readCatalog(IOSink input, StreamIterator<String> lines) async {
  var id = 0;
  Future<Map<String, dynamic>> request(String method, Map<String, Object> params) async {
    input.writeln(jsonEncode({'id': ++id, 'method': method, 'params': params}));
    while (await lines.moveNext()) {
      final message = jsonDecode(lines.current);
      if (message is! Map || message['id'] != id || message.containsKey('method')) continue;
      if (message['result'] case final Map<String, dynamic> result) return result;
      break;
    }
    throw StateError('Codex RPC failed');
  }

  // Match the client identity used by agent-host's bundled Codex backend.
  await request('initialize', {
    'clientInfo': {'name': 'dsh-tui', 'title': 'dsh-TUI', 'version': '0.1.0'},
    'capabilities': {'experimentalApi': true, 'requestAttestation': false},
  });
  input.writeln(jsonEncode({'method': 'initialized'}));

  final models = <AgentOption>[];
  final efforts = <String, List<AgentOption>>{};
  String? defaultModel;
  final cursors = <String>{};
  String? cursor;
  do {
    final result = await request('model/list', {'includeHidden': false, 'limit': 100, 'cursor': ?cursor});
    for (final row in (result['data'] as List).whereType<Map>()) {
      if (row['hidden'] == true || row['available'] == false || row['isAvailable'] == false) continue;
      final model = _text(row['model']) ?? _text(row['id']);
      if (model == null || efforts.containsKey(model)) continue;
      models.add(
        AgentOption(id: model, label: _text(row['displayName']) ?? model, description: _text(row['description'])),
      );
      if (row['isDefault'] == true) defaultModel ??= model;
      final levels = <String, AgentOption>{};
      if (row['supportedReasoningEfforts'] case final List options) {
        for (final option in options.whereType<Map>()) {
          final level = _text(option['reasoningEffort']);
          if (level != null) {
            levels[level] = AgentOption(id: level, label: level, description: _text(option['description']));
          }
        }
      }
      efforts[model] = levels.values.toList();
    }
    cursor = _text(result['nextCursor']);
    if (cursor != null && !cursors.add(cursor)) throw StateError('Repeated Codex cursor');
  } while (cursor != null);
  if (models.isEmpty) throw StateError('Empty Codex model list');
  return CodexModelCatalog(models: models, effortsByModel: efforts, defaultModel: defaultModel);
}

String? _text(Object? value) => value is String && value.trim().isNotEmpty ? value.trim() : null;
