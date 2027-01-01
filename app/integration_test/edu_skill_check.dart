// Standalone Flutter target for a disposable Android, iOS or HarmonyOS install.
//   -t integration_test/edu_skill_check.dart --dart-define=DSH_EDU_SKILL_PROBE_INSTALL=true
// Expect "fresh 8/8", then close and relaunch the same install for "read-only 8/8".
// "running 8/8 (read-only)" checks live files only, not persistence across a stop.
// Do not replace a user's app with a probe build. Existing engines are never started,
// stopped or repaired by the probe, even when the install flag is set.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/runtime/local_paths.dart';
import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/share_code/guest_fs.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/ui_config/ui_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const _targets = {
  eduSkillName: {'SKILL.md', 'scripts/ledger.mjs', 'ui-preset.json'},
  visualSkillName: {
    'SKILL.md',
    'references/components.md',
    'references/charts.md',
    'references/examples.md',
    'references/app.md',
  },
};

// Never log native errors, device paths or file contents. Only these controlled labels are public.
final class SkillCheckFailure implements Exception {
  const SkillCheckFailure(this.label);
  final String label;
}

Future<void> _checkFiles(Directory? root) async {
  if (root == null) throw const SkillCheckFailure('no rootfs');
  final guest = GuestFs(root);
  for (final MapEntry(key: name, value: targets) in _targets.entries) {
    final base = 'assets/skills/$name';
    final manifest = jsonDecode(await rootBundle.loadString('$base/manifest.json')) as Map;
    final files = (manifest['files'] as Map).cast<String, String>();
    if (files.length != targets.length || !setEquals(files.values.toSet(), targets)) {
      throw SkillCheckFailure('$name manifest');
    }
    for (final MapEntry(key: asset, value: path) in files.entries) {
      final bytes = await rootBundle.load('$base/$asset');
      final file = guest.file('${GuestFs.skillsRoot}/$name/$path');
      if (!await file.exists() ||
          await file.length() != bytes.lengthInBytes ||
          !listEquals(await file.readAsBytes(), bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes))) {
        throw SkillCheckFailure('$name/$path mismatch');
      }
    }
  }
}

bool _identified(RuntimeStatus status) =>
    status.isRunning && status.token!.isNotEmpty && status.baseUrl!.isNotEmpty && status.managedSkillGeneration != null;

bool _sameRun(RuntimeStatus a, RuntimeStatus b) =>
    _identified(a) &&
    b.isRunning &&
    b.installedVersion == a.installedVersion &&
    b.token == a.token &&
    b.baseUrl == a.baseUrl &&
    b.managedSkillGeneration == a.managedSkillGeneration;

Future<RuntimeStatus> _running(ProviderContainer container) async {
  final ready = Completer<RuntimeStatus>();
  final sub = container.listen(localRuntimeProvider, (_, runtime) {
    if (ready.isCompleted) return;
    final status = runtime.status;
    if (_identified(status)) {
      ready.complete(status);
    } else if (!runtime.available || status.phase == RuntimePhase.error || status.phase == RuntimePhase.running) {
      ready.completeError(const SkillCheckFailure('engine start'));
    }
  }, fireImmediately: true);
  try {
    return await ready.future.timeout(const Duration(minutes: 4));
  } finally {
    sub.close();
  }
}

