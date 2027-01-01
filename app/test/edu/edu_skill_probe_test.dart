import 'dart:async';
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
  int? generation = 1;
  String? token = 'fixture';
  String version = 'v1';
  String? url = 'http://127.0.0.1:1';
  void Function()? onStatus;
  void Function()? onStop;

  final updates = StreamController<RuntimeEvent>.broadcast(sync: true);
  final requests = <(String, int?)>[];
  Future<void> Function()? onFirstRequest;

  @override
  Stream<RuntimeEvent> get events => updates.stream;

  Future<void> emitGeneration(int next) async {
    generation = next;
    updates.add(RuntimeStatusEvent(await status()));
  }

  @override
  Future<ManagedSkillInstallResponse> installManagedSkill({
    required String requestId,
    required String expectedRoot,
    required String expectedToken,
    required int? expectedGeneration,
    required String name,
    required Map<String, String> files,
  }) async {
    requests.add((name, expectedGeneration));
    if (requests.length == 1 && onFirstRequest != null) {
      await onFirstRequest!();
      return const ManagedSkillInstallResponse(current: false);
    }
    return super.installManagedSkill(
      requestId: requestId,
      expectedRoot: expectedRoot,
      expectedToken: expectedToken,
      expectedGeneration: expectedGeneration,
      name: name,
      files: files,
    );
  }

  @override
  Future<RuntimeLogSnapshot> logSnapshot({int lines = 300}) async => const RuntimeLogSnapshot([], 0);

  @override
  Future<RuntimeStatus> status() async {
    onStatus?.call();
    final running = phase == RuntimePhase.running;
    return RuntimeStatus(
      phase: phase,
      installedVersion: phase == RuntimePhase.notInstalled ? null : version,
      baseUrl: running ? url : null,
      token: running ? token : null,
      managedSkillGeneration: running ? generation : null,
    );
  }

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
    onStop?.call();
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
    tearDown(() async {
      await bridge.updates.close();
      root.deleteSync(recursive: true);
    });

    Future<String> launch({
      bool install = true,
      UiSkillBundleLoader? visual,
      Duration stopLimit = const Duration(seconds: 3),
    }) async {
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
        return await checkEduSkills(container, allowInstall: install, stopLimit: stopLimit);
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
      expect(await launch(), 'running 8/8 (read-only)');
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

    test('waits for native shutdown after acknowledgement, allowing a retired skill grant', () async {
      final observations = [RuntimePhase.running, RuntimePhase.stopping, RuntimePhase.installed];
      bridge.onStop = () {
        bridge.generation = null;
        bridge.onStatus = () => bridge.phase = observations.removeAt(0);
      };
      expect(await launch(), 'fresh 8/8');
      expect(observations, isEmpty);
      expect(bridge.changes, ['install', 'start', 'stop']);
    });

    test('does not start or stop an engine that appeared during installation', () async {
      bridge.onStatus = () {
        if (bridge.phase == RuntimePhase.installed) bridge.phase = RuntimePhase.running;
      };
      await expectLater(launch(), failure('engine changed'));
      expect(bridge.changes, ['install']);
    });

    for (final switchBack in [false, true]) {
      test('running event during a native install retires the probe (switch back: $switchBack)', () async {
        bridge.onFirstRequest = () async {
          await bridge.emitGeneration(2);
          if (switchBack) await bridge.emitGeneration(1);
        };
        await expectLater(launch(), failure('engine changed'));
        expect(bridge.requests, [(uiSkillName, 1)]);
        expect(bridge.changes, ['install', 'start']);
        expect(Directory('${root.path}/root/.dsh/skills').existsSync(), isFalse);
      });
    }

    test('does not certify an engine replacement during shutdown or issue another stop', () async {
      bridge.onStop = () {
        bridge.phase = RuntimePhase.running;
        bridge.generation = 2;
      };
      await expectLater(launch(), failure('engine changed'));
      expect(bridge.changes, ['install', 'start', 'stop']);
    });

    test('does not certify a different installation after stop', () async {
      bridge.onStop = () => bridge.version = 'v2';
      await expectLater(launch(), failure('engine changed'));
      expect(bridge.changes, ['install', 'start', 'stop']);
    });

    test('does not treat an error after stop as a verified shutdown', () async {
      bridge.onStop = () => bridge.phase = RuntimePhase.error;
      await expectLater(launch(), failure('stop failed'));
      expect(bridge.changes, ['install', 'start', 'stop']);
    });

    test('does not report success on a stuck stop or retry the stop', () async {
      bridge.onStop = () => bridge.phase = RuntimePhase.stopping;
      await expectLater(launch(stopLimit: const Duration(milliseconds: 20)), failure('stop timeout'));
      expect(bridge.changes, ['install', 'start', 'stop']);
    });

    test('cannot certify cold files when the engine started during the check', () async {
      await launch();
      bridge.changes.clear();
      var reads = 0;
      bridge.onStatus = () {
        if (++reads == 2) bridge.phase = RuntimePhase.running;
      };
      await expectLater(launch(), failure('engine changed'));
      expect(bridge.changes, isEmpty);
    });

    test('does not certify a running read if its generation changes', () async {
      await launch();
      bridge.changes.clear();
      bridge.phase = RuntimePhase.running;
      var reads = 0;
      bridge.onStatus = () {
        if (++reads == 2) bridge.generation = 2;
      };
      await expectLater(launch(), failure('engine changed'));
      expect(bridge.changes, isEmpty);
    });

    for (final missing in <String, void Function()>{
      'grant': () => bridge.generation = null,
      'endpoint': () => bridge.url = null,
      'token': () => bridge.token = '',
    }.entries) {
      test('does not install skills or stop a run with no ${missing.key}', () async {
        missing.value();
        await expectLater(launch(), failure('engine start'));
        expect(bridge.changes, ['install', 'start']);
        expect(Directory('${root.path}/root/.dsh/skills').existsSync(), isFalse);
      });
    }

    for (final change in <String, void Function()>{
      'version': () => bridge.version = 'v2',
      'generation': () => bridge.generation = 2,
      'missing grant': () => bridge.generation = null,
      'token': () => bridge.token = 'new',
      'endpoint': () => bridge.url = 'http://127.0.0.1:2',
    }.entries) {
      test('does not stop another engine after a change in ${change.key}', () async {
        await expectLater(
          launch(
            visual: () {
              change.value();
              return loadUiSkillBundle(null, visualSkillName);
            },
          ),
          failure('engine changed'),
        );
        expect(bridge.changes, ['install', 'start']);
      });
    }
  });
}
