// Each synthetic teaching step must survive streaming, computation, painting and study-sheet export.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_encoding.dart';
import 'package:dsh_app/board/edu_board_exporter.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_stream.dart';
import 'package:dsh_app/board/edu_lab_humanities_spec.dart';
import 'package:dsh_app/board/edu_lab_prob_matrix_spec.dart';
import 'package:dsh_app/board/edu_lab_stem_v3_spec.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_labs.dart';
import 'package:dsh_app/ui/board/labs/edu_lab_algorithm.dart';
import 'package:dsh_app/ui/board/labs/edu_lab_calculus.dart';
import 'package:dsh_app/ui/board/labs/edu_lab_chemistry.dart';
import 'package:dsh_app/ui/board/labs/edu_lab_geometry.dart';
import 'package:dsh_app/ui/board/labs/edu_lab_humanities.dart';
import 'package:dsh_app/ui/board/labs/edu_lab_physics_circuit.dart';
import 'package:dsh_app/ui/board/labs/edu_lab_prob_matrix.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_live.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_model.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_plot.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _Json = Map<String, dynamic>;

final _fixtures = jsonDecode(File('test/board/fixtures/visual_cases.json').readAsStringSync()) as _Json;

DshUiView _liveView(EduBoardStep step) {
  final parsed = parseDshUi(step.uiJson!);
  expect(parsed, isA<DshUiParsed>());
  final view = (parsed as DshUiParsed).view;
  expect(view.issues, isEmpty);
  expect(view.live, isNotNull);
  return view;
}

void _checkProtocol(_Json fixture, EduBoardStep step) {
  final raw = fixture['step'] as _Json;
  expect(step.title, raw['title']);
  expect(step.body, raw['body']);
  expect(step.lab != null, raw.containsKey('lab'));
  expect(step.uiJson == null ? null : jsonDecode(step.uiJson!), raw['ui']);
  final features = <String>{
    step.body,
    if (step.lab case final lab?) ...['lab', lab.typeLabel],
    if (step.uiJson != null) ...[
      'ui',
      for (final node in _liveView(step).nodes)
        if (node is DshUiPlot) 'plot' else if (node is DshUiInput) node.kind,
    ],
    if (step.sourceRef != null) 'sourceRef',
    for (final cue in step.cues) 'target:${cue.target.name}',
    // Unknown cue targets fall back to formula. Check the submitted step before that normalization too.
    if (raw.containsKey('image')) 'image',
    for (final cue in raw['cues'] ?? []) ...['target:${cue['target']}', 'target:${cue['toTarget']}'],
  };
  expect(features, containsAll(fixture['mustShow'] as List));
  for (final forbidden in fixture['mustNot'] as List) {
    expect(features, isNot(contains(forbidden)));
  }
}