// The native stop reply acknowledges a request. Android can retire the skill
// grant before the service changes phase, so only the stopped snapshot counts.
Future<void> _stopAndConfirm(RuntimeBridge bridge, RuntimeStatus active, Duration limit) async {
  final clock = Stopwatch()..start();
  try {
    await bridge.stop().timeout(limit);
    while (clock.elapsed < limit) {
      final status = await bridge.status().timeout(limit - clock.elapsed);
      if (status.phase == RuntimePhase.error) throw const SkillCheckFailure('stop failed');
      if (status.installedVersion != active.installedVersion) throw const SkillCheckFailure('engine changed');
      if (status.phase == RuntimePhase.installed) return;
      if ((!status.isRunning && status.phase != RuntimePhase.stopping) ||
          (status.token != null && status.token != active.token) ||
          (status.baseUrl != null && status.baseUrl != active.baseUrl) ||
          (status.managedSkillGeneration != null && status.managedSkillGeneration != active.managedSkillGeneration)) {
        throw const SkillCheckFailure('engine changed');
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  } on TimeoutException {
    // A stalled channel and a native stop that never finishes both fail closed.
  }
  throw const SkillCheckFailure('stop timeout');
}

Future<String> checkEduSkills(
  ProviderContainer container, {
  required bool allowInstall,
  Duration stopLimit = const Duration(seconds: 90),
}) async {
  final bridge = container.read(runtimeBridgeProvider);
  final resolve = container.read(uiRootfsResolverProvider);
  const queryLimit = Duration(seconds: 90);
  final before = await bridge.status().timeout(queryLimit);
  final root = await resolve();
  if (before.phase == RuntimePhase.installed || before.phase == RuntimePhase.running) {
    // Check persistence BEFORE creating the installer, which could silently repair missing files.
    await _checkFiles(root);
    final after = await bridge.status().timeout(queryLimit);
    if (_sameRun(before, after)) return 'running 8/8 (read-only)';
    if (before.phase != RuntimePhase.installed ||
        after.phase != RuntimePhase.installed ||
        before.installedVersion != after.installedVersion) {
      throw const SkillCheckFailure('engine changed');
    }
    return 'read-only 8/8';
  }
  if (!allowInstall ||
      before.phase != RuntimePhase.notInstalled ||
      before.installedVersion != null ||
      (root != null && !await root.list(followLinks: false).isEmpty)) {
    throw const SkillCheckFailure('requires a clean test installation');
  }
  await bridge.install().timeout(const Duration(minutes: 10));
  if ((await bridge.status().timeout(queryLimit)).phase != RuntimePhase.installed) {
    throw const SkillCheckFailure('engine changed');
  }
  await bridge.start().timeout(const Duration(minutes: 4));
  final active = await _running(container);
  // The app deliberately installs again on every new run. This probe owns
  // only the first run, so retire its installer before it can queue a successor.
  final retired = Completer<void>();
  final guard = container.listen(localRuntimeProvider.select((runtime) => runtime.status), (_, status) {
    if (retired.isCompleted || _sameRun(active, status)) return;
    container.invalidate(uiSkillAutoInstallProvider);
    retired.complete();
  }, fireImmediately: true);
  try {
    if (retired.isCompleted) throw const SkillCheckFailure('engine changed');
    // The primary skill publishes before the education and visual bundles finish.
    final batch = container.read(uiSkillAutoInstallProvider.notifier).running;
    if (batch == null) throw const SkillCheckFailure('no install batch');
    await Future.any([batch, retired.future]).timeout(const Duration(minutes: 2));
    if (!retired.isCompleted) await _checkFiles(await resolve());
  } finally {
    guard.close();
    container.invalidate(uiSkillAutoInstallProvider);
    // An intervening run invalidates the probe even if the old status returns.
    if (retired.isCompleted) throw const SkillCheckFailure('engine changed');
    final now = await bridge.status().timeout(queryLimit);
    if (!_sameRun(active, now)) throw const SkillCheckFailure('engine changed');
    await _stopAndConfirm(bridge, active, stopLimit);
  }
  return 'fresh 8/8';
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox.shrink());
  final container = ProviderContainer();
  String result;
  try {
    if (!eduEdition) throw const SkillCheckFailure('requires education edition');
    await LocalPaths.load();
    result = await checkEduSkills(container, allowInstall: const bool.fromEnvironment('DSH_EDU_SKILL_PROBE_INSTALL'));
  } on SkillCheckFailure catch (e) {
    result = 'failed ${e.label}';
  } catch (e) {
    result = 'failed ${e.runtimeType}';
  } finally {
    container.dispose();
  }
  final message = 'DSH_EDU_SKILL_CHECK $result';
  debugPrint(message);
  runApp(Center(child: Text(message, textDirection: TextDirection.ltr)));
}
