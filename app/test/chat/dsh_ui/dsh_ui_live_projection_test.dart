import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_live.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_live_projection.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_plot.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

DshUiView _parse(Map<String, Object?> json) {
  final parsed = parseDshUiUncached(jsonEncode(json));
  expect(parsed, isA<DshUiParsed>(), reason: '$parsed');
  return (parsed as DshUiParsed).view;
}

Widget _wrap(Widget child) => MaterialApp(
  theme: buildLightTheme(),
  home: Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: SizedBox(width: 400, child: child),
    ),
  ),
);

Map<String, Object?> _slopeCardJson({int initialK = 2, int initialB = 1}) => {
  'v': 2,
  'type': 'stack',
  'title': '一次函数演示',
  'data': {'k': initialK, 'b': initialB},
  'calc': {'yAtTwo': 'k * 2 + b'},
  'children': [
    {
      'type': 'metric',
      'label': 'f(2)',
      'value': {'=': 'yAtTwo', 'digits': 1},
    },
    {'type': 'slider', 'label': '斜率 k', 'bind': 'k', 'min': 0, 'max': 10, 'step': 1},
    {'type': 'stepper', 'label': '截距 b', 'bind': 'b', 'min': -5, 'max': 5, 'step': 1},
    {
      'type': 'plot',
      'x': [0, 4],
      'fn': 'k * x + b',
    },
  ],
};