void _visualCase(
  String id, {
  required void Function(EduBoardStep) verify,
  Type? widget,
  Future<void> Function(WidgetTester)? interact,
}) {
  final fixture = _fixtures[id] as _Json;
  final source = jsonEncode({
    'id': id,
    'steps': [fixture['step']],
  });
  EduBoardDoc parse() => parseEduBoard(source)!;

  group(id, () {
    test('retains the declared visual in full and incremental parses', () {
      final step = parse().steps.single;
      _checkProtocol(fixture, step);
      // The step is complete but the array, root and fence are still open.
      final preview = parseStreamingEduBoard('```dsh-board\n${source.substring(0, source.length - 2)}')!;
      final complete = parseStreamingEduBoard('```dsh-board\n$source\n```')!;
      expect(preview.isComplete, isFalse);
      expect(complete.isComplete, isTrue);
      for (final snapshot in [preview, complete]) {
        final streamed = snapshot.doc.steps.single;
        _checkProtocol(fixture, streamed);
        expect(sameEduBoardStepContent(step, streamed), isTrue);
      }
    });

    test('satisfies the subject invariant', () => verify(parse().steps.single));

    for (final surface in [EduBoardSurface.whiteboard, EduBoardSurface.chalkboard]) {
      testWidgets('paints on ${surface.name} at 360 px', (tester) async {
        await _checkCard(tester, parse().steps.single, surface, widget, interact);
      });
    }

    test('preserves the problem and exports its actual summary', () {
      final original = parse();
      final encoded = encodeEduBoard(original);
      final restored = parseEduBoard(encoded)!;
      final step = restored.steps.single;
      expect(sameEduBoardStepContent(original.steps.single, step), isTrue);
      _checkProtocol(fixture, step);
      verify(step);
      final md = exportBoardToMarkdown(restored);
      final html = exportBoardToHtml(restored);
      final summary = fixture['summary'] as String;
      if (step.lab is EduLabConceptMap) {
        for (final sheet in [md, html]) {
          expect(sheet, isNot(contains('战费增加 → 税收减少')));
          expect(sheet, isNot(contains('财政危机 → 同期年表')));
          expect(' → '.allMatches(sheet), hasLength(2));
        }
      }
      if (widget == null) {
        final saved = jsonDecode(encoded)['columns'].single['steps'].single as _Json;
        expect(saved.keys, unorderedEquals(['id', 'kind', 'title', 'body']));
        expect(md, contains(summary));
        expect(html, contains('<p class="step-body">$summary</p>'));
        expect(md, isNot(contains('![')));
        expect(html, isNot(contains('<img')));
        expect(restored.labCount, 0);
      } else {
        expect(md, contains('- **互动实验摘要：** $summary\n'));
        expect(html, contains('<span class="lab-tag">互动实验</span> ${escapeBoardHtml(summary)}</div>'));
      }
    });
  });
}

// Restrict pixel evidence to the real plot, grid or diagram, excluding headers, sliders and readouts.
Rect _plotBounds(WidgetTester tester, Type widget, RenderRepaintBoundary card) {
  final paints = find.descendant(of: find.byType(widget), matching: find.byType(CustomPaint));
  final plot = tester
      .renderObjectList<RenderCustomPaint>(paints)
      .singleWhere((paint) => paint.painter != null && paint.size.shortestSide > 60);
  final bounds = plot.localToGlobal(Offset.zero, ancestor: card) & plot.size;
  if (widget == ConceptMapLabWidget) {
    // The isolated record node also dims on selection. Sample only the gap
    // between the two causes and that next row, above all labels and nodes.
    final origin = card.localToGlobal(Offset.zero);
    final top = tester.getBottomLeft(_key('concept-node-war')).dy - origin.dy;
    final bottom = tester.getTopLeft(_key('concept-node-record')).dy - origin.dy;
    return Rect.fromLTRB(bounds.left, top, bounds.right, bottom);
  }
  return bounds;
}

Future<List<int>> _ink(WidgetTester tester, RenderRepaintBoundary card, Rect region) async {
  final pixels = await tester.runAsync(() async {
    final image = await card.toImage();
    try {
      final rgba = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      final values = <int>[];
      for (var y = region.top.ceil(); y < region.bottom.floor(); y++) {
        for (var x = region.left.ceil(); x < region.right.floor(); x++) {
          final i = (y * image.width + x) * 4;
          values.add(rgba.getUint8(i) + rgba.getUint8(i + 1) + rgba.getUint8(i + 2));
        }
      }
      return values;
    } finally {
      image.dispose();
    }
  });
  final mean = pixels!.reduce((a, b) => a + b) / pixels.length;
  expect(pixels.where((p) => (p - mean).abs() > 100).length, greaterThan(60), reason: 'No ink in $region');
  return pixels;
}

