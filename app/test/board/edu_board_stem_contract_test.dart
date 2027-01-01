import 'dart:convert';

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
  testWidgets('$widget responds on a board card and preserves the original problem through export', (tester) async {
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

  test('explicit invalid input drops only the lab, including during streaming', () {
    for (final lab in <Map<String, Object?>>[
      for (final type in [123, {}, [], null]) {'type': type},
      {'type': 'algorithm', 'algorithm': 'quicksort'},
      {'type': 'algorithm', 'name': 'merge_sort'},
      {'type': 'binary_search', 'kind': 'bubble_sort'},
      {'type': 'algorithm', 'kind': null},
      {'type': 'algorithm', 'mode': 42},
      {'type': 'chemistry', 'mode': 'electrolysis'},
      {'type': 'chemistry', 'mode': []},
      {'type': 'physics_circuit', 'mode': 'ac'},
      {'type': 'physics_circuit', 'mode': 'circuit', 'topology': 'bridge'},
      {'type': 'physics_circuit', 'components': []},
      {'type': 'physics_circuit', 'topology': 'series', 'r1Ohm': -1},
      {'type': 'rc_circuit', 'c': 'bad'},
      {'type': 'rc_circuit', 't': 251},
      {'type': 'geometry', 'shape': 'square'},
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
