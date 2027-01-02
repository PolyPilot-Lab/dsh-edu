import 'package:dsh_app/edu/edu_finals_time_allocator.dart';
import 'package:dsh_app/ui/edu/edu_finals_allocator_card.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';

void _setViewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding.zero;
  tester.view.viewPadding = FakeViewPadding.zero;
  addTearDown(tester.view.reset);
}

List<EduAllocatorSubject> _sampleSubjects(DateTime start) => [
  // Already retained Day-1 exam -> 0m wasted!
  EduAllocatorSubject(
    id: 'calc',
    name: '高等数学',
    examDate: start.add(const Duration(days: 1)),
    topics: [
      EduAllocatorTopic(
        id: 'c1',
        title: '极限与连续',
        points: 25,
        stabilityDays: 28.0,
        lastReviewedAt: start,
        costMinutes: 45,
        verifiedClosedBook: true,
      ),
    ],
  ),
  // Collapsed Day-2 exam with repeat slip & heavy demand (triggers overload at 2h, clears at 8h!).
  EduAllocatorSubject(
    id: 'la',
    name: '线性代数',
    examDate: start.add(const Duration(days: 2)),
    topics: [
      EduAllocatorTopic(
        id: 'l1',
        title: '正交对角化',
        points: 30,
        stabilityDays: 0.4,
        lastReviewedAt: start.subtract(const Duration(days: 3)),
        costMinutes: 60,
        repeatSlipEscalated: true,
      ),
      EduAllocatorTopic(
        id: 'l2',
        title: '二次型惯性指数',
        points: 25,
        stabilityDays: 0.0,
        costMinutes: 60,
      ),
      EduAllocatorTopic(
        id: 'l3',
        title: '矩阵秩不等式',
        points: 20,
        stabilityDays: 0.0,
        costMinutes: 60,
      ),
    ],
  ),
  // Collapsed Day-4 exam.
  EduAllocatorSubject(
    id: 'prob',
    name: '概率统计',
    examDate: start.add(const Duration(days: 4)),
    topics: [
      EduAllocatorTopic(
        id: 'p1',
        title: '贝叶斯与全概率',
        points: 25,
        stabilityDays: 0.0,
        costMinutes: 50,
      ),
      EduAllocatorTopic(
        id: 'p2',
        title: '极大似然估计',
        points: 30,
        stabilityDays: 0.0,
        costMinutes: 50,
      ),
    ],
  ),
];

Widget _wrapCard(
  Widget card, {
  Brightness brightness = Brightness.light,
  bool usePlainTheme = false,
  double textScale = 1.0,
}) {
  final body = Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
      child: SingleChildScrollView(padding: const EdgeInsets.all(12), child: card),
    ),
  );
  if (usePlainTheme) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(brightness: brightness, useMaterial3: true),
      home: Scaffold(body: body),
    );
  }
  return testApp(
    Theme(
      data: applyEduStudioTheme(testTheme(brightness)),
      child: Scaffold(body: body),
    ),
    brightness: brightness,
  );
}

void main() {
  final start = DateTime.utc(2027, 1, 10, 9, 0);

  group('EduFinalsAllocatorCard widget & interactive controls', () {
    testWidgets(
      'switches daily budget presets (2h/4h/6h/8h), toggles overload banner, expands days, and invokes block tap',
      (tester) async {
        _setViewport(tester, const Size(412, 900));
        final subjects = _sampleSubjects(start);
        int? changedBudget;
        EduAllocatedBlock? tappedBlock;

        await tester.pumpWidget(
          _wrapCard(
            EduFinalsAllocatorCard(
              subjects: subjects,
              startDate: start,
              initialDailyMinutes: 120, // 2h -> 96m study/day -> overloaded for 180m Day-2 linear algebra!
              onDailyMinutesChanged: (m) => changedBudget = m,
              onSelectBlock: (b) => tappedBlock = b,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // At 2h/day: overload banner visible, already-retained 高等数学 gets 0m!
        expect(find.byKey(EduFinalsAllocatorCard.overloadBannerKey), findsOneWidget);
        expect(find.text('已稳固 · 0m'), findsOneWidget);
        expect(find.textContaining('20%'), findsWidgets);

        // Switch to 6h/day -> overload clears completely!
        await tester.tap(find.byKey(EduFinalsAllocatorCard.budgetPresetKey(360)));
        await tester.pumpAndSettle();
        expect(changedBudget, 360);
        expect(find.byKey(EduFinalsAllocatorCard.overloadBannerKey), findsNothing);

        // Tap a scheduled block inside an expanded day invokes onSelectBlock.
        final blockFinder = find.byKey(EduFinalsAllocatorCard.blockRowKey('la', 'l1'));
        if (blockFinder.evaluate().isEmpty) {
          // Day 1 header (index 1) holds Linear Algebra before Day-2 exam.
          final day1Header = find.byKey(EduFinalsAllocatorCard.dayHeaderKey(1));
          await tester.ensureVisible(day1Header);
          await tester.tap(day1Header);
          await tester.pumpAndSettle();
        }
        await tester.ensureVisible(blockFinder);
        await tester.tap(blockFinder);
        await tester.pumpAndSettle();
        expect(tappedBlock?.topicId, 'l1');
        expect(tappedBlock?.repeatSlipEscalated, isTrue);

        // Collapse Day 1 hides its block rows.
        final day1Header = find.byKey(EduFinalsAllocatorCard.dayHeaderKey(1));
        await tester.ensureVisible(day1Header);
        await tester.tap(day1Header);
        await tester.pumpAndSettle();
        expect(find.byKey(EduFinalsAllocatorCard.blockRowKey('la', 'l1')), findsNothing);
      },
    );

    testWidgets('renders cleanly across 320px/360px/768px/1280px in light, dark, plain ThemeData, and 1.3x textScale', (
      tester,
    ) async {
      final subjects = _sampleSubjects(start);

      for (final config in [
        (const Size(320, 640), Brightness.light, false, 1.3),
        (const Size(360, 640), Brightness.dark, false, 1.15),
        (const Size(768, 1024), Brightness.light, true, 1.0),
        (const Size(1280, 800), Brightness.dark, false, 1.0),
      ]) {
        _setViewport(tester, config.$1);
        await tester.pumpWidget(
          _wrapCard(
            EduFinalsAllocatorCard(
              subjects: subjects,
              startDate: start,
              initialDailyMinutes: 120,
              onSelectBlock: (_) {},
            ),
            brightness: config.$2,
            usePlainTheme: config.$3,
            textScale: config.$4,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(EduFinalsAllocatorCard.cardKey), findsOneWidget);
      }
    });

    testWidgets('renders calm empty state when no subjects exist', (tester) async {
      _setViewport(tester, const Size(360, 640));
      await tester.pumpWidget(
        _wrapCard(
          EduFinalsAllocatorCard(subjects: const [], startDate: start),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(EduFinalsAllocatorCard.emptyStateKey), findsOneWidget);
    });
  });
}
