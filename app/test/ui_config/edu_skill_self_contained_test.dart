// Verifies that bundled DSH-EDU skills (dsh-edu, edu-board, edu-source) keep
// opening/whiteboard turns zero-bash and compact, preserve pedagogical redlines
// and ui-preset alignment, and inline parser-valid board/patch/cue/lab/predict/
// closedBook schemas matching widget bounds.

import 'dart:convert';

import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_fences.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_patch.dart';
import 'package:dsh_app/board/edu_lab_calculus_spec.dart';
import 'package:dsh_app/board/edu_lab_humanities_spec.dart';
import 'package:dsh_app/board/edu_lab_prob_matrix_spec.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui.dart';
import 'package:dsh_app/ui_config/ui_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('edu-board and edu-source stay zero-bash, self-contained, and compact', () async {
    for (final name in [eduBoardSkillName, eduSourceSkillName]) {
      final doc = (await loadUiSkillBundle(null, name)).files['SKILL.md']!;
      expect(isManagedUiSkill(doc), isTrue, reason: name);
      expect(doc, isNot(contains('ledger.mjs')), reason: '$name must stay zero-bash on opening turns');
      expect(doc, isNot(contains(r'node "$DSH_HOME')), reason: '$name must not prescribe shell node commands');
    }

    final boardDoc = (await loadUiSkillBundle(null, eduBoardSkillName)).files['SKILL.md']!;
    expect(boardDoc.length, lessThan(3500), reason: 'edu-board/SKILL.md should stay compact');
    expect(boardDoc, contains('根级 `steps` 与 `columns` 二选一'));
    expect(boardDoc, contains('grep'));
    expect(boardDoc, contains('without loading this skill first'));

    final sourceDoc = (await loadUiSkillBundle(null, eduSourceSkillName)).files['SKILL.md']!;
    expect(sourceDoc.length, lessThan(1200), reason: 'edu-source/SKILL.md should stay compact');
    expect(sourceDoc, contains('通用参考，非本课原页'));
    expect(sourceDoc, contains('且不计入本课核对进度'));
  });

  test('dsh-edu keeps opening turns zero-bash, preserves redlines, and aligns with ui-preset.json', () async {
    final bundle = await loadUiSkillBundle(null, eduSkillName);
    final core = bundle.files['SKILL.md']!;
    final preset = jsonDecode(bundle.files['ui-preset.json']!) as Map<String, Object?>;

    expect(isManagedUiSkill(core), isTrue);
    expect(core.length, lessThan(7500), reason: 'dsh-edu/SKILL.md should stay compact (${core.length} chars)');

    // Fast opening & zero-bash boundary rules.
    expect(core, contains('严禁'));
    expect(core, contains('grep'));
    expect(core, contains('根级 `steps` 与 `columns` 二选一'));

    // Pedagogical redlines & anti-self-deception contract.
    expect(core, contains('通用参考，非本课原页'));
    expect(core, contains('且不计入本课核对进度'));
    expect(core, contains('写全了（自评）'));
    expect(core, contains('有漏点'));
    expect(core, contains('严禁降维'));
    expect(core, contains('新题卡不带旧提示或错因线索'));
    expect(core, contains('保留原草稿'));
    expect(core, contains('不调 `assist`'));
    expect(core, contains('assisted_or_gap'));
    expect(core, contains('sourceRef'));
    expect(core, contains('{"kind":"clear"}'));

    // On-demand ledger & verify-math remain aligned with ui-preset quick actions.
    final quickActions = ((preset['composer']! as Map)['quickActions']! as List).cast<Map<Object?, Object?>>();
    expect(quickActions.any((a) => a['label'] == '看一步提示'), isTrue);
    expect(quickActions.any((a) => a['label'] == '待解决清单'), isTrue);
    expect(core, contains('ledger.mjs'));
    expect(core, contains('assist'));
    expect(core, contains('list --pending'));
    expect(core, contains('verify-math'));

    // Every dsh-ui card parses cleanly with zero issues.
    final dshUiFence = RegExp(r'^```dsh-ui\r?\n([\s\S]*?)\r?\n```\s*$', multiLine: true);
    final cards = dshUiFence.allMatches(core).toList();
    expect(cards, hasLength(3));
    for (final match in cards) {
      final parsed = parseDshUi(match.group(1)!);
      expect(parsed, isA<DshUiParsed>());
      expect((parsed as DshUiParsed).view.issues, isEmpty);
    }
  });

  test('dsh-edu fenced dsh-board, dsh-board-patch, and dsh-board-cue examples parse end-to-end', () async {
    final core = (await loadUiSkillBundle(null, eduSkillName)).files['SKILL.md']!;

    // Verify no dsh-board fence mixes mutually exclusive root steps and columns.
    final boardFences = extractEduBoardFences(core);
    expect(boardFences, hasLength(2));
    for (final fence in boardFences) {
      expect(fence.isClosed, isTrue);
      final rawMap = jsonDecode(fence.payload) as Map<String, Object?>;
      expect(
        rawMap.containsKey('steps') && rawMap.containsKey('columns'),
        isFalse,
        reason: 'root steps and columns are mutually exclusive in parseEduBoardMap',
      );
    }

    final boards = extractEduBoardsFromMessage(core);
    expect(boards, hasLength(2));
    expect(boards[0].steps, hasLength(1));
    expect(boards[0].steps.single.formula, r"(x^n)'=nx^{n-1}");
    expect(boards[1].columns, hasLength(2));
    expect(boards[1].steps, hasLength(2));

    for (final board in boards) {
      for (final step in board.steps) {
        final say = step.say ?? '';
        expect(say, isNotEmpty, reason: '${board.title}/${step.id} should have spoken say');
        expect(say, isNot(contains(r'$')), reason: 'say must remain plain speech without LaTeX');
        expect(say, isNot(contains(r'\')), reason: 'say must remain plain speech without backslashes');
      }
    }

    final firstMultiStep = boards[1].steps.first;
    expect(firstMultiStep.predict, isNotNull);
    expect(firstMultiStep.predict!.correctIndex, 1);
    expect(firstMultiStep.predict!.revealExplanation, contains('2x'));
    expect(firstMultiStep.lab, isA<EduLabExprCalculus>());
    final calcSpec = (firstMultiStep.lab! as EduLabExprCalculus).spec;
    expect(calcSpec.mode, EduCalculusMode.tangent);
    expect(calcSpec.expr, 'x^2');
    expect(calcSpec.at, 1.0);
    expect(calcSpec.isValidExpr, isTrue);
    expect(firstMultiStep.cues, isNotEmpty);
    expect(firstMultiStep.cuePhrases.values.single, '拖红点验证');

    final patches = extractEduBoardPatches(core);
    expect(patches, hasLength(1));
    expect(patches.single, isA<EduBoardBranchFromPatch>());
    final branch = patches.single as EduBoardBranchFromPatch;
    expect(branch.kind, EduBoardPatchKind.branchFrom);
    expect(branch.fromStepId, 's2');
    expect(branch.steps.single.id, 's2_why');

    final cues = extractEduBoardCues(core);
    expect(cues, hasLength(1));
    expect(cues.single.kind, EduCueKind.circle);
    expect(cues.single.stepId, 's2');
    expect(cues.single.color, 'red');
  });

  test('edu-board and dsh-edu inline parseable schemas with non-default fields and widget-safe bounds', () async {
    for (final name in [eduBoardSkillName, eduSkillName]) {
      final doc = (await loadUiSkillBundle(null, name)).files['SKILL.md']!;
      expect(doc, isNot(contains('"explain":')), reason: '$name should use canonical "explanation" for predict');
      expect(doc, contains('0.5..8'), reason: '$name sampling fSignal must match SignalWaveLabWidget clamp');
      expect(doc, contains('1..20'), reason: '$name sampling fSample must match SignalWaveLabWidget clamp');
      expect(doc, isNot(contains('0.5..10')));
      expect(doc, isNot(contains('1..24')));

      final samples = RegExp(r'`(\{[^\n`]*\})`').allMatches(doc).map((m) => m[1]!).toList();

      final signalSamples = samples.where((s) => s.startsWith('{"type":"signal_wave"')).toList();
      expect(signalSamples, hasLength(3), reason: '$name should inline fourier/sampling/convolution');
      final signalByMode = <EduSignalWaveMode, EduLabSignalWaveSpec>{};
      for (final raw in signalSamples) {
        final parsed = EduLabSpec.tryParse(jsonDecode(raw)) as EduLabSignalWave;
        signalByMode[parsed.spec.mode] = parsed.spec;
      }
      expect(signalByMode.keys, {
        EduSignalWaveMode.fourier,
        EduSignalWaveMode.sampling,
        EduSignalWaveMode.convolution,
      });

      final fourier = signalByMode[EduSignalWaveMode.fourier]!;
      expect(fourier.waveform, EduFourierWaveform.square);
      expect(fourier.harmonics, 5);

      final sampling = signalByMode[EduSignalWaveMode.sampling]!;
      expect(sampling.signalFreq, 2.0);
      expect(sampling.sampleRate, 3.0);
      expect(sampling.signalFreq, inInclusiveRange(0.5, 8.0));
      expect(sampling.sampleRate, inInclusiveRange(1.0, 20.0));
      expect(sampling.isAliased(), isTrue);

      final conv = signalByMode[EduSignalWaveMode.convolution]!;
      expect(conv.kernelA, EduPulseShape.rect);
      expect(conv.kernelB, EduPulseShape.triangle);
      expect(conv.initialShift, 0.0);

      final calcRaw = samples.firstWhere((s) => s.startsWith('{"type":"expr_calculus"'));
      final calc = (EduLabSpec.tryParse(jsonDecode(calcRaw)) as EduLabExprCalculus).spec;
      expect(calc.mode, EduCalculusMode.tangent);
      expect(calc.expr, 'x^2');
      expect(calc.at, 1.0);
      expect(calc.isValidExpr, isTrue);

      final matrixRaw = samples.firstWhere((s) => s.startsWith('{"type":"matrix_steps"'));
      final matrix = (EduLabSpec.tryParse(jsonDecode(matrixRaw)) as EduLabMatrixSteps).spec;
      expect(matrix.augmented, isTrue);
      expect(matrix.rowCount, 2);
      expect(matrix.colCount, 3);
      expect(matrix.at(1, 2), 8.0);

      final probSamples = samples.where((s) => s.startsWith('{"type":"probability_area"')).toList();
      expect(probSamples, hasLength(2), reason: '$name should inline bayes and distribution');
      final probByMode = <EduProbabilityMode, EduLabProbabilitySpec>{};
      for (final raw in probSamples) {
        final parsed = EduLabSpec.tryParse(jsonDecode(raw)) as EduLabProbability;
        probByMode[parsed.spec.mode] = parsed.spec;
      }
      expect(probByMode.keys, {EduProbabilityMode.bayes, EduProbabilityMode.distribution});

      final bayes = probByMode[EduProbabilityMode.bayes]!;
      expect(bayes.pA, closeTo(0.3, 1e-9));
      expect(bayes.pBGivenA, closeTo(0.9, 1e-9));
      expect(bayes.pBGivenNotA, closeTo(0.15, 1e-9));

      final dist = probByMode[EduProbabilityMode.distribution]!;
      expect(dist.distribution, EduDistributionKind.normal);
      expect(dist.mean, 0.0);
      expect(dist.stdDev, 1.0);
      expect(dist.intervalLow, -1.0);
      expect(dist.intervalHigh, 1.0);

      final predictRaw = samples.firstWhere((s) => s.startsWith('{"prompt":'));
      final predict = EduPredictChallenge.tryParse(jsonDecode(predictRaw));
      expect(predict, isNotNull);
      expect(predict!.options, hasLength(3));
      expect(predict.correctIndex, 1);
      expect(predict.revealExplanation, '解释');

      final closedBookRaw = samples.firstWhere((s) => s.startsWith('{"kind":"check","closedBook"'));
      final step = parseEduBoardMap({'steps': [jsonDecode(closedBookRaw)]})!.steps.single;
      expect(step.closedBook, isNotNull);
      expect(step.closedBook!.kind, 'choice');
      expect(step.closedBook!.options, hasLength(3));
      expect(step.closedBook!.correctOptionIndex, 1);
      expect(step.closedBook!.hint, '一步提示');
    }
  });

  test('EduStepClosedBookSpec preserves both string and list referencePoints', () {
    final fromString = EduStepClosedBookSpec.tryParse({
      'stem': '简述要约生效要件',
      'kind': 'essay',
      'referencePoints': '内容具体确定；表明经受要约人承诺即受约束',
    });
    expect(fromString?.referencePoints, '内容具体确定；表明经受要约人承诺即受约束');

    final fromList = EduStepClosedBookSpec.tryParse({
      'stem': '简述要约生效要件',
      'kind': 'essay',
      'referencePoints': ['内容具体确定', '表明经受要约人承诺即受约束'],
    });
    expect(fromList?.referencePoints, '内容具体确定；表明经受要约人承诺即受约束');
  });
}
