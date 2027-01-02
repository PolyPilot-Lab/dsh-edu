import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_fsrs_scheduler.dart';
import 'package:dsh_app/edu/edu_fsrs_store.dart';
import 'package:dsh_app/edu/edu_micro_retest_queue.dart';
import 'package:dsh_app/state/edu_fsrs_state.dart';
import 'package:dsh_app/state/edu_host_scope.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/edu/edu_exam_date_picker_dialog.dart';
import 'package:dsh_app/ui/edu/edu_finals_readiness_sheet.dart';
import 'package:dsh_app/ui/edu/edu_memory_radar_card.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart';

/// Pure in-memory [EduFsrsStore] for FakeAsync widget tests (real disk I/O and
/// atomic rename are tested in `edu_fsrs_store_test.dart`).
class _InMemoryFsrsStore extends EduFsrsStore {
  _InMemoryFsrsStore([Map<String, EduFsrsStoreSnapshot>? initial])
    : _byScope = Map<String, EduFsrsStoreSnapshot>.of(initial ?? const {});

  final Map<String, EduFsrsStoreSnapshot> _byScope;
  final Map<String, int> _revisions = {};

  @override
  Future<EduFsrsStoreSnapshot> load(String hostScope) async =>
      _byScope[hostScope] ?? EduFsrsStoreSnapshot.empty;

  @override
  Future<({EduFsrsStoreSnapshot snapshot, int revision})> loadWithRevision(String hostScope) async =>
      (snapshot: _byScope[hostScope] ?? EduFsrsStoreSnapshot.empty, revision: _revisions[hostScope] ?? 0);

  @override
  Future<int> save(String hostScope, EduFsrsStoreSnapshot snapshot) async {
    _byScope[hostScope] = snapshot;
    final nextRev = (_revisions[hostScope] ?? 0) + 1;
    _revisions[hostScope] = nextRev;
    return nextRev;
  }

  @override
  Future<({EduFsrsStoreSnapshot snapshot, int revision})> update(
    String hostScope,
    EduFsrsStoreSnapshot Function(EduFsrsStoreSnapshot current) transform,
  ) async {
    final current = _byScope[hostScope] ?? EduFsrsStoreSnapshot.empty;
    final next = transform(current);
    _byScope[hostScope] = next;
    final nextRev = (_revisions[hostScope] ?? 0) + 1;
    _revisions[hostScope] = nextRev;
    return (snapshot: next, revision: nextRev);
  }

  @override
  Future<int> clear(String hostScope) async {
    _byScope.remove(hostScope);
    final nextRev = (_revisions[hostScope] ?? 0) + 1;
    _revisions[hostScope] = nextRev;
    return nextRev;
  }
}

/// Pure in-memory [EduBookshelfRepository] for FakeAsync widget tests.
class _InMemoryBookshelfRepository extends EduBookshelfRepository {
  _InMemoryBookshelfRepository([this._state = EduBookshelfState.empty]);

  EduBookshelfState _state;

  @override
  Future<EduBookshelfState> load() async => _state;

  @override
  Future<void> save(EduBookshelfState state) async {
    _state = state;
  }

  @override
  Future<EduBookshelfState> update(
    EduBookshelfTransform transform, {
    bool clearIfEmpty = false,
  }) async {
    _state = transform(_state);
    return _state;
  }

  @override
  Future<void> clear() async {
    _state = EduBookshelfState.empty;
  }
}

void _setViewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding.zero;
  tester.view.viewPadding = FakeViewPadding.zero;
  addTearDown(tester.view.reset);
}

Widget _wrapStudio(
  Widget child, {
  Brightness brightness = Brightness.light,
  bool usePlainTheme = false,
  double textScale = 1.0,
  List<Override> overrides = const [],
}) {
  final scaled = Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child,
    ),
  );
  if (usePlainTheme) {
    return ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(brightness: brightness, useMaterial3: true),
        home: Scaffold(body: scaled),
      ),
    );
  }
  return testApp(
    Theme(
      data: applyEduStudioTheme(testTheme(brightness)),
      child: Scaffold(body: scaled),
    ),
    brightness: brightness,
    overrides: overrides,
  );
}

