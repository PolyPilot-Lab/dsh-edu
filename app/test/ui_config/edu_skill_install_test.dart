import 'dart:io';

import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/ui_config/ui_config.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'skill_native_support.dart';
import 'support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final os in ['android', 'ios', 'ohos']) {
    for (final edu in [true, false]) {
      test('startup installs the full $os skill batch with eduEdition=$edu', () async {
        final root = tempRootfs();
        addTearDown(() => root.deleteSync(recursive: true));
        final container = ProviderContainer(
          overrides: [
            operatingSystemProvider.overrideWithValue(os),
            eduEditionProvider.overrideWithValue(edu),
            localRuntimeProvider.overrideWith(() => SkillRuntime(RuntimePhase.running)),
            runtimeBridgeProvider.overrideWithValue(SkillFileBridge()),
            uiRootfsResolverProvider.overrideWithValue(() async => root),
          ],
        );
        addTearDown(container.dispose);
        await container.read(uiSkillAutoInstallProvider.notifier).running;
        final dir = Directory('${root.path}/root/.dsh/skills');
        expect(
          dir.listSync().map((f) => f.path.split('/').last),
          unorderedEquals([
            uiSkillName,
            pluginSkillName,
            guideSkillName,
            supportSkillName,
            if (edu) ...[eduSkillName, eduPracticeSkillName, eduBoardSkillName, eduSourceSkillName],
            visualSkillName,
            if (!edu && os == 'android') ...[companionAdaptSkillName, petThemeSkillName],
          ]),
        );
        if (edu) {
          final bundle = await loadUiSkillBundle(null, eduSkillName);
          for (final path in ['SKILL.md', 'scripts/ledger.mjs', 'ui-preset.json']) {
            expect(File('${dir.path}/$eduSkillName/$path').readAsStringSync(), bundle.files[path]);
          }
          for (final modeSkill in [eduPracticeSkillName, eduBoardSkillName, eduSourceSkillName]) {
            final modeBundle = await loadUiSkillBundle(null, modeSkill);
            expect(isManagedUiSkill(modeBundle.skillMd), isTrue);
            expect(File('${dir.path}/$modeSkill/SKILL.md').readAsStringSync(), modeBundle.files['SKILL.md']);
          }
          final eduMd = bundle.files['SKILL.md']!;
          final boardMd = (await loadUiSkillBundle(null, eduBoardSkillName)).files['SKILL.md']!;
          for (final doc in [eduMd, boardMd]) {
            expect(doc, contains('signal_wave'));
            expect(doc, contains('waveform'));
            expect(doc, contains('harmonics'));
            expect(doc, contains('closedBook'));
            expect(doc, contains('correctOptionIndex'));
            expect(doc, contains('grep'));
          }
        }
      });
    }
  }
}
