import 'dart:collection';

import 'package:dsh_app/edu/edu_finals_time_allocator.dart';
import 'package:dsh_app/ui/edu/edu_finals_allocator_card.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';

/// List wrapper that counts element accesses so widget tests can verify
/// allocation is cached in State and never re-executed on pure build() passes.
class _CountingSubjectList extends ListBase<EduAllocatorSubject> {
  _CountingSubjectList(this._inner);

  final List<EduAllocatorSubject> _inner;
  int accessCount = 0;

  @override
  int get length => _inner.length;

  @override
  set length(int newLength) => _inner.length = newLength;

  @override
  EduAllocatorSubject operator [](int index) {
    accessCount++;
    return _inner[index];
  }

  @override
  void operator []=(int index, EduAllocatorSubject value) {
    _inner[index] = value;
  }
}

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
      'caches plan outside build(), uses honest heuristic title, switches all presets (2h/4h/6h/8h), and invokes block tap',
      (tester) async {
        _setViewport(tester, const Size(412, 900));
        final subjects = _CountingSubjectList(_sampleSubjects(start));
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

        // Honest heuristic title (never over-claims score raising or global optimality).
        expect(find.text('多科考前时间分配 · 边际留存优先'), findsOneWidget);
        expect(find.textContaining('提分'), findsNothing);
        expect(find.textContaining('最优'), findsNothing);

        // At 2h/day: overload banner visible, exact 96m + 24m split, already-retained 高等数学 gets 0m.
        expect(find.byKey(EduFinalsAllocatorCard.overloadBannerKey), findsOneWidget);
        expect(find.text('核心 96m + 自测 24m (20%)'), findsOneWidget);
        expect(find.text('已稳固 · 0m'), findsOneWidget);

        // Expanding/collapsing day accordions MUST NOT recompute the allocation plan!
        final accessesAfterInitial = subjects.accessCount;
        expect(accessesAfterInitial, greaterThan(0));
        final day0Header = find.byKey(EduFinalsAllocatorCard.dayHeaderKey(0));
        await tester.ensureVisible(day0Header);
        await tester.tap(day0Header);
        await tester.pumpAndSettle();
        await tester.tap(day0Header);
        await tester.pumpAndSettle();
        expect(subjects.accessCount, accessesAfterInitial);

        // Exercise ALL 4 presets (4h -> 6h -> 8h -> back to 6h) with exact study/reserve splits.
        await tester.tap(find.byKey(EduFinalsAllocatorCard.budgetPresetKey(240)));
        await tester.pumpAndSettle();
        expect(changedBudget, 240);
        expect(find.text('核心 192m + 自测 48m (20%)'), findsOneWidget);
        expect(find.byKey(EduFinalsAllocatorCard.overloadBannerKey), findsNothing);
        expect(subjects.accessCount, greaterThan(accessesAfterInitial));

        await tester.tap(find.byKey(EduFinalsAllocatorCard.budgetPresetKey(480)));
        await tester.pumpAndSettle();
        expect(changedBudget, 480);
        expect(find.text('核心 384m + 自测 96m (20%)'), findsOneWidget);

        await tester.tap(find.byKey(EduFinalsAllocatorCard.budgetPresetKey(360)));
        await tester.pumpAndSettle();
        expect(changedBudget, 360);
        expect(find.text('核心 288m + 自测 72m (20%)'), findsOneWidget);
        expect(find.byKey(EduFinalsAllocatorCard.overloadBannerKey), findsNothing);

        // At 6h/day, Day 1 is the first active day (Day 0 is empty) and must be auto-expanded
        // with Linear Algebra's escalated block l1 immediately visible.
        final blockFinder = find.byKey(EduFinalsAllocatorCard.blockRowKey('la', 'l1'));
        expect(blockFinder, findsOneWidget);
        await tester.ensureVisible(blockFinder);
        await tester.tap(blockFinder);
        await tester.pumpAndSettle();
        expect(tappedBlock?.topicId, 'l1');
        expect(tappedBlock?.repeatSlipEscalated, isTrue);

        // Collapse Day 1 hides its block rows without re-running allocation.
        final accessesBeforeCollapse = subjects.accessCount;
        final day1Header = find.byKey(EduFinalsAllocatorCard.dayHeaderKey(1));
        await tester.ensureVisible(day1Header);
        await tester.tap(day1Header);
        await tester.pumpAndSettle();
        expect(find.byKey(EduFinalsAllocatorCard.blockRowKey('la', 'l1')), findsNothing);
        expect(subjects.accessCount, accessesBeforeCollapse);
      },
    );

    testWidgets('renders cleanly across 320px/360px/768px/1280px (incl. 480m at 320px + 1.3x) in light, dark, and plain ThemeData', (
      tester,
    ) async {
      final subjects = _sampleSubjects(start);

      for (final config in [
        (const Size(320, 640), Brightness.light, false, 1.3, 480),
        (const Size(320, 640), Brightness.light, false, 1.3, 120),
        (const Size(360, 640), Brightness.dark, false, 1.15, 360),
        (const Size(768, 1024), Brightness.light, true, 1.0, 240),
        (const Size(1280, 800), Brightness.dark, false, 1.0, 480),
      ]) {
        _setViewport(tester, config.$1);
        await tester.pumpWidget(
          _wrapCard(
            EduFinalsAllocatorCard(
              subjects: subjects,
              startDate: start,
              initialDailyMinutes: config.$5,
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

    testWidgets('handles empty-to-loaded hydration, NaN/clamped reserve in empty state, and non-hour Semantics', (
      tester,
    ) async {
      _setViewport(tester, const Size(360, 640));

      // NaN practiceReserveRatio in empty state must safely fall back to 20% without throwing.
      await tester.pumpWidget(
        _wrapCard(
          EduFinalsAllocatorCard(
            subjects: const [],
            startDate: start,
            practiceReserveRatio: double.nan,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(EduFinalsAllocatorCard.emptyStateKey), findsOneWidget);
      expect(find.textContaining('20%'), findsOneWidget);

      // Over-limit practiceReserveRatio (0.8) in empty state must clamp cleanly to 50%.
      await tester.pumpWidget(
        _wrapCard(
          EduFinalsAllocatorCard(
            subjects: const [],
            startDate: start,
            practiceReserveRatio: 0.8,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(EduFinalsAllocatorCard.emptyStateKey), findsOneWidget);
      expect(find.textContaining('50%'), findsOneWidget);

      // Hydrating subjects after initial empty mount must auto-expand the first active day!
      final hydratedSubjects = _sampleSubjects(start);
      final expectedHydratedPlan = allocateFinalsWeekBudget(
        subjects: hydratedSubjects,
        dailyMinutes: 90,
        startDate: start,
      );
      final firstActiveBlock = expectedHydratedPlan.days.firstWhere((d) => d.blocks.isNotEmpty).blocks.first;

      await tester.pumpWidget(
        _wrapCard(
          EduFinalsAllocatorCard(
            subjects: hydratedSubjects,
            startDate: start,
            initialDailyMinutes: 90, // Non-hour budget must read as '1h30m' in Semantics.
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(EduFinalsAllocatorCard.emptyStateKey), findsNothing);
      expect(
        find.byKey(EduFinalsAllocatorCard.blockRowKey(firstActiveBlock.subjectId, firstActiveBlock.topicId)),
        findsOneWidget,
      );
      expect(find.textContaining('预留 18 分钟闭卷自测'), findsOneWidget);

      final semantics = tester.getSemantics(find.byType(EduFinalsAllocatorCard));
      expect(semantics.label, contains('1h30m'));
    });
  });
}
