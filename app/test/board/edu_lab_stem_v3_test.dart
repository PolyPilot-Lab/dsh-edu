import 'dart:math' as math;

import 'package:dsh_app/board/edu_lab_stem_v3_spec.dart';
import 'package:dsh_app/ui/board/edu_board_labs.dart';
import 'package:dsh_app/ui/board/labs/edu_lab_algorithm.dart';
import 'package:dsh_app/ui/board/labs/edu_lab_chemistry.dart';
import 'package:dsh_app/ui/board/labs/edu_lab_geometry.dart';
import 'package:dsh_app/ui/board/labs/edu_lab_physics_circuit.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrapLab(
  Widget child, {
  bool dark = false,
  double width = 360,
  ValueChanged<bool>? onLockChanged,
}) {
  Widget body = SizedBox(
    width: width,
    child: SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: child,
      ),
    ),
  );
  if (onLockChanged != null) {
    body = EduBoardGestureLock(onLockChanged: onLockChanged, child: body);
  }
  return MaterialApp(
    theme: dark ? buildDarkTheme() : buildLightTheme(),
    home: Scaffold(body: Center(child: body)),
  );
}

int _countInversions(List<int> arr) {
  var inv = 0;
  for (var i = 0; i < arr.length; i++) {
    for (var j = i + 1; j < arr.length; j++) {
      if (arr[i] > arr[j]) inv++;
    }
  }
  return inv;
}

