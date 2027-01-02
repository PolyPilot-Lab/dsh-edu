import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/feel/feel.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_labs.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child, {Brightness brightness = Brightness.light}) => MaterialApp(
  theme: brightness == Brightness.dark ? buildDarkTheme() : buildLightTheme(),
  home: Scaffold(
    body: Center(
      child: SizedBox(width: 460, child: SingleChildScrollView(child: child)),
    ),
  ),
);

void main() {
  group('Lab tactile snap helpers', () {
    test('snapLabAxisValue snaps magnetically within radius of integers and quantizes smoothly elsewhere', () {
      expect(snapLabAxisValue(0.95, min: -3, max: 3, magneticSnap: true), 1.0);
      expect(snapLabAxisValue(1.06, min: -3, max: 3, magneticSnap: true), 1.0);
      expect(snapLabAxisValue(-0.05, min: -3, max: 3, magneticSnap: true), 0.0);
      // Outside the ±0.08 magnetic zone it falls back cleanly to 0.1 steps.
      expect(snapLabAxisValue(1.16, min: -3, max: 3, magneticSnap: true), closeTo(1.2, 1e-6));
      // Without magneticSnap, 0.94 stays 0.9 (does not jump across slider steps).
      expect(snapLabAxisValue(0.94, min: -3, max: 3, magneticSnap: false), closeTo(0.9, 1e-6));
      // Clamps cleanly and avoids -0.0.
      expect(snapLabAxisValue(9.0, min: -3, max: 3, magneticSnap: true), 3.0);
      expect(snapLabAxisValue(-0.01, min: -3, max: 3, magneticSnap: true).isNegative, isFalse);
    });

    test('milestone predicates detect integers, lattice points, and transform snap targets', () {
      expect(isLabIntegerMilestone(2.0), isTrue);
      expect(isLabIntegerMilestone(-1.00001), isTrue);
      expect(isLabIntegerMilestone(1.5), isFalse);
      expect(isLabVectorLatticeMilestone(2.0, -1.0), isTrue);
      expect(isLabVectorLatticeMilestone(2.0, 1.5), isFalse);
      expect(snapLabTransformMilestone(0.49), 0.5);
      expect(snapLabTransformMilestone(0.98), 1.0);
      expect(snapLabTransformMilestone(0.02), 0.0);
      expect(snapLabTransformMilestone(0.32), closeTo(0.32, 1e-6));
      // Crossing detection catches both exact landings and fast single-frame sweeps.
      expect(crossedLabIntegerMilestone(1.0, 1.1), isNull);
      expect(crossedLabIntegerMilestone(1.0, 0.9), isNull);
      expect(crossedLabIntegerMilestone(1.9, 2.0), 2);
      expect(crossedLabIntegerMilestone(1.8, 2.2), 2);
      expect(crossedLabIntegerMilestone(2.1, 1.9), 2);
      expect(crossedLabIntegerMilestone(-0.1, 0.1), 0);
      expect(crossedIntegralPartitionMilestone(6, 9), isTrue);
      expect(crossedIntegralPartitionMilestone(5, 7), isFalse);
    });
  });

  group('Lab tactile interaction & quiet active-drag readout highlight', () {
    setUp(() => Feel.debugReset());

    testWidgets('TangentLab highlights readout only during active drag and fires haptic detent on integer crossing', (
      tester,
    ) async {
      final haptics = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          haptics.add(call);
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

      await tester.pumpWidget(_wrap(const TangentLabWidget(spec: EduLabTangent(coefficient: 1, power: 2, at: 1.0))));
      await tester.pumpAndSettle();

      // At rest, readout chips use neutral transparent borders (zero idle highlight).
      AnimatedContainer firstChip() => tester
          .widgetList<AnimatedContainer>(
            find.descendant(of: find.byKey(const ValueKey('lab-tangent-readout')), matching: find.byType(AnimatedContainer)),
          )
          .first;
      expect(((firstChip().decoration as BoxDecoration).border as Border).top.color, Colors.transparent);

      // Drag the slider from x=1.0 toward x=2.0 -> active highlight appears while dragging,
      // haptic detent fires on integer milestone, and highlight returns to calm rest on release.
      final slider = find.byType(Slider);
      final sliderRect = tester.getRect(slider);
      final start = Offset(sliderRect.left + sliderRect.width * 0.70, sliderRect.center.dy);
      final gesture = await tester.startGesture(start);
      await tester.pump();
      await gesture.moveBy(const Offset(95, 0));
      await tester.pump(const Duration(milliseconds: 160));

      expect(((firstChip().decoration as BoxDecoration).border as Border).top.color.a, greaterThan(0.0));

      await gesture.up();
      await tester.pumpAndSettle();

      // Crossing integer milestone x=2.0 must emit at least one crisp haptic detent.
      expect(haptics, isNotEmpty);
      expect(((firstChip().decoration as BoxDecoration).border as Border).top.color, Colors.transparent);
      expect(tester.takeException(), isNull);
    });

    testWidgets('IntegralLab highlights live estimate and error chips while dragging slider (static exact chip stays calm)', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          const IntegralLabWidget(
            spec: EduLabIntegral(coefficient: 3, power: 2, lower: 0, upper: 2, initialDivisions: 6),
          ),
          brightness: Brightness.dark,
        ),
      );
      await tester.pumpAndSettle();

      List<AnimatedContainer> chips() => tester
          .widgetList<AnimatedContainer>(
            find.descendant(
              of: find.byKey(const ValueKey('lab-integral-readout')),
              matching: find.byType(AnimatedContainer),
            ),
          )
          .toList();

      expect(chips().length, 3);
      for (final c in chips()) {
        expect(((c.decoration as BoxDecoration).border as Border).top.color, Colors.transparent);
      }

      final slider = find.byType(Slider);
      final gesture = await tester.startGesture(tester.getCenter(slider));
      await tester.pump();
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump(const Duration(milliseconds: 160));

      final during = chips();
      // Index 0 (estimate) & 2 (error) highlight quietly; index 1 (static exact integral) stays neutral.
      expect(((during[0].decoration as BoxDecoration).border as Border).top.color.a, greaterThan(0.0));
      expect(((during[1].decoration as BoxDecoration).border as Border).top.color, Colors.transparent);
      expect(((during[2].decoration as BoxDecoration).border as Border).top.color.a, greaterThan(0.0));

      await gesture.up();
      await tester.pumpAndSettle();

      for (final c in chips()) {
        expect(((c.decoration as BoxDecoration).border as Border).top.color, Colors.transparent);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('a same-ID vector edit replaces stale coefficients but a stream reparse keeps the learner edit', (
      tester,
    ) async {
      Future<void> replace(int? coefficient) async {
        final doc = parseEduBoardMap({
          'id': 'b',
          'steps': [
            {
              'id': 's',
              'body': '观察向量',
              'lab': {
                'type': 'vector_plane',
                'vectors': [
                  {'name': 'v', 'x': 1, 'y': 1},
                ],
                if (coefficient != null)
                  'combo': [
                    {'of': 'v', 'by': coefficient},
                  ],
              },
            },
          ],
        })!;
        await tester.pumpWidget(
          _wrap(
            EduBoardCard(
              boardId: doc.id,
              step: doc.steps.single,
              active: true,
              readingPhase: ReadAloudPhase.idle,
              onSelect: () {},
              onReadStep: () {},
            ),
          ),
        );
        expect(tester.takeException(), isNull);
      }

      final slider = find.byType(Slider);
      await replace(null);
      expect(slider, findsNothing);
      await replace(2);
      expect(tester.widget<Slider>(slider).value, 2);
      await tester.tap(slider);
      await tester.pump();
      expect(tester.widget<Slider>(slider).value, 0);
      await replace(2);
      expect(tester.widget<Slider>(slider).value, 0);
      await replace(-1);
      expect(tester.widget<Slider>(slider).value, -1);
      await replace(null);
      expect(slider, findsNothing);
    });

    testWidgets('VectorPlaneLab highlights combo readout while dragging coefficient slider and returns cleanly to rest', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          const VectorPlaneLabWidget(
            spec: EduLabVectorPlane(
              vectors: [EduPlaneVector(name: 'u', x: 2, y: 1), EduPlaneVector(name: 'v', x: 0, y: 2)],
              combo: [EduVectorComboTerm(of: 'u', by: 1), EduVectorComboTerm(of: 'v', by: 1)],
              matrix: [1.5, 0.5, 0, 1.2],
              showUnitSquare: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      List<AnimatedContainer> chips() => tester
          .widgetList<AnimatedContainer>(
            find.descendant(
              of: find.byKey(const ValueKey('lab-vector-readout')),
              matching: find.byType(AnimatedContainer),
            ),
          )
          .toList();

      // Chips: [0]=u, [1]=v, [2]=w (combo), [3]=|det|
      expect(chips().length, 4);

      // Drag the matrix transform slider (first Slider): u, v, |det| highlight; w stays calm.
      final matrixSlider = find.byType(Slider).first;
      final gesture = await tester.startGesture(tester.getCenter(matrixSlider));
      await tester.pump();
      await gesture.moveBy(const Offset(-40, 0));
      await tester.pump(const Duration(milliseconds: 160));

      final during = chips();
      expect(((during[0].decoration as BoxDecoration).border as Border).top.color.a, greaterThan(0.0));
      expect(((during[1].decoration as BoxDecoration).border as Border).top.color.a, greaterThan(0.0));
      expect(((during[2].decoration as BoxDecoration).border as Border).top.color, Colors.transparent);
      expect(((during[3].decoration as BoxDecoration).border as Border).top.color.a, greaterThan(0.0));

      await gesture.up();
      await tester.pumpAndSettle();

      for (final c in chips()) {
        expect(((c.decoration as BoxDecoration).border as Border).top.color, Colors.transparent);
      }
      expect(tester.takeException(), isNull);
    });
  });
}