void main() {
  setUp(resetDshUiLiveMemory);
  tearDown(resetDshUiLiveMemory);

  test('stepper projection clamps its anchor and rejects out-of-range or overflowing steps', () {
    final view = _parse({
      'v': 2,
      'type': 'stack',
      'children': [
        {'type': 'stepper', 'label': 'huge', 'bind': 'a', 'value': 1e308, 'min': 0, 'max': 10, 'step': 1e-9},
        {'type': 'stepper', 'label': 'wide', 'bind': 'b'},
      ],
    });
    final inputs = [
      ...view.nodes.whereType<DshUiInput>(),
      // The JSON parser caps bounds. Exercise the resolver's finite-quotient
      // guard directly with a wider programmatic input.
      const DshUiInput(
        path: 'view.children[2]',
        kind: 'stepper',
        label: 'tiny',
        bind: 'data.c',
        value: 0,
        max: 1e308,
        step: 1e-9,
      ),
    ];
    final projection = resolveDshUiLiveProjection(
      declaredInputs: inputs,
      lectureValues: const {'a': 5, 'b': 1000000001, 'c': 1e307},
      learnerOwnedBindings: const {},
    );
    expect(projection.values, {'data.a': 5.0});
  });

  for (final kind in ['form', 'timer']) {
    testWidgets('lecture does not change a dependent $kind', (tester) async {
      final view = _parse({
        'v': 2,
        'type': 'stack',
        'data': {'k': 2, 'days': 2},
        'children': [
          {'type': 'slider', 'label': 'k', 'bind': 'k', 'min': 1, 'max': 10, 'step': 1},
          if (kind == 'form')
            {
              'type': 'form',
              'submitLabel': '提交',
              'children': [
                {
                  'type': 'stepper',
                  'label': '天数',
                  'bind': 'days',
                  'min': 1,
                  'max': {'=': 'k'},
                },
              ],
            }
          else
            {
              'type': 'timer',
              'seconds': {'=': 'k'},
            },
        ],
      });
      late DshUiView shown;
      await tester.pumpWidget(
        _wrap(
          DshUiLiveHost(
            view: view,
            lectureValues: const {'k': 8},
            builder: (context, current) {
              shown = current;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      if (kind == 'form') {
        final days = shown.nodes.whereType<DshUiInput>().singleWhere((input) => input.inForm);
        expect(days.max, 2);
        expect(days.validate(3), isNotNull);
      } else {
        expect(shown.nodes.whereType<DshUiTimer>().single.seconds, 2);
      }
    });
  }

  testWidgets('a held slider ignores the first arriving projection until release', (tester) async {
    final view = _parse(_slopeCardJson(initialK: 5));
    Widget frame(Map<String, Object?> values) => _wrap(DshUiCard(view: view, lectureValues: values));
    final slider = find.byType(Slider);
    await tester.pumpWidget(frame(const {'b': 2}));
    final gesture = await tester.startGesture(tester.getCenter(slider));
    await tester.pumpWidget(frame(const {'k': 9}));
    expect(tester.widget<Slider>(slider).value, 5);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(slider).value, 9);
  });

  testWidgets('a rejected sibling frame preserves the safe value under the finger', (tester) async {
    final view = _parse({
      'v': 2,
      'type': 'stack',
      'data': {'k': 2, 'b': 60},
      'children': [
        {'type': 'slider', 'label': 'k', 'bind': 'k', 'min': 0, 'max': 10, 'step': 1},
        {'type': 'stepper', 'label': 'b', 'bind': 'b', 'min': 1, 'max': 120},
        {'type': 'timer', 'seconds': {'=': 'b'}},
      ],
    });
    Widget frame(Map<String, Object?> values) => _wrap(DshUiCard(view: view, lectureValues: values));
    final slider = find.byType(Slider);
    await tester.pumpWidget(frame(const {'k': 5}));
    final gesture = await tester.startGesture(tester.getCenter(slider));
    // The incoming k is unchanged. Releasing must still re-evaluate the
    // rejected frame without its frozen fallback.
    await tester.pumpWidget(frame(const {'k': 5, 'b': 120}));
    expect(tester.widget<Slider>(slider).value, 5);
    await gesture.up();
    await tester.pump();
    expect(tester.widget<Slider>(slider).value, 2);
    await tester.pumpWidget(frame(const {'k': 9}));
    expect(tester.widget<Slider>(slider).value, 9);
  });

  testWidgets('touching the same fractional tick does not create a draft', (tester) async {
    final view = _parse({'v': 2, 'type': 'slider', 'label': 'k', 'bind': 'k', 'min': 0.1, 'max': 1.1, 'step': 0.1});
    Widget frame(double k) => _wrap(DshUiCard(view: view, lectureValues: {'k': k}));
    final slider = find.byType(Slider);
    await tester.pumpWidget(frame(0.3));
    final control = tester.widget<Slider>(slider);
    control.onChangeStart!(control.value);
    control.onChanged!(0.1 + 0.2);
    control.onChangeEnd!(control.value);
    await tester.pumpWidget(frame(0.8));
    expect(tester.widget<Slider>(slider).value, closeTo(0.8, 1e-9));
  });

  testWidgets('switching a live card memory key drops the previous learner draft', (tester) async {
    final view = _parse(_slopeCardJson());
    Widget card(String key) => _wrap(DshUiCard(view: view, memoryKey: key, lectureValues: const {'k': 6}));
    final slider = find.byType(Slider);
    await tester.pumpWidget(card('a'));
    tester.widget<Slider>(slider).onChanged!(4);
    await tester.pump();
    expect(tester.widget<Slider>(slider).value, 4);
    await tester.pumpWidget(card('b'));
    expect(tester.widget<Slider>(slider).value, 6);
    await tester.pumpWidget(card('a'));
    expect(tester.widget<Slider>(slider).value, 4);
  });

  testWidgets('a late form reply cannot lock another live card', (tester) async {
    final view = _parse({
      'v': 2,
      'type': 'form',
      'submitLabel': '确认天数',
      'children': [
        {'type': 'stepper', 'label': '天数', 'bind': 'days', 'value': 2, 'min': 1, 'max': 10},
      ],
    });
    final reply = Completer<bool>();
    final sent = <String>[];
    Widget card(String key) => _wrap(
      DshUiScope(
        sessionId: 'session',
        messageId: key,
        state: DshUiState.live,
        onReply: (text) {
          sent.add(key);
          return reply.future;
        },
        child: DshUiCard(view: view, memoryKey: key),
      ),
    );
    await tester.pumpWidget(card('a'));
    await tester.tap(find.text('确认天数'));
    await tester.pump();
    expect(sent, ['a']);
    await tester.pumpWidget(card('b'));
    reply.complete(true);
    await tester.pumpAndSettle();
    expect(find.text('确认天数'), findsOneWidget);
    await tester.tap(find.text('确认天数'));
    await tester.pumpAndSettle();
    expect(sent, ['a', 'b']);
  });

  group('resolveDshUiLiveProjection validation & quantization', () {
    test('accepts bare and canonical keys for scalar slider/stepper and rejects invalid/unsupported inputs', () {
      final view = _parse({
        'v': 2,
        'type': 'stack',
        'data': {
          'k': 2,
          'n': 3,
          'ro': 4,
          'flag': false,
          'seg': 'a',
          'rng': [1, 5],
        },
        'children': [
          {'type': 'slider', 'label': 'k', 'bind': 'k', 'min': 0, 'max': 10, 'step': 0.5},
          {'type': 'stepper', 'label': 'n', 'bind': 'n', 'min': 0, 'max': 10, 'step': 1},
          {'type': 'slider', 'label': 'ro', 'bind': 'ro', 'min': 0, 'max': 10, 'readOnly': true},
          {'type': 'slider', 'label': 'rng', 'bind': 'rng', 'min': 0, 'max': 10, 'range': true},
          {'type': 'toggle', 'label': 'flag', 'bind': 'flag'},
          {
            'type': 'segmented',
            'label': 'seg',
            'bind': 'seg',
            'options': [
              {'label': 'A', 'value': 'a'},
              {'label': 'B', 'value': 'b'},
            ],
          },
          {
            'type': 'form',
            'submitLabel': '提交',
            'children': [
              {'type': 'stepper', 'label': '表单项', 'bind': 'formNum', 'value': 1, 'min': 0, 'max': 10, 'step': 1},
            ],
          },
        ],
      });

      final inputs = view.nodes.whereType<DshUiInput>().toList();

      final valid = resolveDshUiLiveProjection(
        declaredInputs: inputs,
        lectureValues: const {
          'k': 3.49, // quantizes to 3.5 on step 0.5
          'data.n': 6.0,
          'ro': 8.0, // rejected: readOnly
          'rng': 4.0, // rejected: range slider
          'flag': true, // rejected: toggle
          'seg': 'b', // rejected: segmented
          'formNum': 5.0, // rejected: inside form
          'unknown': 2.0, // rejected: undeclared binding
          '': 1.0, // rejected: empty key
        },
        learnerOwnedBindings: const {},
      );
      expect(valid.values, {'data.k': 3.5, 'data.n': 6.0});

      // Non-finite, non-numeric, and out-of-bounds values are rejected.
      final rejected = resolveDshUiLiveProjection(
        declaredInputs: inputs,
        lectureValues: const {
          'k': double.nan,
          'n': double.infinity,
        },
        learnerOwnedBindings: const {},
      );
      expect(rejected, DshUiLiveProjection.empty);

      final outOfBounds = resolveDshUiLiveProjection(
        declaredInputs: inputs,
        lectureValues: const {'k': 15.0, 'n': -1.0},
        learnerOwnedBindings: const {},
      );
      expect(outOfBounds, DshUiLiveProjection.empty);

      // Quantized values that map to the same grid point compare equal (deduplication).
      final a = resolveDshUiLiveProjection(
        declaredInputs: inputs,
        lectureValues: const {'k': 3.41},
        learnerOwnedBindings: const {},
      );
      final b = resolveDshUiLiveProjection(
        declaredInputs: inputs,
        lectureValues: const {'k': 3.59},
        learnerOwnedBindings: const {},
      );
      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('projectDshUiLiveData never mutates template data and enforces template -> overlay -> learner precedence', () {
      final template = <String, Object?>{'k': 2, 'b': 1};
      final view = _parse(_slopeCardJson());
      final projection = resolveDshUiLiveProjection(
        declaredInputs: view.nodes.whereType<DshUiInput>(),
        lectureValues: const {'k': 7, 'b': 4},
        learnerOwnedBindings: const {'data.b'},
      );
      expect(projection.values, {'data.k': 7.0});

      final projected = projectDshUiLiveData(
        templateData: template,
        projection: projection,
        learnerDrafts: const {'data.b': 3.0},
      );
      expect(projected, {'k': 7.0, 'b': 3.0});
      // Template map remained untouched.
      expect(template, {'k': 2, 'b': 1});
    });
  });

  group('DshUiCard / DshUiLiveHost lecture overlay', () {
    testWidgets('controlled overlay updates slider, bound plot, and calc metric together, then reverts cleanly', (
      tester,
    ) async {
      final view = _parse(_slopeCardJson(initialK: 2, initialB: 1));
      const key = 'mem:slope:1';

      await tester.pumpWidget(_wrap(DshUiCard(view: view, memoryKey: key)));
      await tester.pumpAndSettle();

      expect(find.text('5.0'), findsOneWidget); // 2 * 2 + 1 = 5.0
      final initialPlot = tester.widget<DshUiPlotView>(find.byType(DshUiPlotView)).node;
      expect(initialPlot.curves.single.ys.last, closeTo(9.0, 1e-6)); // 2 * 4 + 1 = 9

      // Apply lecture projection: k=5, b=2 => f(2)=12.0, f(4)=22.0.
      await tester.pumpWidget(
        _wrap(DshUiCard(view: view, memoryKey: key, lectureValues: const {'k': 5, 'b': 2})),
      );
      await tester.pumpAndSettle();

      expect(find.text('12.0'), findsOneWidget);
      expect(find.byKey(const ValueKey('slider-value:view.children[1]')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('slider-value:view.children[1]'))).data,
        '5',
      );
      final projectedPlot = tester.widget<DshUiPlotView>(find.byType(DshUiPlotView)).node;
      expect(projectedPlot.curves.single.ys.last, closeTo(22.0, 1e-6));

      // Removing the projection restores untouched template defaults.
      await tester.pumpWidget(_wrap(DshUiCard(view: view, memoryKey: key)));
      await tester.pumpAndSettle();
      expect(find.text('5.0'), findsOneWidget);
      final restoredPlot = tester.widget<DshUiPlotView>(find.byType(DshUiPlotView)).node;
      expect(restoredPlot.curves.single.ys.last, closeTo(9.0, 1e-6));
    });

    testWidgets('reopening memoryKey after 100 demonstration frames restores zero synthetic edits', (tester) async {
      final view = _parse(_slopeCardJson(initialK: 2, initialB: 1));
      const key = 'mem:slope:100frames';

      for (var i = 0; i < 100; i++) {
        final k = (i % 10) + 1;
        final b = (i % 5) - 2;
        await tester.pumpWidget(
          _wrap(DshUiCard(view: view, memoryKey: key, lectureValues: {'k': k, 'b': b})),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      // Unmount completely, then remount with the same memoryKey and no overlay.
      await tester.pumpWidget(_wrap(const SizedBox.shrink()));
      await tester.pumpAndSettle();

      await tester.pumpWidget(_wrap(DshUiCard(view: view, memoryKey: key)));
      await tester.pumpAndSettle();

      expect(find.text('5.0'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('slider-value:view.children[1]'))).data,
        '2',
      );
    });

    testWidgets('previously edited and restored learner bindings win over lecture frames while siblings still project', (
      tester,
    ) async {
      final view = _parse(_slopeCardJson(initialK: 2, initialB: 1));
      const key = 'mem:slope:learner-wins';

      await tester.pumpWidget(_wrap(DshUiCard(view: view, memoryKey: key)));
      await tester.pumpAndSettle();

      // Learner increments b from 1 -> 2 (real edit, stored in memoryKey).
      await tester.tap(find.byKey(const ValueKey('stepper-up:view.children[2]')));
      await tester.pumpAndSettle();
      expect(find.text('6.0'), findsOneWidget); // 2 * 2 + 2 = 6.0

      // Unmount and remount to verify memory restoration also beats lecture frames.
      await tester.pumpWidget(_wrap(const SizedBox.shrink()));
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        _wrap(DshUiCard(view: view, memoryKey: key, lectureValues: const {'k': 6, 'b': -4})),
      );
      await tester.pumpAndSettle();

      // k adopts overlay (6), while learner's restored b (2) wins over overlay (-4) => 6*2 + 2 = 14.0.
      expect(find.text('14.0'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('slider-value:view.children[1]'))).data,
        '6',
      );
    });

    testWidgets('tapping stepper during overlay transfers ownership from the displayed value without snapping back', (
      tester,
    ) async {
      final view = _parse(_slopeCardJson(initialK: 2, initialB: 1));
      const key = 'mem:slope:stepper-handoff';

      // Overlay puts b at 3 (template was 1).
      await tester.pumpWidget(
        _wrap(DshUiCard(view: view, memoryKey: key, lectureValues: const {'b': 3})),
      );
      await tester.pumpAndSettle();
      expect(find.text('7.0'), findsOneWidget); // 2 * 2 + 3 = 7.0

      // Learner taps stepper-up: increments from displayed 3 -> 4 (NOT 1 -> 2).
      await tester.tap(find.byKey(const ValueKey('stepper-up:view.children[2]')));
      await tester.pumpAndSettle();
      expect(find.text('8.0'), findsOneWidget); // 2 * 2 + 4 = 8.0

      // Subsequent lecture frames and overlay removal keep learner's 4.
      await tester.pumpWidget(
        _wrap(DshUiCard(view: view, memoryKey: key, lectureValues: const {'b': -2})),
      );
      await tester.pumpAndSettle();
      expect(find.text('8.0'), findsOneWidget);

      await tester.pumpWidget(_wrap(DshUiCard(view: view, memoryKey: key)));
      await tester.pumpAndSettle();
      expect(find.text('8.0'), findsOneWidget);
    });

    testWidgets('holding slider freezes displayed overlay value until drag transfers ownership cleanly', (
      tester,
    ) async {
      final view = _parse(_slopeCardJson(initialK: 2, initialB: 0));
      const key = 'mem:slope:slider-freeze';

      await tester.pumpWidget(
        _wrap(DshUiCard(view: view, memoryKey: key, lectureValues: const {'k': 5})),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('slider-value:view.children[1]'))).data,
        '5',
      );

      // Start holding the slider at its center (k=5 on [0, 10]).
      final slider = find.byType(Slider);
      final rect = tester.getRect(slider);
      final gesture = await tester.startGesture(rect.center);
      await tester.pump();

      // While finger is held, an incoming lecture frame tries to jump k -> 9.
      await tester.pumpWidget(
        _wrap(DshUiCard(view: view, memoryKey: key, lectureValues: const {'k': 9})),
      );
      await tester.pump();
      // Slider remains frozen at 5 while held instead of jumping to 9.
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('slider-value:view.children[1]'))).data,
        '5',
      );

      // Drag slightly right and release -> transfers real ownership to learner.
      await gesture.moveTo(Offset(rect.left + rect.width * 0.7, rect.center.dy));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      final ownedValue = tester.widget<Text>(find.byKey(const ValueKey('slider-value:view.children[1]'))).data;
      expect(ownedValue, isNot('5'));
      expect(ownedValue, isNot('9'));

      // Further lecture frames cannot overwrite learner's owned slider value.
      await tester.pumpWidget(
        _wrap(DshUiCard(view: view, memoryKey: key, lectureValues: const {'k': 1})),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('slider-value:view.children[1]'))).data,
        ownedValue,
      );
    });

    testWidgets('quantized duplicate lecture frames reuse cached DshUiView without reparsing', (tester) async {
      final view = _parse(_slopeCardJson(initialK: 2, initialB: 1));
      final renderedViews = <DshUiView>[];

      Widget hostWith(Map<String, Object?>? values) => _wrap(
        DshUiLiveHost(
          view: view,
          lectureValues: values,
          builder: (context, current) {
            renderedViews.add(current);
            return Text('${(current.nodes.whereType<DshUiInput>().first).value}');
          },
        ),
      );

      await tester.pumpWidget(hostWith(const {'k': 4.1}));
      await tester.pump();
      final first = renderedViews.last;

      // 4.2 still quantizes to 4.0 on step=1 slider -> identical cached DshUiView instance.
      await tester.pumpWidget(hostWith(const {'k': 4.2}));
      await tester.pump();
      expect(identical(renderedViews.last, first), isTrue);

      // 5.1 quantizes to 5.0 -> redraws a new DshUiView instance.
      await tester.pumpWidget(hostWith(const {'k': 5.1}));
      await tester.pump();
      expect(identical(renderedViews.last, first), isFalse);
    });

    testWidgets('forms, quiz state, and static cards are untouched by lecture overlay', (tester) async {
      final sent = <String>[];
      final formAndQuiz = _parse({
        'v': 2,
        'type': 'stack',
        'children': [
          {
            'type': 'form',
            'submitLabel': '发送',
            'children': [
              {'type': 'stepper', 'label': '天数', 'bind': 'days', 'value': 3, 'min': 1, 'max': 9, 'step': 1},
            ],
          },
          {
            'type': 'quiz',
            'question': '2+2=?',
            'options': ['3', '4'],
            'answer': 1,
          },
        ],
      });

      await tester.pumpWidget(
        _wrap(
          DshUiScope(
            sessionId: 's1',
            messageId: 'm1',
            state: DshUiState.live,
            onReply: (text) async {
              sent.add(text);
              return true;
            },
            child: DshUiCard(
              view: formAndQuiz,
              memoryKey: 'mem:form-quiz',
              lectureValues: const {'days': 8},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Form input rejected lecture overlay (still 3), no submit sent, quiz untouched.
      expect(find.text('3'), findsAtLeastNWidgets(1));
      expect(find.text('8'), findsNothing);
      expect(sent, isEmpty);
      final quizState = DshUiQuizState.maybeOf(tester.element(find.text('2+2=?')));
      expect(quizState!.picks, isEmpty);

      // Static card (view.live == null) safely ignores lectureValues.
      final staticView = _parse({'type': 'text', 'text': '静态说明'});
      await tester.pumpWidget(_wrap(DshUiCard(view: staticView, lectureValues: const {'k': 5})));
      await tester.pumpAndSettle();
      expect(find.text('静态说明'), findsOneWidget);
    });

    testWidgets('invalid or out-of-domain transient lecture frame preserves existing learner drafts', (tester) async {
      final view = _parse({
        'v': 2,
        'type': 'stack',
        'data': {'a': 2, 'shift': 0},
        'calc': {'doubled': 'a * 2'},
        'children': [
          {'type': 'metric', 'label': '2a', 'value': {'=': 'doubled', 'digits': 0}},
          {'type': 'stepper', 'label': 'a', 'bind': 'a', 'min': 0, 'max': 10, 'step': 1},
          {'type': 'slider', 'label': 'shift', 'bind': 'shift', 'min': 0, 'max': 20, 'step': 1},
          {'type': 'plot', 'x': [0, 10], 'fn': 'sqrt(x - shift)'},
        ],
      });
      const key = 'mem:transient-preserve';

      await tester.pumpWidget(_wrap(DshUiCard(view: view, memoryKey: key)));
      await tester.pumpAndSettle();
      expect(find.text('4'), findsAtLeastNWidgets(1));

      // Learner sets real draft a = 3 -> 2a = 6.
      await tester.tap(find.byKey(const ValueKey('stepper-up:view.children[1]')));
      await tester.pumpAndSettle();
      expect(find.text('6'), findsAtLeastNWidgets(1));

      // Push transient frame that pushes plot out of domain (shift = 20) + bogus NaN on a.
      await tester.pumpWidget(
        _wrap(DshUiCard(view: view, memoryKey: key, lectureValues: const {'a': double.nan, 'shift': 20})),
      );
      await tester.pumpAndSettle();
      // Learner's real draft a = 3 (2a = 6) survives completely intact.
      expect(find.text('6'), findsAtLeastNWidgets(1));

      // Recovering shift = 4 restores the plot while still keeping learner draft a = 3.
      await tester.pumpWidget(
        _wrap(DshUiCard(view: view, memoryKey: key, lectureValues: const {'shift': 4})),
      );
      await tester.pumpAndSettle();
      expect(find.text('6'), findsAtLeastNWidgets(1));
      expect(find.byType(DshUiPlotView), findsOneWidget);
    });
  });
}
