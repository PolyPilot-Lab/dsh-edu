import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/board/edu_board_model.dart';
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

  test('both bundled board guides give parseable signal and closed-book examples', () async {
    for (final name in [eduSkillName, eduBoardSkillName]) {
      final doc = (await loadUiSkillBundle(null, name)).files['SKILL.md']!;
      final samples = RegExp(r'`(\{[^\n`]*\})`').allMatches(doc).map((m) => m[1]!);
      final labJson = samples.firstWhere((s) => s.startsWith('{"type":"signal_wave"'));
      final lab = jsonDecode(labJson) as Map<String, dynamic>;
      final signal = EduLabSpec.tryParse(lab) as EduLabSignalWave;
      expect(signal.spec.mode.name, lab['mode']);
      expect(signal.spec.waveform.name, lab['waveform']);
      expect(signal.spec.harmonics, lab['harmonics']);

      final stepJson = samples.firstWhere((s) => s.startsWith('{"kind":"check","closedBook"'));
      final docStep = parseEduBoardMap({'steps': [jsonDecode(stepJson)]})!.steps.single;
      expect(docStep.kind, EduStepKind.check);
      final quiz = docStep.closedBook!;
      expect(quiz.kind, 'choice');
      expect(quiz.options, hasLength(3));
      expect(quiz.correctOptionIndex, 1);
      expect(doc, contains('grep'));
    }
  });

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
            if (edu) ...[
              eduSkillName,
              eduPracticeSkillName,
              eduBoardSkillName,
              eduSourceSkillName,
              eduFinalsSkillName,
            ],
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
          final finalsBundle = await loadUiSkillBundle(null, eduFinalsSkillName);
          expect(isManagedUiSkill(finalsBundle.skillMd), isTrue);
          for (final path in ['SKILL.md', 'scripts/finals-check.mjs']) {
            expect(File('${dir.path}/$eduFinalsSkillName/$path').readAsStringSync(), finalsBundle.files[path]);
          }
        }
      });
    }
  }
}
