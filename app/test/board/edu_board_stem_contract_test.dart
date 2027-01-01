import 'dart:convert';
import 'dart:math' as math;

import 'package:dsh_app/board/edu_board_encoding.dart';
import 'package:dsh_app/board/edu_board_exporter.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_stream.dart';
import 'package:dsh_app/board/edu_lab_stem_v3_spec.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_labs.dart';
import 'package:dsh_app/ui/board/labs/edu_lab_algorithm.dart';
import 'package:dsh_app/ui/board/labs/edu_lab_chemistry.dart';
import 'package:dsh_app/ui/board/labs/edu_lab_geometry.dart';
import 'package:dsh_app/ui/board/labs/edu_lab_physics_circuit.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

String _board(Map<String, Object?> lab) => jsonEncode({
  'id': 'stem',
  'steps': [
    {'body': '观察变化', 'lab': lab},
  ],
});

EduBoardDoc _preview(String json) {
  // Stop after the step, before the closing array, root object and fence.
  final open = json.substring(0, json.length - 2);
  final snapshot = parseStreamingEduBoard('```dsh-board\n$open')!;
  expect(snapshot.isComplete, isFalse);
  return snapshot.doc;
}

EduStemV3LabSpec _spec(EduBoardDoc board) => (board.steps.single.lab as EduLabStemV3).spec;

Iterable<EduBoardDoc> _versions(Map<String, Object?> input) sync* {
  final json = _board(input);
  yield parseEduBoard(json)!;
  yield _preview(json);
  final complete = parseStreamingEduBoard('```dsh-board\n$json\n```')!.doc;
  yield complete;
  yield parseEduBoardMap(jsonDecode(encodeEduBoard(complete)), archived: true)!;
}

void _expectSummary(EduBoardDoc doc, List<String> fragments) {
  final markdown = exportBoardToMarkdown(doc);
  final html = exportBoardToHtml(doc);
  for (final fragment in fragments) {
    expect(markdown, contains(fragment));
    expect(html, contains(escapeBoardHtml(fragment)));
  }
}

void _labTest({
  required Map<String, Object?> lab,
  required Type widget,
  required Future<void> Function(WidgetTester) interact,
  required String report,
  required List<String> summary,
}) {
  testWidgets('$widget (${lab['type']}) responds on a card and exports its inputs', (tester) async {
    final json = _board(lab);
    final doc = parseEduBoard(json)!;
    final original = _spec(doc);
    expect(_spec(_preview(json)), original);
    final stream = parseStreamingEduBoard('```dsh-board\n$json\n```')!;
    expect(stream.isComplete, isTrue);
    expect(_spec(stream.doc), original);

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(540, 1400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final reports = <String>[];
    final locks = <bool>[];
    Widget card(double progress) => MaterialApp(
      theme: buildLightTheme(),
      home: Scaffold(
        body: EduBoardGestureLock(
          onLockChanged: locks.add,
          child: EduBoardCard(
            step: stream.doc.steps.single,
            active: true,
            readingPhase: ReadAloudPhase.idle,
            writeProgress: progress,
            writingActive: progress < 1,
            onSelect: () {},
            onReadStep: () {},
            onLabInteraction: reports.add,
          ),
        ),
      ),
    );

    await tester.pumpWidget(card(0.9));
    final progress = tester.widget<EduLabView>(find.byType(EduLabView)).drawProgress;
    expect(progress, inExclusiveRange(0, 1));
    expect(tester.widget<EduStemV3LabView>(find.byType(EduStemV3LabView)).drawProgress, progress);
    await tester.pumpWidget(card(1));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(EduBoardCard), matching: find.byType(widget)), findsOneWidget);
    expect(find.byType(EduBoardInteractiveZone), findsOneWidget);
    await interact(tester);
    expect(locks, [true, false]);
    expect(reports.single, contains(report));
    expect(tester.takeException(), isNull);

    final encoded = encodeEduBoard(stream.doc);
    expect(jsonDecode(encoded)['columns'][0]['steps'][0]['lab'], original.toJson());
    final restored = parseEduBoard(encoded)!;
    expect(_spec(restored), original);
    _expectSummary(restored, summary);
  });
}

