import 'dart:io';

import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/ui_config/ui_config.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../integration_test/edu_skill_check.dart' show SkillCheckFailure, checkEduSkills;
import '../ui_config/skill_native_support.dart';
import '../ui_config/support.dart';

class _ProbeBridge extends SkillFileBridge {
  _ProbeBridge(this.root);

  final Directory root;
  final changes = <String>[];
  RuntimePhase phase = RuntimePhase.notInstalled;
  int generation = 1;

  @override
  Stream<RuntimeEvent> get events => const Stream.empty();

  @override
  Future<RuntimeLogSnapshot> logSnapshot({int lines = 300}) async => const RuntimeLogSnapshot([], 0);

  @override
  Future<RuntimeStatus> status() async =>
      RuntimeStatus(phase: phase, baseUrl: 'http://127.0.0.1:1', token: 'fixture', managedSkillGeneration: generation);

  @override
  Future<void> install({bool dropKept = false}) async {
    changes.add('install');
    await Directory('${root.path}/root/.dsh').create(recursive: true);
    phase = RuntimePhase.installed;
  }

  @override
  Future<void> start({
    Map<String, String> env = const {},
    bool phoneStorage = false,
    EngineMode? mode,
    bool visualReplies = true,
  }) async {
    changes.add('start');
    phase = RuntimePhase.running;
  }

  @override
  Future<void> stop() async {
    changes.add('stop');
    phase = RuntimePhase.installed;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('standalone device check', () {
    late Directory root;
    late _ProbeBridge bridge;
    setUp(() {
      root = tempRootfs(withHome: false);
      bridge = _ProbeBridge(root);
    });
    tearDown(() => root.deleteSync(recursive: true));

    Future<String> launch({bool install = true, UiSkillBundleLoader? visual}) async {
      final container = ProviderContainer(
        overrides: [
          eduEditionProvider.overrideWithValue(true),
          runtimeBridgeProvider.overrideWithValue(bridge),
          uiRootfsResolverProvider.overrideWithValue(() async => root),
          if (visual != null)
            extraSkillLoadersProvider.overrideWithValue([() => loadUiSkillBundle(null, eduSkillName), visual]),
        ],
      );
      try {
        return await checkEduSkills(container, allowInstall: install);
      } finally {
        container.dispose();
      }
    }

    Matcher failure(String label) => throwsA(isA<SkillCheckFailure>().having((e) => e.label, 'label', label));

    test('requires opt-in and an empty guest root before installing', () async {
      await expectLater(launch(install: false), failure('requires a clean test installation'));
      final owned = File('${root.path}/root/.dsh/skills/dsh-edu/SKILL.md')..createSync(recursive: true);
      owned.writeAsStringSync('user-owned');
      await expectLater(launch(), failure('requires a clean test installation'));
      expect(owned.readAsStringSync(), 'user-owned');
      expect(bridge.changes, isEmpty);
    });

    test('checks all eight files and detects same-size corruption before any repair on relaunch', () async {
      expect(await launch(), 'fresh 8/8');
      expect(bridge.changes, ['install', 'start', 'stop']);
      bridge.changes.clear();
      expect(await launch(), 'read-only 8/8');
      bridge.phase = RuntimePhase.running;
      final path = '${root.path}/root/.dsh/skills/$eduSkillName/scripts/ledger.mjs';
      final bytes = await File(path).readAsBytes();
      bytes[0] ^= 1;
      await File(path).writeAsBytes(bytes);
      await expectLater(launch(), failure('$eduSkillName/scripts/ledger.mjs mismatch'));
      expect(await File(path).readAsBytes(), bytes);
      expect(bridge.changes, isEmpty);
    });

    test('primary skill success cannot hide a failed final extra', () async {
      await expectLater(
        launch(visual: () async => throw StateError('simulated missing visual bundle')),
        failure('$visualSkillName/SKILL.md mismatch'),
      );
      expect(bridge.changes, ['install', 'start', 'stop']);
    });

    test('does not stop another engine generation after the batch', () async {
      await expectLater(
        launch(
          visual: () {
            bridge.generation++;
            return loadUiSkillBundle(null, visualSkillName);
          },
        ),
        failure('engine changed'),
      );
      expect(bridge.changes, ['install', 'start']);
    });
  });
}
