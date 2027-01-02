// Verifies that bundled DSH-EDU skills (dsh-edu, edu-board, edu-source) are
// zero-bash, compact, and self-contained with parser-valid inline lab & UI schemas.

import 'dart:convert';

import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_lab_calculus_spec.dart';
import 'package:dsh_app/board/edu_lab_prob_matrix_spec.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui.dart';
import 'package:dsh_app/ui_config/ui_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
}
