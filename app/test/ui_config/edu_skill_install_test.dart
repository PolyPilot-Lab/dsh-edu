import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_lab_calculus_spec.dart';
import 'package:dsh_app/board/edu_lab_prob_matrix_spec.dart';
import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui.dart';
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

  test('dsh-edu, edu-board, and edu-source skills forbid pre-reply bash ledger calls and stay compact', () async {
    for (final name in [eduSkillName, eduBoardSkillName, eduSourceSkillName]) {
      final doc = (await loadUiSkillBundle(null, name)).files['SKILL.md']!;
      expect(isManagedUiSkill(doc), isTrue, reason: name);
      expect(doc, isNot(contains('ledger.mjs')), reason: '$name must not instruct bash ledger.mjs calls');
      expect(doc, isNot(contains(r'node "$DSH_HOME')), reason: '$name must not prescribe shell node commands');
    }

    final core = (await loadUiSkillBundle(null, eduSkillName)).files['SKILL.md']!;
    expect(core.length, lessThan(6000), reason: 'dsh-edu/SKILL.md should stay compact (${core.length} chars)');
    expect(core, contains('通用参考，非本课原页'));
    expect(core, contains('写全了（自评）'));
    expect(core, contains('有漏点'));

    final dshUiFence = RegExp(r'^```dsh-ui\r?\n([\s\S]*?)\r?\n```\s*$', multiLine: true);
    final cards = dshUiFence.allMatches(core).toList();
    expect(cards, hasLength(3));
    for (final match in cards) {
      final parsed = parseDshUi(match.group(1)!);
      expect(parsed, isA<DshUiParsed>());
      expect((parsed as DshUiParsed).view.issues, isEmpty);
    }
  });

  test('edu-board and dsh-edu inline parseable schemas for all 4 core interactive labs', () async {
    for (final name in [eduBoardSkillName, eduSkillName]) {
      final doc = (await loadUiSkillBundle(null, name)).files['SKILL.md']!;
      final samples = RegExp(r'`(\{[^\n`]*\})`').allMatches(doc).map((m) => m[1]!).toList();

      final signalSamples = samples.where((s) => s.startsWith('{"type":"signal_wave"')).toList();
      expect(signalSamples, hasLength(3), reason: '$name should inline fourier/sampling/convolution');
      final signalModes = <EduSignalWaveMode>{};
      for (final raw in signalSamples) {
        final parsed = EduLabSpec.tryParse(jsonDecode(raw)) as EduLabSignalWave;
        signalModes.add(parsed.spec.mode);
      }
      expect(signalModes, {EduSignalWaveMode.fourier, EduSignalWaveMode.sampling, EduSignalWaveMode.convolution});

      final calcRaw = samples.firstWhere((s) => s.startsWith('{"type":"expr_calculus"'));
      final calc = EduLabSpec.tryParse(jsonDecode(calcRaw)) as EduLabExprCalculus;
      expect(calc.spec.isValidExpr, isTrue);

      final matrixRaw = samples.firstWhere((s) => s.startsWith('{"type":"matrix_steps"'));
      final matrix = EduLabSpec.tryParse(jsonDecode(matrixRaw)) as EduLabMatrixSteps;
      expect(matrix.spec.augmented, isTrue);

      final probSamples = samples.where((s) => s.startsWith('{"type":"probability_area"')).toList();
      expect(probSamples, hasLength(2), reason: '$name should inline bayes and distribution');
      final probModes = <EduProbabilityMode>{};
      for (final raw in probSamples) {
        final parsed = EduLabSpec.tryParse(jsonDecode(raw)) as EduLabProbability;
        probModes.add(parsed.spec.mode);
      }
      expect(probModes, {EduProbabilityMode.bayes, EduProbabilityMode.distribution});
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
        }
      });
    }
  }
}