void main() {
  final baseTime = DateTime.utc(2027, 1, 10, 9, 0);

  group('EduExamDatePickerDialog', () {
    testWidgets('presets return normalized yyyy-MM-dd ISO strings, clear returns sentinel, cancel returns null', (
      tester,
    ) async {
      _setViewport(tester, const Size(390, 844));
      String? lastResult = 'unset';

      await tester.pumpWidget(
        _wrapStudio(
          Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () async {
                  lastResult = await showEduExamDatePickerDialog(
                    context,
                    subjectName: '高等数学',
                    initialExamDateIso: '2027-01-17',
                    now: baseTime,
                  );
                },
                child: const Text('打开考期选择'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> openAndTap(Key key) async {
        await tester.tap(find.text('打开考期选择'));
        await tester.pumpAndSettle();
        expect(find.byKey(EduExamDatePickerDialog.dialogKey), findsOneWidget);
        expect(find.textContaining('高等数学'), findsOneWidget);
        await tester.tap(find.byKey(key));
        await tester.pumpAndSettle();
      }

      await openAndTap(EduExamDatePickerDialog.presetTomorrowKey);
      expect(lastResult, '2027-01-11');

      await openAndTap(EduExamDatePickerDialog.preset3DaysKey);
      expect(lastResult, '2027-01-13');

      await openAndTap(EduExamDatePickerDialog.preset1WeekKey);
      expect(lastResult, '2027-01-17');

      await openAndTap(EduExamDatePickerDialog.preset2WeeksKey);
      expect(lastResult, '2027-01-24');

      await openAndTap(EduExamDatePickerDialog.clearDateKey);
      expect(lastResult, eduExamDateClearSentinel);

      await openAndTap(EduExamDatePickerDialog.cancelKey);
      expect(lastResult, isNull);
    });

    testWidgets('renders cleanly in dark mode & narrow viewport and supports custom date picker', (tester) async {
      _setViewport(tester, const Size(360, 720));
      String? pickedResult;

      await tester.pumpWidget(
        _wrapStudio(
          Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () async {
                  pickedResult = await showEduExamDatePickerDialog(
                    context,
                    subjectName: '线性代数',
                    now: baseTime,
                  );
                },
                child: const Text('选日期'),
              ),
            ),
          ),
          brightness: Brightness.dark,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('选日期'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(EduExamDatePickerDialog.customDateKey));
      await tester.pumpAndSettle();
      // Native Material DatePicker opens at initialDate (2027-01-17); tap day 20 and confirm.
      await tester.tap(find.text('20'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();

      expect(pickedResult, '2027-01-20');
    });
  });

  group('EduMemoryRadarCard exam badge & repeat-slip chip upgrades', () {
    testWidgets('shows exam-date badge and repeat-slip chip with callbacks without overflow at 320px/1.3x', (
      tester,
    ) async {
      const scheduler = EduFsrsScheduler();
      final snapshot = scheduler.buildRadar([
        EduFsrsCardState(
          key: '高数/中值定理-1',
          subject: '高等数学',
          title: '中值定理-1',
          stabilityDays: 1.4,
          difficulty: 7.0,
          reps: 2,
          lapses: 2,
          lastReviewedAt: baseTime.subtract(const Duration(hours: 48)),
          lastRating: EduFsrsRating.again,
        ),
      ], now: baseTime);

      var setExamTapped = 0;
      var repeatSlipTapped = 0;

      for (final config in [
        (const Size(320, 640), Brightness.light, 1.3),
        (const Size(1280, 800), Brightness.dark, 1.0),
      ]) {
        _setViewport(tester, config.$1);
        await tester.pumpWidget(
          _wrapStudio(
            SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: EduMemoryRadarCard(
                snapshot: snapshot,
                examDateIso: '2027-01-13',
                examDaysRemaining: 3,
                onSetExamDate: () => setExamTapped++,
                repeatSlipCount: 2,
                onTapRepeatSlips: () => repeatSlipTapped++,
              ),
            ),
            brightness: config.$2,
            textScale: config.$3,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(EduMemoryRadarCard.examDateBadgeKey), findsOneWidget);
        expect(find.text('距考 3 天'), findsOneWidget);
        expect(find.byKey(EduMemoryRadarCard.repeatSlipChipKey), findsOneWidget);
        expect(find.text('反复错 2 处 · 需 2 道新题验真'), findsOneWidget);
      }

      await tester.tap(find.byKey(EduMemoryRadarCard.examDateBadgeKey));
      await tester.tap(find.byKey(EduMemoryRadarCard.repeatSlipChipKey));
      await tester.pumpAndSettle();
      expect(setExamTapped, 1);
      expect(repeatSlipTapped, 1);
    });

    testWidgets('empty radar card still shows tappable 设考期 badge when onSetExamDate is provided', (tester) async {
      _setViewport(tester, const Size(360, 640));
      var tapped = false;
      final empty = const EduFsrsScheduler().buildRadar(const [], now: baseTime);

      await tester.pumpWidget(
        _wrapStudio(
          Padding(
            padding: const EdgeInsets.all(12),
            child: EduMemoryRadarCard(
              snapshot: empty,
              onSetExamDate: () => tapped = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('设考期'), findsOneWidget);
      await tester.tap(find.byKey(EduMemoryRadarCard.examDateBadgeKey));
      await tester.pumpAndSettle();
      expect(tapped, isTrue);
    });
  });

  group('EduFinalsReadinessSheet multi-subject dashboard', () {
    List<Override> buildSeededOverrides() {
      final shelfRepo = _InMemoryBookshelfRepository(
        EduBookshelfState(
          books: [
            EduSubjectBook(
              id: 'subj_math',
              name: '高等数学',
              accentIndex: 0,
              examDateIso: '2027-01-20',
              updatedAt: baseTime.toIso8601String(),
            ),
            EduSubjectBook(
              id: 'subj_la',
              name: '线性代数',
              accentIndex: 1,
              examDateIso: '2027-01-12',
              updatedAt: baseTime.toIso8601String(),
            ),
            EduSubjectBook(
              id: 'subj_prob',
              name: '概率统计',
              accentIndex: 2,
              updatedAt: baseTime.toIso8601String(),
            ),
          ],
          activeSubjectId: 'subj_math',
        ),
      );

      // Seed 1 escalated repeat-slip (with 1/2 fresh variants passed), 1 independent pass, 1 assisted-only item.
      var slip = EduFsrsRecord.initial(key: '线代/正交对角化', subject: '线性代数', title: '正交对角化');
      slip = slip
          .applyReview(
            rating: EduFsrsRating.again,
            now: baseTime.subtract(const Duration(days: 3)),
            mistakeTag: 'domain_or_boundary',
          )
          .record
          .applyReview(
            rating: EduFsrsRating.again,
            now: baseTime.subtract(const Duration(days: 2)),
            mistakeTag: 'domain_or_boundary',
          )
          .record
          .applyReview(
            rating: EduFsrsRating.good,
            now: baseTime.subtract(const Duration(days: 1)),
            freshQuestionId: '线代/正交对角化-v1',
          )
          .record;

      final passMath = EduFsrsRecord.initial(key: '高数/中值定理', subject: '高等数学', title: '中值定理')
          .applyReview(rating: EduFsrsRating.good, now: baseTime.subtract(const Duration(days: 1)))
          .record;

      final assistedProb = EduFsrsRecord.initial(key: '概率/条件期望', subject: '概率统计', title: '条件期望')
          .applyReview(rating: EduFsrsRating.easy, assisted: true, now: baseTime.subtract(const Duration(hours: 12)))
          .record;

      final store = _InMemoryFsrsStore({
        'test-host': EduFsrsStoreSnapshot(
          records: {
            slip.key: slip,
            passMath.key: passMath,
            assistedProb.key: assistedProb,
          },
        ),
      });

      return [
        eduHostScopeProvider.overrideWithValue('test-host'),
        eduFsrsStoreProvider.overrideWithValue(store),
        eduFsrsClockProvider.overrideWithValue(() => baseTime),
        eduBookshelfRepoProvider.overrideWithValue(shelfRepo),
        studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
      ];
    }

    testWidgets(
      'sorts subjects by nearest exam, displays honest R(t_exam) & repeat-slip spotlight, updates exam date live, and launches micro-retest',
      (tester) async {
        final overrides = buildSeededOverrides();
        _setViewport(tester, const Size(412, 900));

        List<EduFsrsCardState>? retestCards;
        List<EduMicroRetestItem>? retestItems;
        EduFsrsRecord? tappedSlip;

        await tester.pumpWidget(
          _wrapStudio(
            EduFinalsReadinessSheet(
              now: baseTime,
              onStartMicroRetest: (cards) => retestCards = cards,
              onStartMicroRetestItems: (items) => retestItems = items,
              onPracticeRepeatSlip: (rec) => tappedSlip = rec,
            ),
            overrides: overrides,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Verify subject order on screen: 线性代数 (2d) < 高等数学 (10d) < 概率统计 (unset).
        final laY = tester.getTopLeft(find.byKey(EduFinalsReadinessSheet.subjectCardKey('subj_la'))).dy;
        final mathY = tester.getTopLeft(find.byKey(EduFinalsReadinessSheet.subjectCardKey('subj_math'))).dy;
        final probY = tester.getTopLeft(find.byKey(EduFinalsReadinessSheet.subjectCardKey('subj_prob'))).dy;
        expect(laY, lessThan(mathY));
        expect(mathY, lessThan(probY));

        // Verify honest breakdown & repeat-slip spotlight.
        expect(find.byKey(EduFinalsReadinessSheet.repeatSlipSpotlightKey), findsOneWidget);
        expect(find.textContaining('反复错题警戒'), findsOneWidget);
        expect(find.textContaining('已过新题 1/2'), findsOneWidget);
        expect(find.textContaining('闭卷独立过'), findsWidgets);
        expect(find.textContaining('仅听过/看过'), findsWidgets);
        expect(find.textContaining('R(t_exam)'), findsWidgets);
        expect(find.text('2 天后考'), findsOneWidget);
        expect(find.text('10 天后考'), findsOneWidget);
        expect(find.text('未设考期'), findsOneWidget);

        // Tap repeat-slip row invokes onPracticeRepeatSlip.
        await tester.tap(find.byKey(EduFinalsReadinessSheet.repeatSlipRowKey('线代/正交对角化')));
        await tester.pumpAndSettle();
        expect(tappedSlip?.key, '线代/正交对角化');

        // 1-tap 设考期 on 概率统计 -> choose '明天' (1d) -> 概率统计 immediately moves to the TOP!
        final setProbBtn = find.byKey(EduFinalsReadinessSheet.setExamDateButtonKey('subj_prob'));
        await tester.ensureVisible(setProbBtn);
        await tester.tap(setProbBtn);
        await tester.pumpAndSettle();
        expect(find.byKey(EduExamDatePickerDialog.dialogKey), findsOneWidget);
        await tester.tap(find.byKey(EduExamDatePickerDialog.presetTomorrowKey));
        await tester.pumpAndSettle();

        expect(find.text('明天考试'), findsOneWidget);
        final probYAfter = tester.getTopLeft(find.byKey(EduFinalsReadinessSheet.subjectCardKey('subj_prob'))).dy;
        final laYAfter = tester.getTopLeft(find.byKey(EduFinalsReadinessSheet.subjectCardKey('subj_la'))).dy;
        expect(probYAfter, lessThan(laYAfter));

        // 1-tap 开始 90 秒闭卷保鲜 invokes both callbacks with escalated slip prioritized first.
        await tester.tap(find.byKey(EduFinalsReadinessSheet.startMicroRetestCtaKey));
        await tester.pumpAndSettle();
        expect(retestCards, isNotNull);
        expect(retestCards!.first.key, '线代/正交对角化');
        expect(retestItems, isNotNull);
        expect(retestItems!.first.id, '线代/正交对角化');
        expect(retestItems!.first.pastMistakeCounts[EduMistakeCategory.domainOrBoundary], 2);
      },
    );

    testWidgets('opens via showEduFinalsReadinessSheet and renders cleanly across 360px/768px/1280px light & dark', (
      tester,
    ) async {
      final overrides = buildSeededOverrides();

      for (final (idx, config) in [
        (const Size(360, 640), Brightness.light, false),
        (const Size(360, 640), Brightness.dark, false),
        (const Size(768, 1024), Brightness.light, true),
        (const Size(1280, 800), Brightness.dark, false),
      ].indexed) {
        _setViewport(tester, config.$1);
        await tester.pumpWidget(
          KeyedSubtree(
            key: ValueKey<int>(idx),
            child: _wrapStudio(
              EduFinalsReadinessSheet(
                now: baseTime,
                onStartMicroRetest: (_) {},
              ),
              brightness: config.$2,
              usePlainTheme: config.$3,
              overrides: overrides,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(EduFinalsReadinessSheet.sheetKey), findsOneWidget);
      }

      // Also verify modal launcher showEduFinalsReadinessSheet opens and closes cleanly.
      _setViewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        KeyedSubtree(
          key: const ValueKey<String>('modal-launcher'),
          child: _wrapStudio(
            Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => showEduFinalsReadinessSheet(context, now: baseTime, onStartMicroRetest: (_) {}),
                  child: const Text('打开期末雷达'),
                ),
              ),
            ),
            overrides: overrides,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开期末雷达'));
      await tester.pumpAndSettle();
      expect(find.byKey(EduFinalsReadinessSheet.sheetKey), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders calm empty state when no subjects or records exist', (tester) async {
      _setViewport(tester, const Size(360, 640));

      await tester.pumpWidget(
        _wrapStudio(
          EduFinalsReadinessSheet(now: baseTime),
          overrides: [
            eduHostScopeProvider.overrideWithValue('empty-host'),
            eduFsrsStoreProvider.overrideWithValue(_InMemoryFsrsStore()),
            eduFsrsClockProvider.overrideWithValue(() => baseTime),
            eduBookshelfRepoProvider.overrideWithValue(_InMemoryBookshelfRepository()),
            studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(EduFinalsReadinessSheet.emptyStateKey), findsOneWidget);
      expect(find.text('暂无期末追踪记录'), findsOneWidget);
    });
  });
}