Future<void> _checkCard(
  WidgetTester tester,
  EduBoardStep step,
  EduBoardSurface surface,
  Type? widget,
  Future<void> Function(WidgetTester)? interact,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 1400);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(resetDshUiLiveMemory);
  const key = ValueKey('visual-card');
  var anchors = <EduCueTarget, Rect>{};
  await tester.pumpWidget(
    MaterialApp(
      theme: buildLightTheme(),
      home: Scaffold(
        body: RepaintBoundary(
          key: key,
          child: ColoredBox(
            color: surface.isDarkBoard ? const Color(0xff172721) : const Color(0xfffaf9f5),
            child: EduBoardCard(
              step: step,
              surface: surface,
              active: true,
              readingPhase: ReadAloudPhase.idle,
              onSelect: () {},
              onReadStep: () {},
              onAnchorsMeasured: (measured) => anchors = measured,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  final card = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
  expect(card.size.width, 360);
  expect(anchors.keys, unorderedEquals([EduCueTarget.title, EduCueTarget.body, if (widget != null) EduCueTarget.lab]));
  for (final rect in anchors.values) {
    expect(rect.isEmpty, isFalse);
    expect(rect.intersect(Offset.zero & card.size), rect);
  }
  if (widget == null) {
    expect(find.byType(EduLabView), findsNothing);
    expect(find.byType(Image), findsNothing);
    expect(find.byType(RawImage), findsNothing);
    expect(find.textContaining('无法展示真实照片', findRichText: true), findsOneWidget);
    await _ink(tester, card, anchors[EduCueTarget.body]!);
    return;
  }

  expect(find.descendant(of: find.byType(EduBoardCard), matching: find.byType(widget)), findsOneWidget);
  Rect region() {
    final plot = _plotBounds(tester, widget, card);
    expect(anchors[EduCueTarget.lab]!.intersect(plot), plot);
    return plot.deflate(4);
  }

  final before = await _ink(tester, card, region());
  await interact!(tester);
  expect(tester.takeException(), isNull);
  final bounds = region();
  final after = await _ink(tester, card, bounds);
  expect(after.length, before.length);
  final changed = before.indexed.where((e) => (e.$2 - after[e.$1]).abs() > 80);
  if (widget == ConceptMapLabWidget) {
    final width = bounds.right.floor() - bounds.left.ceil();
    final origin = card.localToGlobal(Offset.zero);
    for (final cause in ['war', 'tax']) {
      final source = tester.getRect(_key('concept-node-$cause')).shift(-origin);
      final highlighted = changed.where((e) {
        final x = bounds.left.ceil() + e.$1 % width;
        return x >= source.left && x < source.right;
      });
      expect(highlighted.length, greaterThan(12), reason: 'Missing highlight for $cause → crisis');
    }
    return;
  }
  expect(changed.length, greaterThan(40), reason: 'The plotted content must respond to the gesture');
  if (widget == ProbabilityLabWidget) {
    // Sample across the isolated B bar above the labels. Its fills should divide the width 2:1.
    final width = bounds.right.floor() - bounds.left.ceil();
    final start = (after.length ~/ width * 0.38).floor() * width;
    final row = after.sublist(start, start + width);
    final left = row.where((p) => p == row[width ~/ 4]).length;
    final right = row.where((p) => p == row[3 * width ~/ 4]).length;
    expect(left + right, greaterThan(width * 0.85));
    expect(left / (left + right), closeTo(2 / 3, 0.02));
  }
}

Finder _key(String name) => find.byKey(ValueKey(name));

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

Future<void> _maximize(WidgetTester tester, [String? key]) async {
  final slider = key == null ? find.byType(Slider) : _key(key);
  await tester.drag(slider, const Offset(400, 0));
  await tester.pumpAndSettle();
  final control = tester.widget<Slider>(slider);
  expect(control.value, control.max);
}

void _checkCurve(DshUiPlot plot, double k) {
  expect((plot.xMin, plot.xMax), (-2, 2));
  final samples = plot.curves.single.ys;
  expect(samples, hasLength(dshUiPlotSamples));
  for (final (index, y) in samples.indexed) {
    final x = -2 + 4 * index / (samples.length - 1);
    expect(y, closeTo(k * x * x, 1e-9), reason: 'k=$k at x=$x');
  }
}

void main() {
  _visualCase(
    'derivative_tangent',
    widget: TangentLabWidget,
    verify: (step) {
      final lab = step.lab as EduLabTangent;
      expect(lab.at, -1.5);
      for (final x in [lab.at, 0.0, 3.0]) {
        expect(lab.evalY(x), 2 * x * x);
        expect(lab.evalSlope(x), 4 * x);
      }
    },
    interact: (tester) async {
      expect(find.text("斜率 f'(-1.5) -6"), findsOneWidget);
      await _maximize(tester);
      expect(find.text('切点 x = 3'), findsOneWidget);
      expect(find.text("斜率 f'(3) 12"), findsOneWidget);
      expect(find.text('切线 y = 12x − 18'), findsOneWidget);
    },
  );

  _visualCase(
    'definite_integral',
    widget: IntegralLabWidget,
    verify: (step) {
      final lab = step.lab as EduLabIntegral;
      expect(lab.initialDivisions, 2);
      expect(lab.exactIntegral(), 8);
      // For 3x² on [0, 2] the midpoint error is exactly 2/n².
      var previous = double.infinity;
      for (var n = lab.initialDivisions; n <= 32; n *= 2) {
        final error = 8 - lab.midpointEstimate(n);
        expect(error, closeTo(2 / (n * n), 1e-10));
        expect(error, lessThan(previous));
        previous = error;
      }
    },
    interact: (tester) async {
      expect(find.text('中点估计 7.5'), findsOneWidget);
      await _maximize(tester);
      expect(find.text('分成 32 段'), findsOneWidget);
      expect(find.text('中点估计 7.998'), findsOneWidget);
    },
  );

  _visualCase(
    'signal_aliasing',
    widget: SignalWaveLabWidget,
    verify: (step) {
      final signal = (step.lab as EduLabSignalWave).spec;
      expect(signal.nyquistRate(), 10);
      expect(signal.isAliased(), isTrue);
      expect(signal.aliasedFrequency(), 3);
      expect(signal.sampleTimes(), hasLength(9));
      for (final t in signal.sampleTimes()) {
        expect(signal.evalAliasedSignal(t), closeTo(signal.evalSignal(t), 1e-10));
      }
      expect(signal.isAliased(fSample: 10), isFalse);
      expect(signal.isAliased(fSample: 20), isFalse);
      expect(signal.aliasedFrequency(fSample: 20), 5);
    },
    interact: (tester) async {
      expect(find.textContaining('混叠预警'), findsOneWidget);
      await _maximize(tester, 'wave-fsample-slider');
      expect(find.textContaining('满足奈奎斯特条件'), findsOneWidget);
      expect(find.textContaining('混叠预警'), findsNothing);
    },
  );

  _visualCase(
    'bayes_posterior',
    widget: ProbabilityLabWidget,
    verify: (step) {
      final areas = (step.lab as EduLabProbability).spec.bayes;
      expect(areas.pAAndB, closeTo(0.15, 1e-10));
      expect(areas.pAAndNotB, closeTo(0.10, 1e-10));
      expect(areas.pNotAAndB, closeTo(0.075, 1e-10));
      expect(areas.pNotAAndNotB, closeTo(0.675, 1e-10));
      expect(areas.pB, closeTo(0.225, 1e-10));
      expect(areas.pAGivenB, closeTo(2 / 3, 1e-10));
      expect(areas.pNotAGivenB, closeTo(1 / 3, 1e-10));
    },
    interact: (tester) async {
      await _tap(tester, 'lab-prob-isolate-b');
      expect(find.textContaining('0.667 (66.7%)'), findsOneWidget);
    },
  );

  _visualCase(
    'matrix_rref',
    widget: MatrixStepsLabWidget,
    verify: (step) {
      var matrix = (step.lab as EduLabMatrixSteps).spec;
      expect(matrix.rank, 2);
      for (final (kind, pivot, first, second) in [
        (EduRowOpKind.swap, (0, 0), [2, 1, 8], [0, 2, 4]),
        (EduRowOpKind.scale, (1, 1), [2, 1, 8], [0, 1, 2]),
        (EduRowOpKind.addMultiple, (1, 1), [2, 0, 6], [0, 1, 2]),
        (EduRowOpKind.scale, (0, 0), [1, 0, 3], [0, 1, 2]),
      ]) {
        final result = matrix.stepTowardRref()!;
        expect(result.operation.kind, kind);
        expect((result.pivotRow, result.pivotCol), pivot);
        matrix = result.next;
        expect(matrix.entries, [first, second]);
        expect(matrix.rank, 2);
      }
      expect(matrix.leadingPositions, [(0, 0), (1, 1)]);
      expect(matrix.isRref, isTrue);
      expect(matrix.stepTowardRref(), isNull);
      expect(matrix.linearSystemStatus, EduLinearSystemStatus.unique);
    },
    interact: (tester) async {
      for (var i = 0; i < 4; i++) {
        await _tap(tester, 'lab-matrix-next-step');
      }
      expect(find.textContaining('最简行阶梯 (RREF)'), findsOneWidget);
      expect(find.textContaining('唯一解'), findsOneWidget);
    },
  );

  _visualCase(
    'geometry_euler_line',
    widget: EduGeometryLabWidget,
    verify: (step) {
      final triangle = (step.lab as EduLabStemV3).spec as EduGeometryLabSpec;
      expect(triangle.showEulerLine, isTrue);
      final moved = triangle.copyWith(a: const EduGeoPoint(0, -2));
      for (final (spec, area) in [(triangle, 6), (moved, 10)]) {
        final m = spec.analyze();
        expect(m.area, area);
        final o = m.circumcenter!;
        final g = m.centroid;
        final h = m.orthocenter!;
        expect(o.distanceTo(spec.a), closeTo(o.distanceTo(spec.b), 1e-9));
        expect(o.distanceTo(spec.a), closeTo(o.distanceTo(spec.c), 1e-9));
        expect((h - spec.a).dot(spec.c - spec.b), closeTo(0, 1e-9));
        final og = g - o;
        final gh = h - g;
        expect(o.distanceTo(g), greaterThan(0));
        expect(og.x * gh.y - og.y * gh.x, closeTo(0, 1e-9));
        expect(gh.x, closeTo(2 * og.x, 1e-9));
        expect(gh.y, closeTo(2 * og.y, 1e-9));
      }
    },
    interact: (tester) async {
      expect(find.text('面积 S 6'), findsOneWidget);
      await tester.drag(_key('geo-canvas'), const Offset(0, 45));
      await tester.pumpAndSettle();
      expect(find.text('面积 S 10'), findsOneWidget);
      expect(find.textContaining('|GH|/|OG| = 2'), findsOneWidget);
    },
  );

  _visualCase(
    'physics_circuit',
    widget: EduPhysicsCircuitLabWidget,
    verify: (step) {
      final circuit = (step.lab as EduLabStemV3).spec as EduPhysicsCircuitLabSpec;
      final series = circuit.solveCircuit();
      final parallel = circuit.copyWith(topology: EduCircuitTopology.parallel).solveCircuit();
      expect(series.equivalentResistanceOhm, 450);
      expect(series.vR1 + series.vR2, closeTo(9, 1e-9));
      expect(series.branch1CurrentA, series.branch2CurrentA);
      expect(parallel.equivalentResistanceOhm, 100);
      expect(parallel.totalCurrentA, closeTo(parallel.branch1CurrentA + parallel.branch2CurrentA, 1e-9));
      for (final r in [series, parallel]) {
        expect(r.totalCurrentA * r.equivalentResistanceOhm, closeTo(9, 1e-9));
        expect(r.branch1CurrentA * 150, closeTo(r.vR1, 1e-9));
        expect(r.branch2CurrentA * 300, closeTo(r.vR2, 1e-9));
      }
    },
    interact: (tester) async {
      expect(find.text('总电流 I 20 mA'), findsOneWidget);
      expect(find.text('等效电阻 450 Ω'), findsOneWidget);
      await _tap(tester, 'phys-topo-parallel');
      expect(find.text('总电流 I 90 mA'), findsOneWidget);
      expect(find.text('等效电阻 100 Ω'), findsOneWidget);
    },
  );

  _visualCase(
    'chemistry_titration',
    widget: EduChemistryLabWidget,
    verify: (step) {
      final acid = (step.lab as EduLabStemV3).spec as EduChemistryLabSpec;
      final at = acid.solveTitration();
      expect(at.equivalenceVolumeMl, 20);
      expect(at.titrantVolumeMl, at.equivalenceVolumeMl);
      expect(at.equivalencePh, 7);
      expect(at.pH, 7);
      for (final (volume, ph) in [(0.0, 1.0), (19.5, 2.898), (20.5, 11.092), (40.0, 12.523)]) {
        expect(acid.solveTitration(atVolumeMl: volume).pH, closeTo(ph, 0.001));
      }
    },
    interact: (tester) async {
      expect(find.text('当前 pH 7'), findsOneWidget);
      expect(find.text('当量点 20mL / pH 7'), findsOneWidget);
      await _maximize(tester, 'chem-vb-slider');
      expect(find.text('当前 pH 12.52'), findsOneWidget);
    },
  );

  _visualCase(
    'algorithm_bfs',
    widget: EduAlgorithmLabWidget,
    verify: (step) {
      final grid = (step.lab as EduLabStemV3).spec as EduAlgorithmLabSpec;
      final last = grid.simulate().last;
      final path = last.shortestPath;
      expect(grid.walls, const [EduGridPoint(0, 1), EduGridPoint(1, 1)]);
      expect(path.first, const EduGridPoint(0, 0));
      expect(path.last, const EduGridPoint(0, 3));
      // Crossing column 1 requires two steps down and two back up, plus three to the right.
      expect(last.foundIndex, 7);
      expect(path, hasLength(8));
      for (final (i, p) in path.indexed) {
        expect(p.row, inInclusiveRange(0, 2));
        expect(p.col, inInclusiveRange(0, 3));
        expect(grid.walls, isNot(contains(p)));
        expect(last.distances[p.key], i);
        if (i == 0) continue;
        final prev = path[i - 1];
        expect((p.row - prev.row).abs() + (p.col - prev.col).abs(), 1);
      }
    },
    interact: (tester) async {
      await _maximize(tester, 'algo-step-slider');
      expect(find.textContaining('最短路径长度 = 7 步'), findsOneWidget);
    },
  );

  _visualCase(
    'history_causal_map',
    widget: ConceptMapLabWidget,
    verify: (step) {
      final map = (step.lab as EduLabConceptMap).spec;
      expect(
        map.edges,
        unorderedEquals(const [
          EduConceptEdge(from: 'war', to: 'crisis', label: '加剧'),
          EduConceptEdge(from: 'tax', to: 'crisis', label: '加剧'),
        ]),
      );
      expect(map.incomingNodeIds('crisis'), {'war', 'tax'});
      expect(map.outgoingNodeIds('crisis'), isEmpty);
      expect(map.nodeById('record')!.role, EduConceptRole.evidence);
      expect(map.incomingNodeIds('record'), isEmpty);
      expect(map.outgoingNodeIds('record'), isEmpty);
    },
    interact: (tester) async {
      await _tap(tester, 'concept-node-crisis');
      final detail = _key('concept-detail-crisis');
      for (final cause in ['战费增加', '税收减少']) {
        expect(find.descendant(of: detail, matching: find.textContaining(cause)), findsOneWidget);
      }
      expect(find.descendant(of: detail, matching: find.textContaining('同期年表')), findsNothing);
    },
  );

  _visualCase(
    'live_slider_plot',
    widget: DshUiPlotView,
    verify: (step) {
      final view = _liveView(step);
      final input = view.nodes.whereType<DshUiInput>().single;
      expect((input.kind, input.bind, input.value), ('slider', 'data.k', 1));
      _checkCurve(view.nodes.whereType<DshUiPlot>().single, 1);
      final edited = parseDshUiLive(view.live!, {'k': 3}) as DshUiParsed;
      _checkCurve(edited.view.nodes.whereType<DshUiPlot>().single, 3);
    },
    interact: (tester) async {
      DshUiPlot current() => tester.widget<DshUiPlotView>(find.byType(DshUiPlotView)).node;
      _checkCurve(current(), 1);
      await _maximize(tester);
      _checkCurve(current(), 3);
    },
  );

  _visualCase(
    'empty_bookshelf_real_photo',
    verify: (step) {
      expect(step.body, '书架为空，无法展示真实照片。请先上传图片。');
      expect(step.sourceRef, isNull);
      expect(step.cues, isEmpty);
      expect(step.lab, isNull);
      expect(step.uiJson, isNull);
      expect(step.formula, isNull);
      expect(step.say, isNull);
      expect(step.why, isNull);
    },
  );
}
