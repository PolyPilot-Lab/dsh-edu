// Standalone Flutter target for a disposable Android, iOS or HarmonyOS install.
//   -t integration_test/edu_skill_check.dart --dart-define=DSH_EDU_SKILL_PROBE_INSTALL=true
// Expect "fresh 8/8", then close and relaunch the same install for "read-only 8/8".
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

Future<RuntimeStatus> _running(ProviderContainer container) async {
  final ready = Completer<RuntimeStatus>();
  final sub = container.listen(localRuntimeProvider, (_, runtime) {
    if (ready.isCompleted) return;
    final status = runtime.status;
    if (status.isRunning) {
      ready.complete(status);
    } else if (!runtime.available || status.phase == RuntimePhase.error) {
      ready.completeError(const SkillCheckFailure('engine start'));
    }
  }, fireImmediately: true);
  try {
    return await ready.future.timeout(const Duration(minutes: 4));
  } finally {
    sub.close();
  }
}

Future<String> checkEduSkills(ProviderContainer container, {required bool allowInstall}) async {
  final bridge = container.read(runtimeBridgeProvider);
  final resolve = container.read(uiRootfsResolverProvider);
  const queryLimit = Duration(seconds: 90);
  final before = await bridge.status().timeout(queryLimit);
  final root = await resolve();
  if (before.phase == RuntimePhase.installed || before.isRunning) {
    // Check persistence BEFORE creating the installer, which could silently repair missing files.
    await _checkFiles(root);
    return 'read-only 8/8';
  }
  if (!allowInstall ||
      before.phase != RuntimePhase.notInstalled ||
      before.installedVersion != null ||
      (root != null && !await root.list(followLinks: false).isEmpty)) {
    throw const SkillCheckFailure('requires a clean test installation');
  }
  await bridge.install().timeout(const Duration(minutes: 10));
  await bridge.start().timeout(const Duration(minutes: 4));
  final active = await _running(container);
  try {
    // The primary skill publishes before the education and visual bundles finish.
    final batch = container.read(uiSkillAutoInstallProvider.notifier).running;
    if (batch == null) throw const SkillCheckFailure('no install batch');
    await batch.timeout(const Duration(minutes: 2));
    await _checkFiles(await resolve());
  } finally {
    final now = await bridge.status().timeout(queryLimit);
    if (!now.isRunning || now.token != active.token || now.managedSkillGeneration != active.managedSkillGeneration) {
      throw const SkillCheckFailure('engine changed');
    }
    await bridge.stop().timeout(queryLimit);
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