void main() {
  test('binary search keeps the supplied keys and locates the target through streaming and archive', () {
    const input = {
      'type': 'binary_search',
      'array': [1, 1000],
      'target': 1000,
    };
    for (final doc in _versions(input)) {
      final spec = _spec(doc) as EduAlgorithmLabSpec;
      expect(spec.initialArray, input['array']);
      expect(spec.target, input['target']);
      expect(spec.simulate().last.foundIndex, 1);
      _expectSummary(doc, ['输入 [1, 1000]', '目标 1000']);
    }
  });

  test('equal moles of strong acid and base stay neutral without a supplied titration limit', () {
    const input = {
      'type': 'titration',
      'acidStrength': 'strong',
      'acidVolumeMl': 60,
      'acidMolarity': 0.1,
      'baseMolarity': 0.1,
      'titrantVolumeMl': 60,
    };
    for (final doc in _versions(input)) {
      final spec = _spec(doc) as EduChemistryLabSpec;
      expect(spec.acidStrength, EduAcidStrength.strong);
      expect(spec.acidVolumeMl, input['acidVolumeMl']);
      expect(spec.acidMolarity, input['acidMolarity']);
      expect(spec.baseMolarity, input['baseMolarity']);
      expect(spec.titrantVolumeMl, input['titrantVolumeMl']);
      expect(spec.maxTitrantMl, greaterThanOrEqualTo(60));
      expect(spec.solveTitration().pH, closeTo(7, 1e-10));
      _expectSummary(doc, ['强酸 60 mL（0.1 mol/L）', '加入强碱 60 mL（0.1 mol/L）', 'pH ≈ 7']);
    }
  });

  test('direct construction and interactive edits still produce usable, archivable specs', () {
    final algorithm = EduAlgorithmLabSpec(initialArray: const [-1000, 9, 1000], gridRows: 3, gridCols: 3);
    expect(algorithm.simulate().last.array, [-1000, 9, 1000]);
    final chemistry = EduChemistryLabSpec(maxTitrantMl: 70).copyWith(titrantVolumeMl: 80);
    expect(chemistry.titrantVolumeMl, 70);
    final rc = EduPhysicsCircuitLabSpec(r1Ohm: 10, capacitanceUf: 10, timeMs: 1);
    expect(rc.timeMs, 0.5);
    for (final spec in [algorithm, chemistry, rc]) {
      expect(_spec(parseEduBoard(_board(spec.toJson()))!), spec);
    }
  });

  test('RC accepts exactly five time constants without rounding the supplied time', () {
    for (final doc in _versions({'type': 'rc_circuit', 'r1': 220, 'c': 82, 't': 90.2})) {
      final spec = _spec(doc) as EduPhysicsCircuitLabSpec;
      expect(spec.timeMs, 90.2);
      expect(spec.maxTimeMs, closeTo(90.2, 1e-12));
      expect(spec.solveCircuit().capacitorVoltageV, closeTo(12 * (1 - math.exp(-5)), 1e-10));
      _expectSummary(doc, ['t = 90.2 ms', '电容电压 ≈ 11.92 V']);
    }
  });

  test('increasing resistance uses the same visible RC cursor before and after archiving', () {
    for (final doc in _versions({'type': 'rc_circuit', 'r1': 10, 'c': 10})) {
      final spec = _spec(doc) as EduPhysicsCircuitLabSpec;
      expect(spec.timeMs, 0.5);
      final adjusted = spec.copyWith(r1Ohm: 1000);
      expect(adjusted.timeMs, 0.5);
      expect(adjusted.solveCircuit().capacitorVoltageV, closeTo(12 * (1 - math.exp(-0.05)), 1e-10));
    }
  });

  Future<void> showLab(WidgetTester tester, Map<String, Object?> input) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(540, 1400);
    addTearDown(tester.view.reset);
    final doc = parseEduBoard(_board(input))!;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        home: Scaffold(body: EduStemV3LabView(spec: _spec(doc))),
      ),
    );
  }

  testWidgets('only visible weak acid half-equivalence points get a marker', (tester) async {
    for (final (ca, va, cb, expected) in [
      (0.1, 25, 0.1, 1),
      (0.4, 25, 0.1, 1),
      (0.69, 100, 0.69, 1), // 50 mL, represented just past the right edge.
      (0.69001, 100, 0.69, 0),
      (1.0, 25, 0.1, 0),
    ]) {
      await showLab(tester, {'type': 'titration', 'acidStrength': 'weak', 'ca': ca, 'va': va, 'cb': cb});
      await tester.pumpAndSettle();
      final plot = find.descendant(
        of: find.byKey(const ValueKey('chem-titration-canvas')),
        matching: find.byType(CustomPaint),
      );
      final canvas = TestRecordingCanvas();
      tester.widget<CustomPaint>(plot).painter!.paint(canvas, tester.getSize(plot));
      final markers = canvas.invocations
          .map((e) => e.invocation)
          .where((call) => call.memberName == #drawCircle && call.positionalArguments[1] == 4.0);
      // 12.5 and 50 mL are in range. The 125 mL marker must not be clamped to 50 mL.
      expect(markers, hasLength(expected), reason: 'acid concentration $ca');
    }
  });

  testWidgets('RC time and voltage survive a round trip through series mode', (tester) async {
    await showLab(tester, {'type': 'rc_circuit', 'r1': 1000, 'c': 2000, 't': 10000});
    final slider = find.byKey(const ValueKey('phys-t-slider'));
    expect(tester.widget<Slider>(slider).value, 10000);
    await tester.tap(find.byKey(const ValueKey('phys-topo-series')));
    await tester.pumpAndSettle();
    expect(slider, findsNothing);
    await tester.tap(find.byKey(const ValueKey('phys-topo-rcCharging')));
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(slider).value, 10000);
    expect(find.text('V_C(t) 11.92 V (99.3%)'), findsOneWidget);
  });

  testWidgets('physics and chemistry controls show the actual input at model limits', (tester) async {
    double value(String key) => tester.widget<Slider>(find.byKey(ValueKey(key))).value;
    await showLab(tester, {'type': 'rc_circuit', 'r1': 2000, 'r2': 1900, 'c': 5000, 't': 50000});
    expect(value('phys-r1-slider'), 2000);
    expect(value('phys-c-slider'), 5000);
    expect(value('phys-t-slider'), 50000);
    await tester.tap(find.byKey(const ValueKey('phys-topo-parallel')));
    await tester.pumpAndSettle();
    expect(value('phys-r2-slider'), 1900);
    await showLab(tester, {'type': 'rc_circuit', 'r1': 10, 'c': 10});
    expect(value('phys-c-slider'), 10);
    expect(value('phys-t-slider'), 0.5);
    await showLab(tester, {'type': 'inclined_plane', 'mass': 20});
    expect(value('phys-mass-slider'), 20);
    await showLab(tester, {'type': 'titration', 'ca': 1, 'vb': 60});
    expect(value('chem-vb-slider'), 60);
    expect(value('chem-ca-slider'), 1);
    await showLab(tester, {'type': 'equilibrium', 'temperatureK': 800, 'pressureAtm': 10, 'reactantFactor': 0.1});
    expect(value('chem-temp-slider'), 800);
    expect(value('chem-press-slider'), 10);
    expect(value('chem-conc-slider'), 0.1);
  });

  _labTest(
    lab: {
      'type': 'algorithm',
      'algorithm': 'binary_search',
      'array': [9, 3, 7, 1],
      'target': 3,
      'label': '查找练习',
    },
    widget: EduAlgorithmLabWidget,
    interact: (tester) async {
      expect(find.textContaining('步骤 0 /'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('algo-next-btn')));
      await tester.pumpAndSettle();
      expect(find.textContaining('步骤 1 /'), findsOneWidget);
    },
    report: '二分查找）：步骤 1/',
    summary: ['二分查找', '[9, 3, 7, 1]', '目标 3', '查找练习'],
  );

  _labTest(
    lab: {'type': 'physics_circuit', 'mode': 'circuit', 'topology': 'rc_charging', 'r1': 1000, 'c': 2000, 't': 0},
    widget: EduPhysicsCircuitLabWidget,
    interact: (tester) async {
      final slider = find.byKey(const ValueKey('phys-t-slider'));
      expect(tester.widget<Slider>(slider).value, 0);
      await tester.drag(slider, const Offset(500, 0));
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(slider).value, 10000);
      expect(find.text('V_C(t) 11.92 V (99.3%)'), findsOneWidget);
    },
    report: 't=10000ms（τ=2000ms），V_C=11.92V',
    summary: ['RC 充电', 'R = 1000 Ω', 'C = 2000 μF', 't = 0 ms', '电容电压 ≈ 0 V'],
  );

  _labTest(
    lab: {
      'type': 'chemistry',
      'mode': 'equilibrium',
      'equation': 'N₂O₄(g) ⇌ 2NO₂(g)',
      'coeffB': 0,
      'coeffC': 2,
      'deltaH': 57.2,
      'temperatureK': 300,
      'referenceTempK': 300,
    },
    widget: EduChemistryLabWidget,
    interact: (tester) async {
      expect(find.text('平衡判据：动态平衡 ⇌'), findsOneWidget);
      await tester.drag(find.byKey(const ValueKey('chem-temp-slider')), const Offset(500, 0));
      await tester.pumpAndSettle();
      expect(find.text('平衡判据：正向移动 →'), findsOneWidget);
    },
    report: 'T=500K',
    summary: ['勒夏特列平衡', 'N₂O₄(g) ⇌ 2NO₂(g)', 'ΔH = 57.2 kJ/mol', '温度 300 K'],
  );

  _labTest(
    lab: {
      'type': 'geometry',
      'a': [0, 0],
      'b': {'x': 4, 'y': 0},
      'c': [0, 3],
      'showAltitudes': true,
    },
    widget: EduGeometryLabWidget,
    interact: (tester) async {
      expect(find.text('面积 S 6'), findsOneWidget);
      // Vertex A starts at the centre of the default viewport.
      await tester.drag(find.byKey(const ValueKey('geo-canvas')), const Offset(0, 45));
      await tester.pumpAndSettle();
      expect(find.text('面积 S 10'), findsOneWidget);
    },
    report: 'S=10',
    summary: ['动态几何', 'A(0, 0)', 'B(4, 0)', 'C(0, 3)', '面积 6'],
  );

  const translated = {
    'type': 'triangle',
    'vertices': [
      [100, 100],
      [104, 100],
      [100, 103],
    ],
  };
  _labTest(
    lab: translated,
    widget: EduGeometryLabWidget,
    interact: (tester) async {
      final paint = find.descendant(of: find.byKey(const ValueKey('geo-canvas')), matching: find.byType(CustomPaint));
      final canvas = TestRecordingCanvas();
      final rect = tester.getRect(paint);
      tester.widget<CustomPaint>(paint).painter!.paint(canvas, rect.size);
      final handles = [
        for (final call in canvas.invocations.map((e) => e.invocation))
          if (call.memberName == #drawCircle && call.positionalArguments[1] == 10.0)
            rect.topLeft + (call.positionalArguments.first as Offset),
      ];
      expect(handles, hasLength(3));
      expect(handles.every(rect.deflate(10).contains), isTrue);
      expect(find.text('面积 S 6'), findsOneWidget);
      final unit = (handles[1].dx - handles[0].dx) / 4;
      await tester.dragFrom(handles.first, Offset(0, 2 * unit));
      await tester.pumpAndSettle();
      expect(find.text('面积 S 10'), findsOneWidget);
    },
    report: 'S=10',
    summary: ['A(100, 100)', 'B(104, 100)', 'C(100, 103)', '面积 6'],
  );

  test('explicit geometry bounds survive streaming and archive independently of fitted axes', () {
    for (final doc in _versions({...translated, 'xMin': 90, 'xMax': 120})) {
      final spec = _spec(doc) as EduGeometryLabSpec;
      expect((spec.xMin, spec.xMax), (90, 120));
      expect(spec.yMin, lessThan(100));
      expect(spec.yMax, greaterThan(103));
    }
    final custom = {...translated, 'xMin': 99, 'xMax': 106, 'yMin': 97, 'yMax': 106};
    final spec = _spec(_versions(custom).last) as EduGeometryLabSpec;
    expect((spec.xMin, spec.xMax, spec.yMin, spec.yMax), (99, 106, 97, 106));
  });

  test('explicit invalid input drops only the lab, including during streaming', () {
    for (final lab in <Map<String, Object?>>[
      for (final type in [123, {}, [], null]) {'type': type},
      {'type': 'algorithm', 'algorithm': 'quicksort'},
      {'type': 'algorithm', 'name': 'merge_sort'},
      {'type': 'binary_search', 'kind': 'bubble_sort'},
      {'type': 'algorithm', 'kind': null},
      {'type': 'algorithm', 'mode': 42},
      {'type': 'binary_search', 'target': 1.25},
      {
        'type': 'algorithm',
        'array': [1, 'bad', 2],
      },
      {
        'type': 'algorithm',
        'array': [1, 2],
        'values': [1, 3],
      },
      {
        'type': 'algorithm',
        'array': [1, 3.5],
      },
      {
        'type': 'algorithm',
        'array': [1],
      },
      {'type': 'algorithm', 'array': List.generate(15, (i) => i)},
      {'type': 'bfs', 'rows': 9},
      {
        'type': 'bfs',
        'goal': {'row': 2, 'r': 1, 'col': 0},
      },
      {
        'type': 'bfs',
        'start': [-1, 0],
      },
      {
        'type': 'bfs',
        'walls': [
          [0, 0],
        ],
      },
      {'type': 'titration', 'acidStrength': 'unknown'},
      {'type': 'titration', 'acidVolumeMl': 101},
      {'type': 'titration', 'vb': 60, 'maxTitrantMl': 50},
      {'type': 'titration', 'titrantVolumeMl': 101},
      {'type': 'titration', 'ca': 0.1, 'acidMolarity': 0.2},
      {'type': 'equilibrium', 'coeffB': 1.5},
      {'type': 'equilibrium', 'temperature': 900},
      {'type': 'inclined_plane', 'mass': -1},
      {'type': 'chemistry', 'mode': 'electrolysis'},
      {'type': 'chemistry', 'mode': []},
      {'type': 'physics_circuit', 'mode': 'ac'},
      {'type': 'physics_circuit', 'mode': 'circuit', 'topology': 'bridge'},
      {'type': 'physics_circuit', 'components': []},
      {'type': 'physics_circuit', 'topology': 'series', 'r1Ohm': -1},
      {'type': 'rc_circuit', 'c': 'bad'},
      {'type': 'rc_circuit', 't': 251},
      {'type': 'rc_circuit', 'r1': 220, 'c': 82, 't': 90.21},
      {'type': 'geometry', 'shape': 'square'},
      {'type': 'geometry', 'xMin': 'bad'},
      {'type': 'geometry', 'yMin': 5, 'yMax': 0},
      {'type': 'geometry', 'showAltitudes': 'sometimes'},
      {
        'type': 'geometry',
        'a': [0, 1],
        'b': [2, 3],
      },
      {
        'type': 'geometry',
        'a': [0, 1],
        'b': [2, 3],
        'c': [0, 'NaN'],
      },
      {
        'type': 'geometry',
        'A': [0, 0],
        'B': [1, 1],
        'C': [2, 2],
      },
      {'type': 'geometry', 'vertices': null},
      {
        'type': 'geometry',
        'vertices': [
          [0, 0],
          [1, 0],
          [0, 0],
        ],
      },
      {
        'type': 'geometry',
        'vertices': [
          [0, 0],
          [1, 0],
          [1, 1],
          [0, 1],
        ],
      },
    ]) {
      expect(EduStemV3LabSpec.tryParse(lab), isNull, reason: '$lab');
      expect(EduLabSpec.tryParse(lab), isNull, reason: '$lab');
      final json = _board(lab);
      for (final doc in [parseEduBoard(json)!, _preview(json)]) {
        expect(doc.steps.single.body, '观察变化');
        expect(doc.steps.single.lab, isNull, reason: '$lab');
        expect(doc.labCount, 0);
        expect(encodeEduBoard(doc), isNot(contains('"lab"')));
      }
    }
  });

  test('omission keeps defaults and alternative modes describe their actual inputs', () {
    void check(Map<String, Object?> lab, List<String> summary) {
      final doc = parseEduBoard(_board(lab))!;
      final restored = parseEduBoard(encodeEduBoard(doc))!;
      expect(_spec(restored), _spec(doc));
      _expectSummary(restored, summary);
    }

    check({'type': 'algorithm'}, ['冒泡排序', '初始数组']);
    check(
      {
        'type': 'bfs_grid',
        'rows': 4,
        'cols': 3,
        'walls': [
          [1, 2],
        ],
      },
      ['BFS 最短路', '4×3', '终点 (3,2)', '障碍 (1,2)'],
    );
    check({'type': 'inclined_plane', 'massKg': 3}, ['斜面受力', '质量 3 kg']);
    check({'type': 'physics_circuit', 'voltage': 9, 'r1': 220}, ['RC 充电', '电源 9 V', 'R = 220 Ω']);
    check({'type': 'circuit', 'circuitType': 'series'}, ['DC 串联', '等效电阻 ≈ 300 Ω']);
    check({'type': 'physics_circuit', 'topology': 'parallel'}, ['DC 并联', 'R₂ = 200 Ω', '等效电阻 ≈ 66.67 Ω']);
    check({'type': 'chemistry'}, ['酸碱滴定', '弱酸', '25 mL', 'pH ≈ 4.75']);
    check(
      {
        'type': 'geometry',
        'vertices': [
          [0, 0],
          [2, 0],
          [0, 1],
        ],
      },
      ['A(0, 0)', 'B(2, 0)', 'C(0, 1)', '面积 1'],
    );
  });
}