void main() {
  group('EduAlgorithmSimulator deterministic traces & invariants', () {
    test('bubble sort produces sorted array, exact inversion swap count, and valid POE prompts', () {
      const input = [6, 2, 8, 4, 1, 7, 3];
      final spec = EduAlgorithmLabSpec(kind: EduAlgorithmKind.bubbleSort, initialArray: input);
      final frames = spec.simulate();

      expect(frames.length, greaterThan(5));
      expect(frames.first.array, input);
      expect(frames.last.array, [1, 2, 3, 4, 6, 7, 8]);
      expect(frames.last.swaps, _countInversions(input));
      expect(frames.last.sortedBoundary, 0);

      // Verify POE prompts accurately predict whether next step swaps
      final poeFrames = frames.where((f) => f.poePrompt != null).toList();
      expect(poeFrames, isNotEmpty);
      for (final f in poeFrames) {
        if (f.activeI != null && f.activeJ != null) {
          final shouldSwap = f.array[f.activeI!] > f.array[f.activeJ!];
          expect(f.poePrompt!.correctIndex, shouldSwap ? 0 : 1);
        }
      }
    });

    test('bubble sort exits early on already-sorted input with zero swaps', () {
      final spec = EduAlgorithmLabSpec(kind: EduAlgorithmKind.bubbleSort, initialArray: const [1, 2, 3, 4, 5]);
      final frames = spec.simulate();
      expect(frames.last.array, [1, 2, 3, 4, 5]);
      expect(frames.last.swaps, 0);
      expect(frames.last.comparisons, 4);
    });

    test('insertion sort sorts correctly and preserves exact inversion shift count', () {
      const input = [5, 1, 4, 2, 8, 3];
      final spec = EduAlgorithmLabSpec(kind: EduAlgorithmKind.insertionSort, initialArray: input);
      final frames = spec.simulate();

      expect(frames.last.array, [1, 2, 3, 4, 5, 8]);
      expect(frames.last.swaps, _countInversions(input));
      expect(frames.last.sortedBoundary, input.length);
    });

    test('binary search finds existing target index and reports -1 when absent', () {
      final foundSpec = EduAlgorithmLabSpec(
        kind: EduAlgorithmKind.binarySearch,
        initialArray: const [9, 1, 5, 3, 7, 11, 13],
        target: 7,
      );
      final foundFrames = foundSpec.simulate();
      final idx = foundFrames.last.foundIndex;
      expect(idx, isNotNull);
      expect(idx, greaterThanOrEqualTo(0));
      expect(foundFrames.last.array[idx!], 7);
      expect(foundFrames.last.comparisons, lessThanOrEqualTo(3));

      final missingSpec = foundSpec.copyWith(target: 6);
      final missingFrames = missingSpec.simulate();
      expect(missingFrames.last.foundIndex, -1);
    });

    test('BFS grid finds exact shortest path avoiding walls and detects unreachable goal', () {
      final spec = EduAlgorithmLabSpec(
        kind: EduAlgorithmKind.bfsGrid,
        gridRows: 4,
        gridCols: 4,
        start: const EduGridPoint(0, 0),
        goal: const EduGridPoint(3, 3),
        walls: const [EduGridPoint(0, 1), EduGridPoint(1, 1), EduGridPoint(2, 1)],
      );
      final frames = spec.simulate();
      final last = frames.last;
      expect(last.shortestPath, isNotEmpty);
      expect(last.shortestPath.first, spec.start);
      expect(last.shortestPath.last, spec.goal);
      expect(last.foundIndex, last.shortestPath.length - 1);
      // Must go down to (3,0), then right across bottom row -> 6 steps!
      expect(last.foundIndex, 6);
      for (var i = 0; i < last.shortestPath.length - 1; i++) {
        final a = last.shortestPath[i];
        final b = last.shortestPath[i + 1];
        expect((a.row - b.row).abs() + (a.col - b.col).abs(), 1);
        expect(spec.walls.contains(b), isFalse);
      }

      final blocked = spec.copyWith(
        walls: const [EduGridPoint(0, 1), EduGridPoint(1, 1), EduGridPoint(2, 1), EduGridPoint(3, 1)],
      );
      expect(blocked.simulate().last.foundIndex, -1);
      expect(blocked.simulate().last.shortestPath, isEmpty);
    });
  });

  group('EduPhysicsCircuitSolver exact mechanics & circuit equations', () {
    test('inclined plane yields exact static equilibrium when tan(theta) <= mu', () {
      // tan(20 deg) ~= 0.36397 <= 0.50 -> block stays strictly at rest.
      final res = EduPhysicsCircuitSolver.solveInclinedPlane(
        massKg: 3.0,
        angleDeg: 20.0,
        frictionMu: 0.50,
      );
      expect(res.isStaticEquilibrium, isTrue);
      expect(res.accelerationMs2, 0.0);
      expect(res.netForceN, 0.0);
      expect(res.frictionForceN, closeTo(res.parallelGravityN, 1e-12));
      expect(res.finalKineticJ, 0.0);
      expect(res.finalSpeedMs, 0.0);
    });

    test('inclined plane sliding satisfies Newton II and conservation of energy Ep = Ek + Q', () {
      final res = EduPhysicsCircuitSolver.solveInclinedPlane(
        massKg: 2.0,
        angleDeg: 30.0,
        frictionMu: 0.2,
        gravity: 9.8,
        slopeLengthM: 5.0,
      );
      final rad = 30.0 * math.pi / 180.0;
      final expectedA = 9.8 * (math.sin(rad) - 0.2 * math.cos(rad));
      expect(res.isStaticEquilibrium, isFalse);
      expect(res.parallelGravityN, closeTo(9.8, 1e-12));
      expect(res.normalForceN, closeTo(19.6 * math.cos(rad), 1e-12));
      expect(res.accelerationMs2, closeTo(expectedA, 1e-12));
      expect(res.finalKineticJ + res.thermalLossJ, closeTo(res.initialPotentialJ, 1e-12));
      expect(res.finalSpeedMs, closeTo(math.sqrt(2 * expectedA * 5.0), 1e-12));
    });

    test('DC series and parallel circuits obey Ohm & Kirchhoff laws exactly', () {
      final series = EduPhysicsCircuitSolver.solveCircuit(
        topology: EduCircuitTopology.series,
        voltageV: 12.0,
        r1Ohm: 100.0,
        r2Ohm: 200.0,
        capacitanceUf: 500.0,
        timeMs: 0.0,
      );
      expect(series.equivalentResistanceOhm, closeTo(300.0, 1e-12));
      expect(series.totalCurrentA, closeTo(0.04, 1e-12));
      expect(series.vR1, closeTo(4.0, 1e-12));
      expect(series.vR2, closeTo(8.0, 1e-12));
      expect(series.vR1 + series.vR2, closeTo(12.0, 1e-12));
      expect(series.totalPowerW, closeTo(0.48, 1e-12));

      final parallel = EduPhysicsCircuitSolver.solveCircuit(
        topology: EduCircuitTopology.parallel,
        voltageV: 12.0,
        r1Ohm: 100.0,
        r2Ohm: 200.0,
        capacitanceUf: 500.0,
        timeMs: 0.0,
      );
      expect(parallel.equivalentResistanceOhm, closeTo(200.0 / 3.0, 1e-12));
      expect(parallel.branch1CurrentA, closeTo(0.12, 1e-12));
      expect(parallel.branch2CurrentA, closeTo(0.06, 1e-12));
      expect(parallel.branch1CurrentA + parallel.branch2CurrentA, closeTo(parallel.totalCurrentA, 1e-12));
      expect(parallel.vR1, 12.0);
      expect(parallel.vR2, 12.0);
    });

    test('RC charging satisfies tau = RC and V_C(tau) = (1 - 1/e) * V ~= 0.63212 * V', () {
      // R = 1000 Ohm, C = 100 uF => tau = 0.1 s = 100 ms.
      final atTau = EduPhysicsCircuitSolver.solveCircuit(
        topology: EduCircuitTopology.rcCharging,
        voltageV: 10.0,
        r1Ohm: 1000.0,
        r2Ohm: 200.0,
        capacitanceUf: 100.0,
        timeMs: 100.0,
      );
      expect(atTau.tauMs, closeTo(100.0, 1e-12));
      expect(atTau.capacitorVoltageV, closeTo(10.0 * (1.0 - math.exp(-1.0)), 1e-9));
      expect(atTau.capacitorVoltageV / 10.0, closeTo(0.6321205588, 1e-6));
      expect(atTau.capacitorVoltageV + atTau.vR1, closeTo(10.0, 1e-12));
      expect(atTau.capacitorVoltageAtMs(500.0) / 10.0, closeTo(1.0 - math.exp(-5.0), 1e-9));
    });

    test('RC time is bounded by five actual time constants when parsing or changing R and C', () {
      final spec = EduPhysicsCircuitLabSpec.tryParse({'type': 'rc_circuit', 'r1': 1000, 'c': 2000, 't': 10000})!;
      expect(spec.timeMs, 10000);
      expect(spec.toJson()['timeMs'], 10000);
      expect(spec.solveCircuit().capacitorVoltageV, closeTo(12 * (1 - math.exp(-5)), 1e-9));
      final shorter = spec.copyWith(r1Ohm: 10, capacitanceUf: 10);
      expect(shorter.timeMs, 0.5);
      expect(shorter.solveCircuit().timeMs, 5 * shorter.solveCircuit().tauMs);
      final longest = spec.copyWith(r1Ohm: 5000, capacitanceUf: 6000, timeMs: 60000);
      expect(longest.timeMs, 50000);
      expect(longest.copyWith(timeMs: -1).timeMs, 0);
    });
  });

  group('EduChemistrySolver exact acid-base titration & Le Chatelier equilibrium', () {
    test('strong acid + strong base gives pH=1.0 initially, exact pH=7.0 at equivalence, and monotonic curve', () {
      final spec = EduChemistryLabSpec(
        acidStrength: EduAcidStrength.strong,
        acidVolumeMl: 25.0,
        acidMolarity: 0.10,
        baseMolarity: 0.10,
      );
      final s0 = spec.solveTitration(atVolumeMl: 0.0);
      final sEq = spec.solveTitration(atVolumeMl: 25.0);
      final sPost = spec.solveTitration(atVolumeMl: 35.0);

      expect(s0.pH, closeTo(1.0, 1e-6));
      expect(sEq.pH, closeTo(7.0, 1e-9));
      expect(sPost.pH, closeTo(14.0 + math.log(1.0 / 60.0) / math.ln10, 1e-4));
      expect(s0.methylOrangeState, '红色');
      expect(s0.phenolphthaleinState, '无色');
      expect(sPost.phenolphthaleinState, '玫红色');
      expect(sPost.methylOrangeState, '黄色');

      var prev = -1.0;
      for (var v = 0.0; v <= 50.0; v += 2.5) {
        final ph = spec.solveTitration(atVolumeMl: v).pH;
        expect(ph, greaterThan(prev));
        prev = ph;
      }
    });

    test('weak acid titration satisfies pH == pKa at half-equivalence and basic hydrolysis pH > 8 at equivalence', () {
      const ka = 1.8e-5;
      final expectedPka = -math.log(ka) / math.ln10;
      final spec = EduChemistryLabSpec(
        acidStrength: EduAcidStrength.weak,
        acidVolumeMl: 25.0,
        acidMolarity: 0.10,
        baseMolarity: 0.10,
        acidKa: ka,
      );

      final half = spec.solveTitration(atVolumeMl: 12.5);
      final eq = spec.solveTitration(atVolumeMl: 25.0);

      expect(half.pKa, closeTo(expectedPka, 1e-9));
      expect(half.pH, closeTo(expectedPka, 2e-3));
      expect(half.zoneLabel, contains('pKa'));
      // Exact acetate hydrolysis: Kb = 1e-14/1.8e-5 = 5.556e-10, c = 0.05M => [OH-] ~= 5.27e-6 => pH ~= 8.722
      expect(eq.pH, closeTo(8.722, 0.01));
    });

    test('Le Chatelier van t Hoff shift predicts exact direction for temperature, pressure, and concentration', () {
      // Exothermic Haber-Bosch: N2 + 3H2 <=> 2NH3 (DeltaH = -92.4, Delta n = -2)
      final base = EduChemistryLabSpec(mode: EduChemistryMode.equilibrium);
      expect(base.solveEquilibrium().shift, EduEquilibriumShift.balanced);

      // Heating exothermic reaction lowers K(T) -> Q > K -> reverse shift
      final heated = base.copyWith(temperatureK: 420.0).solveEquilibrium();
      expect(heated.kAtT, lessThan(base.referenceK));
      expect(heated.shift, EduEquilibriumShift.reverse);

      // Increasing pressure with Delta n = -2 lowers Q -> Q < K -> forward shift
      final compressed = base.copyWith(pressureAtm: 3.0).solveEquilibrium();
      expect(compressed.reactionQuotientQ, lessThan(compressed.kAtT));
      expect(compressed.shift, EduEquilibriumShift.forward);

      // Increasing reactant concentration lowers Q -> forward shift
      final addedReactant = base.copyWith(reactantFactor: 2.0).solveEquilibrium();
      expect(addedReactant.shift, EduEquilibriumShift.forward);

      // Endothermic N2O4 <=> 2NO2 (DeltaH = +57.2, Delta n = +1)
      final endo = base.copyWith(
        reactionEquation: 'N₂O₄(g) ⇌ 2NO₂(g)',
        coeffA: 1,
        coeffB: 0,
        coeffC: 2,
        coeffD: 0,
        deltaHKj: 57.2,
      );
      expect(endo.copyWith(temperatureK: 380.0).solveEquilibrium().shift, EduEquilibriumShift.forward);
      expect(endo.copyWith(pressureAtm: 2.5).solveEquilibrium().shift, EduEquilibriumShift.reverse);
    });
  });

  group('EduGeometrySolver Euclidean invariants & Euler line', () {
    test('scalene triangle preserves 180 deg sum, Shoelace == Heron, circumradius, orthogonality, and G=(2O+H)/3', () {
      final a = const EduGeoPoint(-3.0, -2.0);
      final b = const EduGeoPoint(4.0, -2.0);
      final c = const EduGeoPoint(1.2, 3.2);
      final m = EduGeometrySolver.analyze(a, b, c);

      expect(m.isDegenerate, isFalse);
      expect(m.angleSumDeg, closeTo(180.0, 1e-9));
      expect(m.area, closeTo(m.heronArea, 1e-9));

      final o = m.circumcenter!;
      final h = m.orthocenter!;
      final g = m.centroid;

      // Circumcenter equidistant from all three vertices
      expect(o.distanceTo(a), closeTo(m.circumradius, 1e-9));
      expect(o.distanceTo(b), closeTo(m.circumradius, 1e-9));
      expect(o.distanceTo(c), closeTo(m.circumradius, 1e-9));

      // Orthocenter orthogonality: (H - A) perp (B - C), etc.
      expect((h - a).dot(b - c), closeTo(0.0, 1e-9));
      expect((h - b).dot(c - a), closeTo(0.0, 1e-9));
      expect((h - c).dot(a - b), closeTo(0.0, 1e-9));

      // Euler line collinearity & exact 1:2 ratio G = (2O + H)/3
      expect(m.eulerIdentityError, lessThan(1e-12));
      expect(g.x, closeTo((2 * o.x + h.x) / 3.0, 1e-12));
      expect(g.y, closeTo((2 * o.y + h.y) / 3.0, 1e-12));
      expect(m.ghDistance, closeTo(2.0 * m.ogDistance, 1e-9));
    });

    test('3-4-5 right triangle, equilateral triangle, and collinear degenerate points behave accurately', () {
      final right = EduGeometrySolver.analyze(
        const EduGeoPoint(0, 0),
        const EduGeoPoint(4, 0),
        const EduGeoPoint(0, 3),
      );
      expect(right.classification, '直角三角形');
      expect(right.area, closeTo(6.0, 1e-9));
      expect(right.circumradius, closeTo(2.5, 1e-9));
      expect(right.circumcenter!.x, closeTo(2.0, 1e-9));
      expect(right.circumcenter!.y, closeTo(1.5, 1e-9));
      expect(right.orthocenter!.x, closeTo(0.0, 1e-9));
      expect(right.orthocenter!.y, closeTo(0.0, 1e-9));

      final eq = EduGeometrySolver.analyze(
        const EduGeoPoint(-2, 0),
        const EduGeoPoint(2, 0),
        EduGeoPoint(0, 2 * math.sqrt(3)),
      );
      expect(eq.isEquilateral, isTrue);
      expect(eq.angleADeg, closeTo(60.0, 1e-9));
      expect(eq.angleBDeg, closeTo(60.0, 1e-9));
      expect(eq.angleCDeg, closeTo(60.0, 1e-9));

      final deg = EduGeometrySolver.analyze(
        const EduGeoPoint(0, 0),
        const EduGeoPoint(2, 2),
        const EduGeoPoint(4, 4),
      );
      expect(deg.isDegenerate, isTrue);
      expect(deg.area, 0.0);
      expect(deg.circumcenter, isNull);
    });
  });

  group('EduStemV3LabSpec JSON round-trip & alias parsing', () {
    test('round-trips all 4 specs and rejects unknown types', () {
      final specs = <EduStemV3LabSpec>[
        EduAlgorithmLabSpec(
          kind: EduAlgorithmKind.binarySearch,
          initialArray: const [9, 3, 7, 1, 5],
          target: 7,
          label: '二分查找演示',
        ),
        EduPhysicsCircuitLabSpec(
          mode: EduPhysicsCircuitMode.dcRcCircuit,
          topology: EduCircuitTopology.rcCharging,
          voltageV: 15.0,
          r1Ohm: 220.0,
          capacitanceUf: 470.0,
          timeMs: 60.0,
          label: 'RC 充电电路',
        ),
        EduChemistryLabSpec(
          mode: EduChemistryMode.equilibrium,
          reactionEquation: 'N₂O₄(g) ⇌ 2NO₂(g)',
          coeffA: 1,
          coeffB: 0,
          coeffC: 2,
          coeffD: 0,
          deltaHKj: 57.2,
          temperatureK: 350.0,
          pressureAtm: 2.0,
          reactantFactor: 1.5,
          label: '化学平衡实验',
        ),
        const EduGeometryLabSpec(
          a: EduGeoPoint(-2.5, -1.5),
          b: EduGeoPoint(3.5, -1.5),
          c: EduGeoPoint(0.8, 3.0),
          showAltitudes: true,
          label: '欧拉线探索',
        ),
      ];

      for (final spec in specs) {
        final parsed = EduStemV3LabSpec.tryParse(spec.toJson());
        expect(parsed, equals(spec));
      }

      // Verify shortcut aliases
      expect(EduStemV3LabSpec.tryParse({'type': 'bfs_grid'}), isA<EduAlgorithmLabSpec>());
      expect(EduStemV3LabSpec.tryParse({'type': 'rc_circuit'}), isA<EduPhysicsCircuitLabSpec>());
      expect(EduStemV3LabSpec.tryParse({'type': 'titration'}), isA<EduChemistryLabSpec>());
      expect(EduStemV3LabSpec.tryParse({'type': 'euler_line'}), isA<EduGeometryLabSpec>());
      expect(EduStemV3LabSpec.tryParse({'type': 'unknown_widget'}), isNull);
    });
  });

  group('Widget interaction, light/dark themes & responsive zero-overflow tests', () {
    testWidgets('EduAlgorithmLabWidget steps, checks POE prediction, and switches algorithms', (tester) async {
      final reports = <String>[];
      await tester.pumpWidget(
        _wrapLab(
          EduAlgorithmLabWidget(
            spec: EduAlgorithmLabSpec(initialArray: const [5, 2, 4, 1]),
            onInteractionReport: reports.add,
          ),
          width: 380,
        ),
      );
      await tester.pumpAndSettle();

      // POE prediction card visible on step 0
      expect(find.byKey(const ValueKey('algo-poe-card')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('algo-poe-opt-0')));
      await tester.pumpAndSettle();
      expect(find.textContaining('预测命中'), findsOneWidget);

      // Step forward & reset
      await tester.tap(find.byKey(const ValueKey('algo-next-btn')));
      await tester.pumpAndSettle();
      expect(find.textContaining('步骤 1 /'), findsOneWidget);

      // Switch to Binary Search and BFS Grid
      await tester.tap(find.byKey(const ValueKey('algo-kind-binarySearch')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('algo-kind-bfsGrid')));
      await tester.pumpAndSettle();
      expect(reports, isNotEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('EduPhysicsCircuitLabWidget switches Inclined Plane & RC Circuit and updates live', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final reports = <String>[];
      await tester.pumpWidget(
        _wrapLab(
          EduPhysicsCircuitLabWidget(
            spec: EduPhysicsCircuitLabSpec(),
            onInteractionReport: reports.add,
          ),
          width: 420,
        ),
      );
      await tester.pumpAndSettle();

      // Switch to RC Circuit mode and cycle topologies
      await tester.tap(find.byKey(const ValueKey('phys-mode-dcRcCircuit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('phys-topo-rcCharging')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('phys-topo-series')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('phys-topo-parallel')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('phys-topo-rcCharging')));
      await tester.pumpAndSettle();

      // Scrub time slider (scrolled into view cleanly)
      final tSlider = find.byKey(const ValueKey('phys-t-slider'));
      expect(tSlider, findsOneWidget);
      await tester.ensureVisible(tSlider);
      await tester.pumpAndSettle();
      await tester.drag(tSlider, const Offset(60, 0));
      await tester.pumpAndSettle();
      expect(reports.any((r) => r.contains('RC 电路')), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('RC slider, curve cursor, readout and reports agree at 10 s and after changing R', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final reports = <String>[];
      await tester.pumpWidget(
        _wrapLab(
          EduPhysicsCircuitLabWidget(
            spec: EduPhysicsCircuitLabSpec.tryParse({'type': 'rc_circuit', 'r1': 1000, 'c': 2000, 't': 0})!,
            onInteractionReport: reports.add,
          ),
          width: 420,
        ),
      );
      final slider = find.byKey(const ValueKey('phys-t-slider'));
      final curve = find.byKey(const ValueKey('phys-rc-curve'));
      await tester.drag(slider, const Offset(500, 0));
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(slider).max, 10000);
      expect(tester.widget<Slider>(slider).value, 10000);
      expect(find.text('V_C(t) 11.92 V (99.3%)'), findsOneWidget);
      expect(reports.single, contains('t=10000ms（τ=2000ms），V_C=11.92V'));

      final paint = find.descendant(of: curve, matching: find.byType(CustomPaint));
      final canvas = TestRecordingCanvas();
      final size = tester.getSize(paint);
      tester.widget<CustomPaint>(paint).painter!.paint(canvas, size);
      final cursor = canvas.invocations.map((e) => e.invocation).singleWhere(
        (i) => i.memberName == #drawCircle && i.positionalArguments[1] == 5.0,
      );
      expect((cursor.positionalArguments.first as Offset).dx, closeTo(size.width - 16, 1e-6));

      final bounds = tester.getRect(curve);
      await tester.tapAt(bounds.center + const Offset(10, 0));
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(slider).value, closeTo(5000, 1e-6));
      expect(reports.last, contains('t=5000ms（τ=2000ms），V_C=11.01V'));
      await tester.tapAt(tester.getRect(paint).centerRight - const Offset(16, 0));
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(slider).value, 10000);
      await tester.drag(curve, const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(reports.last, contains('t=0ms'));
      await tester.drag(curve, const Offset(500, 0));
      await tester.pumpAndSettle();
      expect(reports.last, contains('t=10000ms'));
      await tester.drag(find.byKey(const ValueKey('phys-r1-slider')), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(slider).max, 100);
      expect(tester.widget<Slider>(slider).value, 100);
      expect(find.text('V_C(t) 11.92 V (99.3%)'), findsOneWidget);
    });

    testWidgets('EduChemistryLabWidget scrubs titration curve and shifts Le Chatelier equilibrium', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final reports = <String>[];
      await tester.pumpWidget(
        _wrapLab(
          EduChemistryLabWidget(
            spec: EduChemistryLabSpec(),
            onInteractionReport: reports.add,
          ),
          width: 390,
        ),
      );
      await tester.pumpAndSettle();

      // Live indicator pills present
      expect(find.byKey(const ValueKey('chem-indicator-phen')), findsOneWidget);
      expect(find.byKey(const ValueKey('chem-indicator-methyl')), findsOneWidget);

      // Drag titration canvas cursor to post-equivalence region
      final canvas = find.byKey(const ValueKey('chem-titration-canvas'));
      await tester.drag(canvas, const Offset(120, 0));
      await tester.pumpAndSettle();

      // Toggle strong acid
      await tester.tap(find.byKey(const ValueKey('chem-acid-strong')));
      await tester.pumpAndSettle();

      // Switch to Le Chatelier Equilibrium mode
      await tester.tap(find.byKey(const ValueKey('chem-mode-equilibrium')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chem-eq-shift-banner')), findsOneWidget);
      expect(find.text('平衡判据：动态平衡 ⇌'), findsOneWidget);

      // Drag temperature slider up (exothermic -> reverse shift)
      final tempSlider = find.byKey(const ValueKey('chem-temp-slider'));
      await tester.ensureVisible(tempSlider);
      await tester.pumpAndSettle();
      await tester.drag(tempSlider, const Offset(90, 0));
      await tester.pumpAndSettle();
      expect(find.text('平衡判据：← 逆向移动'), findsOneWidget);

      // Switch to endothermic preset
      await tester.tap(find.byKey(const ValueKey('chem-rxn-endo')));
      await tester.pumpAndSettle();
      expect(reports, isNotEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('geometry grid paint work scales with pixels even at extreme world coordinates', (tester) async {
      Future<int> countLines(EduGeometryLabSpec spec) async {
        await tester.pumpWidget(_wrapLab(EduGeometryLabWidget(spec: spec)));
        final paint = find.descendant(of: find.byKey(const ValueKey('geo-canvas')), matching: find.byType(CustomPaint));
        final canvas = TestRecordingCanvas();
        final size = tester.getSize(paint);
        tester.widget<CustomPaint>(paint).painter!.paint(canvas, size);
        final lines = canvas.invocations.map((e) => e.invocation).where((i) => i.memberName == #drawLine);
        for (final line in lines) {
          expect(line.positionalArguments.whereType<Offset>().every((p) => p.isFinite), isTrue);
        }
        expect(tester.takeException(), isNull);
        return lines.length;
      }

      expect(await countLines(const EduGeometryLabSpec()), greaterThanOrEqualTo(24));
      for (final (min, max) in [(0.0, 1000.0), (0.0, 1e8), (0.0, double.maxFinite), (1e20, 1e20 + 16384)]) {
        final spec = EduGeometryLabSpec.tryParse({'type': 'geometry', 'xMin': min, 'xMax': max})!;
        expect(await countLines(spec), inInclusiveRange(1, 40));
        expect(await countLines(spec.copyWith(yMin: min, yMax: max)), inInclusiveRange(1, 40));
      }
      final overflow = EduGeometryLabSpec.tryParse({
        'type': 'geometry',
        'xMin': -double.maxFinite,
        'xMax': double.maxFinite,
        'yMin': double.maxFinite,
      })!;
      expect(overflow.xMax - overflow.xMin, 12);
      expect(overflow.yMax - overflow.yMin, 10);
      expect(await countLines(const EduGeometryLabSpec(xMax: double.infinity)), 0);
      expect(
        await countLines(const EduGeometryLabSpec(c: EduGeoPoint(0, 1e8), showAltitudes: true)),
        lessThan(850),
      );
    });

    testWidgets('EduGeometryLabWidget drags vertex, toggles Euler/circumcircle/altitudes, keeps 180 deg', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final reports = <String>[];
      await tester.pumpWidget(
        _wrapLab(
          EduGeometryLabWidget(
            spec: const EduGeometryLabSpec(),
            onInteractionReport: reports.add,
          ),
          width: 400,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('180°'), findsOneWidget);

      // Toggle overlays and presets
      await tester.tap(find.byKey(const ValueKey('geo-toggle-altitudes')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('geo-preset-right')));
      await tester.pumpAndSettle();
      expect(find.textContaining('直角三角形'), findsOneWidget);
      expect(find.textContaining('180°'), findsOneWidget);

      // Compute exact screen coordinate of vertex C = (-3, 2.5) inside isotropic [-6..6] x [-5..5] viewport
      final canvasRect = tester.getRect(find.byKey(const ValueKey('geo-canvas')));
      final scale = math.min((canvasRect.width - 32.0) / 12.0, (canvasRect.height - 32.0) / 10.0);
      final origin = Offset(canvasRect.left + canvasRect.width * 0.5, canvasRect.top + canvasRect.height * 0.5);
      final vertexC = Offset(origin.dx + (-3.0) * scale, origin.dy - 2.5 * scale);
      await tester.dragFrom(vertexC, const Offset(55, 18));
      await tester.pumpAndSettle();
      expect(reports.any((r) => r.contains('动态几何拖动')), isTrue);
      expect(find.textContaining('180°'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('EduStemV3LabView renders all 4 labs cleanly across light/dark and 360px/1280px with gesture lock', (
      tester,
    ) async {
      final specs = <EduStemV3LabSpec>[
        EduAlgorithmLabSpec(),
        EduPhysicsCircuitLabSpec(mode: EduPhysicsCircuitMode.dcRcCircuit),
        EduChemistryLabSpec(),
        const EduGeometryLabSpec(),
      ];

      for (final width in const [360.0, 1280.0]) {
        for (final dark in const [false, true]) {
          for (final spec in specs) {
            final lockEvents = <bool>[];
            tester.view.physicalSize = Size(math.max(width + 40, 800), 1200);
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);

            await tester.pumpWidget(
              _wrapLab(
                EduStemV3LabView(spec: spec),
                dark: dark,
                width: width,
                onLockChanged: lockEvents.add,
              ),
            );
            await tester.pumpAndSettle();
            expect(
              tester.takeException(),
              isNull,
              reason: 'Overflow or render exception on ${spec.labType} width=$width dark=$dark',
            );

            // Verify EduBoardInteractiveZone engages and releases canvas pan lock on pointer touch
            final center = tester.getCenter(find.byType(EduStemV3LabView));
            final gesture = await tester.startGesture(center);
            await tester.pump();
            expect(lockEvents, contains(true));
            await gesture.up();
            await tester.pump();
            expect(lockEvents.last, isFalse);
          }
        }
      }
    });
  });
}
