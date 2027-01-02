import 'dart:async';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_lasso.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_player.dart';
import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/board/edu_lab_humanities_spec.dart';
import 'package:dsh_app/companion/companion_voice.dart';
import 'package:dsh_app/companion/companion_voice_source.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/speech/edge_tts.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/speech/speech_settings.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_controllers.dart';
import 'package:dsh_app/ui/board/edu_board_handwrite_reveal.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_study.dart';
import 'package:dsh_app/ui/board/edu_board_voice_dock.dart';
import 'package:dsh_app/ui/settings/interface_page.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

class _DelayedPaceController extends EduBoardWritePaceController {
  _DelayedPaceController(this.gate, this.resolvedPace);

  final Completer<void> gate;
  final EduBoardWritePace resolvedPace;
  bool _done = false;

  @override
  bool get isLoaded => _done;

  @override
  EduBoardWritePace build() => EduBoardWritePace.normal;

  @override
  Future<EduBoardWritePace> ensureLoaded() async {
    await gate.future;
    _done = true;
    state = resolvedPace;
    return resolvedPace;
  }
}

class _DelayedStudy extends EduBoardStudy {
  _DelayedStudy() : super(ProviderContainer(), 'pace-test-session');

  final requests = <String>[];
  final writes = <Completer<bool>>[];

  @override
  Future<bool> reveal(EduBoardDoc doc, EduBoardStep step) {
    requests.add(step.id);
    final write = Completer<bool>();
    writes.add(write);
    return write.future;
  }
}

class _HydratedPaceController extends EduBoardWritePaceController {
  _HydratedPaceController(this._pace);

  final EduBoardWritePace _pace;

  @override
  bool get isLoaded => true;

  @override
  EduBoardWritePace build() => _pace;

  @override
  Future<EduBoardWritePace> ensureLoaded() async => _pace;
}

class _FixedVoiceSettingsController extends SpeechVoiceSettingsController {
  _FixedVoiceSettingsController(this._settings);

  final CompanionVoiceSettings _settings;

  @override
  CompanionVoiceSettings? build() => _settings;

  @override
  Future<CompanionVoiceSettings> ready() async => _settings;
}

class _FakeSystemCompanionVoice extends CompanionVoice {
  _FakeSystemCompanionVoice({this.speechDuration = const Duration(milliseconds: 3000)});

  final Duration speechDuration;
  final _fakeEvents = StreamController<CompanionVoiceEvent>.broadcast();
  final _timers = <Timer>[];

  @override
  Stream<CompanionVoiceEvent> get events => _fakeEvents.stream;

  @override
  Future<bool> ready({String language = 'zh-CN'}) async => true;

  @override
  Future<bool> speak(
    String id,
    String text, {
    bool flush = false,
    bool ohosCall = false,
    double rate = CompanionVoice.rate,
  }) async {
    scheduleMicrotask(() {
      if (!_fakeEvents.isClosed) {
        _fakeEvents.add(CompanionVoiceEvent(CompanionVoiceEventType.start, id));
      }
    });
    _timers.add(
      Timer(speechDuration, () {
        if (!_fakeEvents.isClosed) {
          _fakeEvents.add(CompanionVoiceEvent(CompanionVoiceEventType.done, id));
        }
      }),
    );
    return true;
  }

  @override
  Future<void> stop() async {
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
  }

  @override
  void dispose() {
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
    unawaited(_fakeEvents.close());
    super.dispose();
  }
}

class _ControlledReadAloudController extends ReadAloudController {
  String? lastToggledId;
  String? lastPrefetchedId;

  @override
  ReadAloudState build() => const ReadAloudState();

  @override
  void setPlaybackRate(double rate) => state = state.copyWith(playbackRate: rate);

  @override
  Future<void> prefetch(
    String messageId,
    String markdown, {
    int maxChunks = ReadAloudController.defaultPrefetchMaxChunks,
  }) async {
    lastPrefetchedId = messageId;
  }

  @override
  Future<void> toggle(String messageId, String markdown, {void Function(Object error)? onError}) async {
    lastToggledId = messageId;
    state = ReadAloudState(id: messageId, phase: ReadAloudPhase.loading);
  }

  void emitState(ReadAloudState next) {
    state = next;
  }

  @override
  void stop() {
    if (!ref.mounted) return;
    state = const ReadAloudState();
  }

  @override
  void stopWhere(bool Function(String id) reading) {
    if (!ref.mounted) return;
    final id = state.id;
    if (id != null && reading(id)) stop();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('EduBoardWritePace & proportional section timing', () {
    test('default normal pace is calmer than fast, and upstream pace is immediate (0ms)', () {
      const step = EduBoardStep(
        id: 's1',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '分步推导',
        formula: "f'(x)=2x",
        body: '把原函数按幂函数求导法则展开，再代入 x=1 得到切线斜率，最后写出点斜式方程。',
      );

      final slowMs = EduBoardWritingNotifier.durationMsForStep(step, pace: EduBoardWritePace.slow);
      final normalMs = EduBoardWritingNotifier.durationMsForStep(step);
      final fastMs = EduBoardWritingNotifier.durationMsForStep(step, pace: EduBoardWritePace.fast);
      final upstreamMs = EduBoardWritingNotifier.durationMsForStep(step, pace: EduBoardWritePace.upstream);

      expect(slowMs, greaterThan(normalMs));
      expect(normalMs, greaterThan(fastMs));
      expect(normalMs, inInclusiveRange(EduBoardWritePace.normal.minMs, EduBoardWritePace.normal.maxMs));
      expect(upstreamMs, 0);
      expect(EduBoardWritePace.upstream.description, contains('上游大模型'));

      // Real ~105-rune steps stay near natural reading pace (~12 chars/s -> ~8.75s),
      // neither crushed down to ~5s nor dragging sluggishly past 12s.
      const longStep = EduBoardStep(
        id: 's-real-long',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '切线方程完整推导',
        formula: "f'(x)=2x \\Rightarrow f'(1)=2",
        body: '第一步按幂函数求导法则写出导函数；第二步把切点横坐标代入导函数求得切线斜率；第三步确认切点纵坐标并带入点斜式方程，最后整理成斜截式。',
      );
      expect(EduBoardWritingNotifier.durationMsForStep(longStep), inInclusiveRange(8000, 9500));
      expect(
        EduBoardWritingNotifier.durationMsForStep(longStep, pace: EduBoardWritePace.slow),
        greaterThanOrEqualTo(14000),
      );
    });

    test('EduBoardWritePaceController hydrates persisted pace and respects race guard', () async {
      SharedPreferences.setMockInitialValues({'edu_board.write_pace.v1': 'slow'});
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(eduBoardWritePaceProvider), EduBoardWritePace.normal);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(eduBoardWritePaceProvider), EduBoardWritePace.slow);

      // Local selection wins over stale disk value.
      final raceContainer = ProviderContainer();
      addTearDown(raceContainer.dispose);
      raceContainer.read(eduBoardWritePaceProvider.notifier).select(EduBoardWritePace.upstream);
      await Future<void>.delayed(Duration.zero);
      expect(raceContainer.read(eduBoardWritePaceProvider), EduBoardWritePace.upstream);
    });

    test('EduBoardPlayer respects injected pace preset including upstream 0ms', () {
      const step = EduBoardStep(
        id: 's1',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '推导',
        body: '这是一段包含多行讲解的板书内容，用来测试速度档位对书写时长的影响。',
      );
      final doc = EduBoardDoc(
        id: 'b-pace',
        title: 'Pace Test',
        columns: const [
          EduBoardColumn(
            id: 'c1',
            title: 'Col',
            steps: [step],
          ),
        ],
        steps: const [step],
      );

      final normalPlayer = EduBoardPlayer(doc: doc, pace: EduBoardWritePace.normal)..start(nowMs: 0);
      final normalEffects = normalPlayer.onVoiceStarted('s1', nowMs: 100);
      final normalStart = normalEffects.whereType<EduPlayerStartWritingEffect>().single;
      expect(normalStart.durationMs, greaterThan(2600));

      final upstreamPlayer = EduBoardPlayer(doc: doc, pace: EduBoardWritePace.upstream)..start(nowMs: 0);
      final upstreamEffects = upstreamPlayer.onVoiceStarted('s1', nowMs: 100);
      final upstreamStart = upstreamEffects.whereType<EduPlayerStartWritingEffect>().single;
      expect(upstreamStart.durationMs, 0);
    });

    testWidgets('EduBoardCard gives long multi-line body a majority of the writing timeline', (tester) async {
      const longStep = EduBoardStep(
        id: 's-long',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '求导',
        formula: r'\frac{d}{dx}(x^2) = 2x',
        body: '第一步先写出差商，第二步化简分子中的增量项，第三步令增量趋近于零得到导函数，第四步代入具体点求得切线斜率。',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: SizedBox(
              width: 440,
              child: EduBoardCard(
                step: longStep,
                active: true,
                readingPhase: ReadAloudPhase.idle,
                // At 30% of the step, title + formula are done and body has just begun,
                // leaving ~70% of the step duration dedicated to the multi-line body.
                writeProgress: 0.30,
                writingActive: true,
                onSelect: () {},
                onReadStep: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final bodyReveals = tester
          .widgetList<EduBoardHandwriteReveal>(find.byType(EduBoardHandwriteReveal))
          .where((w) => !w.singleLine)
          .toList();
      // Last non-singleLine reveal is the body; it should still be early (< 25%) at wp=0.30.
      expect(bodyReveals.last.progress, inExclusiveRange(0.0, 0.25));
    });

    testWidgets('EduBoardCard renders whyUnderFormula directly under formula above body and sweeps top-to-bottom', (
      tester,
    ) async {
      const step = EduBoardStep(
        id: 's-why-order',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '移项整理',
        formula: r'x^2 - 4 = 0',
        why: '利用平方差公式便于直接因式分解',
        body: '把常数项移到等号左侧后即可写出标准二次方程形式，再继续因式分解求根。',
      );

      Widget buildCard(double progress, {EduBoardStep? overrideStep}) => MaterialApp(
        theme: buildLightTheme(),
        home: Scaffold(
          body: SizedBox(
            width: 440,
            child: EduBoardCard(
              step: overrideStep ?? step,
              active: true,
              readingPhase: ReadAloudPhase.idle,
              writeProgress: progress,
              writingActive: progress < 1.0,
              restingNib: true,
              onSelect: () {},
              onReadStep: () {},
            ),
          ),
        ),
      );

      // 1. Visual Y order: formula sits above why, and why sits directly above body.
      await tester.pumpWidget(buildCard(1.0));
      await tester.pump();
      final formulaFinder = find.byWidgetPredicate((w) => w is EduBoardHandwriteReveal && w.singleLine);
      final formulaRect = tester.getRect(formulaFinder);
      final whyRect = tester.getRect(find.text(step.why!));
      final bodyRect = tester.getRect(find.textContaining('把常数项移到等号左侧'));
      expect(formulaRect.bottom, lessThanOrEqualTo(whyRect.top + 0.5));
      expect(whyRect.bottom, lessThanOrEqualTo(bodyRect.top + 0.5));

      // Resting nib belongs solely to the bottom-most section (body when hasBody, why when !hasBody).
      final doneReveals = tester.widgetList<EduBoardHandwriteReveal>(find.byType(EduBoardHandwriteReveal)).toList();
      final restingReveals = doneReveals.where((r) => r.restingNib).toList();
      expect(restingReveals, hasLength(1));
      expect(restingReveals.single, same(doneReveals.last));

      const formulaWhyOnly = EduBoardStep(
        id: 's-why-only',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '移项整理',
        formula: r'x^2 - 4 = 0',
        why: '利用平方差公式便于直接因式分解',
        body: '',
      );
      await tester.pumpWidget(buildCard(1.0, overrideStep: formulaWhyOnly));
      await tester.pump();
      final whyOnlyReveals = tester.widgetList<EduBoardHandwriteReveal>(find.byType(EduBoardHandwriteReveal)).toList();
      final whyOnlyResting = whyOnlyReveals.where((r) => r.restingNib).toList();
      expect(whyOnlyResting, hasLength(1));
      expect(whyOnlyResting.single, same(whyOnlyReveals.last));

      // 2. Writing timeline matches top-to-bottom visual order: when why is mid-write,
      // title + formula are complete and body has not started yet (no pen teleport).
      // Weights: title=0.18, formula=0.34, why=15/32=0.46875, body=34/22=1.54545 -> total≈2.5342.
      // Formula ends at (0.18+0.34)/2.5342 ≈ 0.205; why spans [0.205, 0.390]; body starts at 0.390.
      await tester.pumpWidget(buildCard(0.30));
      await tester.pump();
      final midReveals = tester.widgetList<EduBoardHandwriteReveal>(find.byType(EduBoardHandwriteReveal)).toList();
      // Non-singleLine reveals in tree order: [title, whyUnderFormula, body].
      final proseReveals = midReveals.where((r) => !r.singleLine).toList();
      expect(proseReveals, hasLength(3));
      expect(proseReveals[0].progress, 1.0); // title finished
      expect(proseReveals[1].progress, inExclusiveRange(0.0, 1.0)); // whyUnderFormula actively writing
      expect(proseReveals[2].progress, 0.0); // body waiting below why
    });

    testWidgets('EduBoardCard masks whyUnderFormula inside EduPredictGateCard under formula and writes body first', (
      tester,
    ) async {
      const step = EduBoardStep(
        id: 's-predict-why',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '先猜一猜导数结果',
        formula: r'f^\prime(x) = 3x^2',
        why: '幂函数求导把指数 3 提到前面并减 1',
        body: '根据幂函数求导规律，预测三次函数的导数形式。',
        predict: EduPredictChallenge(
          question: 'x³ 的导数系数是几？',
          options: ['2', '3'],
          correctIndex: 1,
        ),
      );

      Widget buildCard(double progress) => MaterialApp(
        theme: buildLightTheme(),
        home: Scaffold(
          body: SizedBox(
            width: 440,
            child: EduBoardCard(
              step: step,
              active: true,
              readingPhase: ReadAloudPhase.idle,
              writeProgress: progress,
              writingActive: progress < 1.0,
              onSelect: () {},
              onReadStep: () {},
            ),
          ),
        ),
      );

      // Before skipping/picking prediction: whyUnderFormula stays hidden inside EduPredictGateCard,
      // and the visible prompt body writes right after title (before the gated formula).
      await tester.pumpWidget(buildCard(0.25));
      await tester.pump();
      expect(find.text(step.why!), findsNothing);
      final maskedReveals = tester
          .widgetList<EduBoardHandwriteReveal>(find.byType(EduBoardHandwriteReveal))
          .where((r) => !r.singleLine)
          .toList();
      // Only [title, body] are mounted while the predict gate is locked; body is already writing.
      expect(maskedReveals, hasLength(2));
      expect(maskedReveals[0].progress, 1.0);
      expect(maskedReveals[1].progress, greaterThan(0.0));

      // After revealing the prediction gate, whyUnderFormula appears directly under formula.
      await tester.pumpWidget(buildCard(1.0));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('predict-skip')));
      await tester.pumpAndSettle();
      expect(find.text(step.why!), findsOneWidget);
      final formulaFinder = find.byWidgetPredicate((w) => w is EduBoardHandwriteReveal && w.singleLine);
      final formulaRect = tester.getRect(formulaFinder);
      final whyRect = tester.getRect(find.text(step.why!));
      expect(formulaRect.bottom, lessThanOrEqualTo(whyRect.top + 0.5));
    });

    testWidgets('InterfacePage renders 4-tier 板书笔画速度 setting in EDU mode and hides it in non-EDU', (tester) async {
      usePhoneView(tester);
      await tester.pumpWidget(
        testApp(
          const InterfacePage(),
          overrides: [eduEditionProvider.overrideWithValue(true)],
        ),
      );
      await pumpFrames(tester, 6);

      final paceFinder = find.byKey(const ValueKey('edu-board-write-pace-segment'));
      await tester.scrollUntilVisible(paceFinder, 140, scrollable: find.byType(Scrollable).first);
      await pumpFrames(tester, 2);
      expect(paceFinder, findsOneWidget);
      expect(find.text('板书笔画速度'), findsOneWidget);
      expect(find.textContaining('上游大模型速度'), findsOneWidget);

      await tester.tap(find.text('最快'));
      await pumpFrames(tester, 3);
      final container = ProviderScope.containerOf(tester.element(paceFinder));
      expect(container.read(eduBoardWritePaceProvider), EduBoardWritePace.upstream);

      await tester.pumpWidget(
        testApp(
          const InterfacePage(),
          overrides: [eduEditionProvider.overrideWithValue(false)],
        ),
      );
      await pumpFrames(tester, 6);
      expect(find.byKey(const ValueKey('edu-board-write-pace-segment')), findsNothing);
    });

    test('upstream 0ms pace waits boundedly while TTS is loading so ~2100ms audio is not cancelled', () {
      const s1 = EduBoardStep(id: 's1', columnIndex: 0, order: 0, kind: EduStepKind.derivation, title: '第一步', body: '讲解内容');
      const s2 = EduBoardStep(id: 's2', columnIndex: 0, order: 1, kind: EduStepKind.derivation, title: '第二步', body: '继续讲解');
      const doc = EduBoardDoc(
        id: 'b-upstream-wait',
        title: 'Upstream Voice Wait',
        columns: [EduBoardColumn(id: 'c1', title: 'Col', steps: [s1, s2])],
        steps: [s1, s2],
      );

      // 1. Voice still loading at 1500ms fallback -> reveals step 1 immediately (0ms),
      // holds step 1 past 1950ms, and lets 2100ms audio play to completion.
      final player = EduBoardPlayer(
        doc: doc,
        pace: EduBoardWritePace.upstream,
        gateMs: 1500,
        gapMs: 450,
        maxVoiceLoadWaitMs: 4500,
      )..start(nowMs: 0);
      expect(player.onVoiceLoadingChanged('s1', loading: true, nowMs: 0), isEmpty);

      final gateEffects = player.tick(1500);
      expect(gateEffects.whereType<EduPlayerStartWritingEffect>().single.durationMs, 0);

      // Past 1500 + 450 = 1950ms while still loading -> must NOT advance or cancel audio!
      expect(player.tick(1520).whereType<EduPlayerAdvanceEffect>(), isEmpty);
      expect(player.tick(1950).whereType<EduPlayerAdvanceEffect>(), isEmpty);
      expect(player.tick(2050).whereType<EduPlayerAdvanceEffect>(), isEmpty);
      expect(player.currentStepId, 's1');

      // Voice becomes ready at 2100ms -> accepted cleanly and waits for natural voice end.
      expect(player.onVoiceStarted('s1', nowMs: 2100), isEmpty);
      expect(player.tick(3500).whereType<EduPlayerAdvanceEffect>(), isEmpty);
      expect(player.onVoiceEnded('s1', nowMs: 3600), isEmpty);
      final advance = player.tick(4050).whereType<EduPlayerAdvanceEffect>().single;
      expect(advance.toStepId, 's2');

      // 2. Bounded ceiling: if TTS stays stuck loading forever, player still advances after maxVoiceLoadWaitMs + gapMs.
      final stuckPlayer = EduBoardPlayer(
        doc: doc,
        pace: EduBoardWritePace.upstream,
        gateMs: 1500,
        gapMs: 450,
        maxVoiceLoadWaitMs: 4500,
      )..start(nowMs: 0);
      stuckPlayer.onVoiceLoadingChanged('s1', loading: true, nowMs: 0);
      stuckPlayer.tick(1500);
      expect(stuckPlayer.tick(4400).whereType<EduPlayerAdvanceEffect>(), isEmpty);
      final fallbackAdvance = stuckPlayer.tick(4960).whereType<EduPlayerAdvanceEffect>().single;
      expect(fallbackAdvance.toStepId, 's2');

      // 3. Normal-pace long write (> maxVoiceLoadWaitMs) incurs zero extra post-write dead wait when TTS stays stuck.
      const longStep = EduBoardStep(
        id: 's-long-normal',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '写出幂函数导数',
        body: '把指数搬到前面做系数，再将指数减一即可得到导函数，然后代入切点横坐标求出具体斜率。',
        formula: 'f(x) = x^2',
        why: '导数几何意义即切线斜率',
      );
      const longDoc = EduBoardDoc(
        id: 'b-normal-stuck',
        title: 'Normal Stuck',
        columns: [EduBoardColumn(id: 'c1', title: 'Col', steps: [longStep, s2])],
        steps: [longStep, s2],
      );
      final longPlayer = EduBoardPlayer(
        doc: longDoc,
        pace: EduBoardWritePace.normal,
        gateMs: 1500,
        gapMs: 450,
        maxVoiceLoadWaitMs: 4500,
      )..start(nowMs: 0);
      longPlayer.onVoiceLoadingChanged(longStep.id, loading: true, nowMs: 0);
      final writeMs = longPlayer.tick(1500).whereType<EduPlayerStartWritingEffect>().single.durationMs;
      expect(writeMs, greaterThan(4500));
      final longAdvance = longPlayer.tick(1500 + writeMs + 450).whereType<EduPlayerAdvanceEffect>().single;
      expect(longAdvance.toStepId, 's2');
    });

    testWidgets('cold-start autoStartLecture waits for persisted pace hydration and ignores stale doc callbacks', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const sA = EduBoardStep(
        id: 'sA',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '旧文档第一步',
        body: '这是一段足够长的旧板书内容，用于验证切文档后旧文档回调不会污染新文档。',
      );
      const sB = EduBoardStep(
        id: 'sB',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '新文档第一步',
        body: '这是一段足够长的新板书内容，用于区分正常慢写与最快 0ms 立即显现。',
      );
      const docA = EduBoardDoc(
        id: 'cold-a',
        title: 'Cold A',
        columns: [EduBoardColumn(id: 'c1', title: 'Col', steps: [sA])],
        steps: [sA],
      );
      const docB = EduBoardDoc(
        id: 'cold-b',
        title: 'Cold B',
        columns: [EduBoardColumn(id: 'c1', title: 'Col', steps: [sB])],
        steps: [sB],
      );

      // 1. Same ProviderScope + same EduBoardPage state: switching docA -> docB
      // before pace hydration finishes suppresses docA's stale callback and applies
      // persisted upstream (0ms) pace to docB.
      final gate1 = Completer<void>();
      final archive = EduBoardArchive(rootDir: () async => throw StateError('memory'));
      final docNotifier = ValueNotifier<EduBoardDoc>(docA);
      addTearDown(docNotifier.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            eduBoardWritePaceProvider.overrideWith(() => _DelayedPaceController(gate1, EduBoardWritePace.upstream)),
          ],
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            locale: const Locale('zh'),
            theme: buildLightTheme(),
            home: ValueListenableBuilder<EduBoardDoc>(
              valueListenable: docNotifier,
              builder: (_, doc, _) => EduBoardPage(doc: doc, archive: archive, autoStartLecture: true),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      Finder card(String id) => find.byWidgetPredicate((w) => w is EduBoardCard && w.step.id == id);
      expect(tester.widget<EduBoardCard>(card('sA')).writeProgress, 0.0);

      // Switch to docB on the SAME EduBoardPage state BEFORE hydration finishes.
      docNotifier.value = docB;
      await tester.pump();
      expect(tester.widget<EduBoardCard>(card('sB')).writeProgress, 0.0);

      // Complete hydration: docA callback is ignored; docB starts with persisted upstream (0ms) pace!
      gate1.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1550));
      await tester.pump(const Duration(milliseconds: 50));

      expect(card('sA'), findsNothing);
      expect(tester.widget<EduBoardCard>(card('sB')).writeProgress, 1.0);
      expect(tester.takeException(), isNull);

      // 2. Switching from an autoStartLecture docA to a non-autoStart docB before hydration
      // must NOT allow docA's stale callback to trigger lecture playback on docB.
      final gate2 = Completer<void>();
      final autoNotifier = ValueNotifier<(EduBoardDoc, bool)>((docA, true));
      addTearDown(autoNotifier.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            eduBoardWritePaceProvider.overrideWith(() => _DelayedPaceController(gate2, EduBoardWritePace.slow)),
          ],
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            locale: const Locale('zh'),
            theme: buildLightTheme(),
            home: ValueListenableBuilder<(EduBoardDoc, bool)>(
              valueListenable: autoNotifier,
              builder: (_, cfg, _) => EduBoardPage(doc: cfg.$1, archive: archive, autoStartLecture: cfg.$2),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.widget<EduBoardCard>(card('sA')).writeProgress, 0.0);

      autoNotifier.value = (docB, false);
      await tester.pump();
      gate2.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // Non-autoStart docB started normal choreography writing (not held at 0 by docA's voice gate).
      expect(tester.widget<EduBoardCard>(card('sB')).writeProgress, greaterThan(0.0));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    test('upstream 0ms pace preserves word-aligned cue while loading and triggers on delayed word boundary', () {
      const cue = EduBoardCue(id: 'c_late_tts', kind: EduCueKind.circle, stepId: 's1', word: '负号');
      const s1 = EduBoardStep(
        id: 's1',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '第一步',
        body: '这里注意负号变化',
        say: '这里注意负号变化',
        cues: [cue],
      );
      const s2 = EduBoardStep(
        id: 's2',
        columnIndex: 0,
        order: 1,
        kind: EduStepKind.derivation,
        title: '第二步',
        body: '继续推导',
      );
      const doc = EduBoardDoc(
        id: 'b-upstream-cue',
        title: 'Upstream Cue Alignment',
        columns: [EduBoardColumn(id: 'c1', title: 'Col', steps: [s1, s2])],
        steps: [s1, s2],
      );

      // 1. Delayed TTS (2100ms) with word boundary at 600ms (-120ms lead -> 2580ms):
      // zero-duration writing at 1500/1520ms must NOT prematurely consume c_late_tts.
      final player = EduBoardPlayer(
        doc: doc,
        pace: EduBoardWritePace.upstream,
        gateMs: 1500,
        gapMs: 450,
        maxVoiceLoadWaitMs: 4500,
      )..start(nowMs: 0);
      expect(player.onVoiceLoadingChanged('s1', loading: true, nowMs: 0), isEmpty);

      final gateEffects = player.tick(1500);
      expect(gateEffects.whereType<EduPlayerStartWritingEffect>().single.durationMs, 0);
      expect(gateEffects.whereType<EduPlayerCueEffect>(), isEmpty);

      expect(player.tick(1520), isEmpty);
      expect(player.tick(1950), isEmpty);
      expect(player.onVoiceStarted('s1', nowMs: 2100), isEmpty);
      expect(
        player.onWordBoundaries(
          's1',
          const [
            EdgeWordBoundary(offsetMs: 0, durationMs: 300, text: '这里注意'),
            EdgeWordBoundary(offsetMs: 600, durationMs: 250, text: '负号'),
            EdgeWordBoundary(offsetMs: 850, durationMs: 250, text: '变化'),
          ],
          elapsedMs: 0,
          nowMs: 2100,
        ),
        isEmpty,
      );

      expect(player.tick(2579), isEmpty);
      final due = player.tick(2580);
      expect(due, hasLength(1));
      final cueEffect = due.single as EduPlayerCueEffect;
      expect(cueEffect.cue.id, 'c_late_tts');
      expect(cueEffect.triggerMs, 480);
      expect(cueEffect.matchedPhrase, isTrue);
      // Never re-emits after triggering once.
      expect(player.tick(2600).whereType<EduPlayerCueEffect>(), isEmpty);

      // 2. If TTS loading fails instead of starting, deferred cue flushes as silent fallback.
      final failPlayer = EduBoardPlayer(
        doc: doc,
        pace: EduBoardWritePace.upstream,
        gateMs: 1500,
        gapMs: 450,
        maxVoiceLoadWaitMs: 4500,
      )..start(nowMs: 0);
      failPlayer.onVoiceLoadingChanged('s1', loading: true, nowMs: 0);
      failPlayer.tick(1500);
      expect(failPlayer.tick(1520), isEmpty);
      final failEffects = failPlayer.onVoiceLoadingChanged('s1', loading: false, nowMs: 1800);
      expect(failEffects.whereType<EduPlayerCueEffect>().single.cue.id, 'c_late_tts');
      expect(failPlayer.tick(2250).whereType<EduPlayerAdvanceEffect>().single.toStepId, 's2');

      // 3. If TTS stays stuck loading past maxVoiceLoadWaitMs, deferred cue flushes on timeout.
      final timeoutPlayer = EduBoardPlayer(
        doc: doc,
        pace: EduBoardWritePace.upstream,
        gateMs: 1500,
        gapMs: 450,
        maxVoiceLoadWaitMs: 4500,
      )..start(nowMs: 0);
      timeoutPlayer.onVoiceLoadingChanged('s1', loading: true, nowMs: 0);
      timeoutPlayer.tick(1500);
      expect(timeoutPlayer.tick(4400), isEmpty);
      final timeoutEffects = timeoutPlayer.tick(4500);
      expect(timeoutEffects.whereType<EduPlayerCueEffect>().single.cue.id, 'c_late_tts');
      expect(timeoutPlayer.tick(4950).whereType<EduPlayerAdvanceEffect>().single.toStepId, 's2');
    });

    testWidgets('same-ID doc.copyWith refresh during pace hydration re-schedules lecture and never strands step 1', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const s1 = EduBoardStep(
        id: 's1',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '第一步',
        body: '这是一段同文档刷新场景的板书内容，用于验证不会永久停在隐藏态。',
      );
      const doc1 = EduBoardDoc(
        id: 'same-id-board',
        title: 'Same ID',
        columns: [EduBoardColumn(id: 'c1', title: 'Col', steps: [s1])],
        steps: [s1],
      );
      // Same id, same ledger key, same step id, same step count (distinct instance).
      final doc2 = doc1.copyWith();

      final gate = Completer<void>();
      final archive = EduBoardArchive(rootDir: () async => throw StateError('memory'));
      final docNotifier = ValueNotifier<EduBoardDoc>(doc1);
      addTearDown(docNotifier.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            eduBoardWritePaceProvider.overrideWith(() => _DelayedPaceController(gate, EduBoardWritePace.upstream)),
          ],
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            locale: const Locale('zh'),
            theme: buildLightTheme(),
            home: ValueListenableBuilder<EduBoardDoc>(
              valueListenable: docNotifier,
              builder: (_, doc, _) => EduBoardPage(doc: doc, archive: archive, autoStartLecture: true),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 120));
      Finder card(String id) => find.byWidgetPredicate((w) => w is EduBoardCard && w.step.id == id);
      expect(tester.widget<EduBoardCard>(card('s1')).writeProgress, 0.0);

      // Deliver same-ID copyWith refresh BEFORE pace hydration finishes.
      docNotifier.value = doc2;
      await tester.pump();
      expect(tester.widget<EduBoardCard>(card('s1')).writeProgress, 0.0);

      // Once pace hydration completes, lecture starts on doc2 with persisted upstream (0ms) pace.
      gate.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1550));
      await tester.pump(const Duration(milliseconds: 50));

      expect(tester.widget<EduBoardCard>(card('s1')).writeProgress, 1.0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    Future<_ControlledReadAloudController> mountDelayedBoard(
      WidgetTester tester,
      Completer<void> gate, {
      required bool autoStartLecture,
    }) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final read = _ControlledReadAloudController();
      final doc = parseEduBoard('''
        {"id":"handoff","title":"核对","reveal":"step","columns":[{"id":"c1","title":"步骤","steps":[
          {"id":"s1","kind":"derivation","title":"第一步","body":"先看等式，再核对负号。","cues":[
            {"kind":"circle","word":"等式"},
            {"kind":"circle","word":"负号"}
          ]},
          {"id":"s2","kind":"derivation","title":"第二步","body":"继续推导。"}
        ]}]}
      ''')!;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            eduBoardWritePaceProvider.overrideWith(() => _DelayedPaceController(gate, EduBoardWritePace.normal)),
            readAloudProvider.overrideWith(() => read),
          ],
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            locale: const Locale('zh'),
            theme: buildLightTheme(),
            home: EduBoardPage(
              doc: doc,
              archive: EduBoardArchive(rootDir: () async => throw StateError('memory')),
              autoStartLecture: autoStartLecture,
            ),
          ),
        ),
      );
      await tester.pump();
      return read;
    }

    for (final takeover in ['voice', 'pan', 'lasso']) {
      testWidgets('$takeover cancels a pending lecture before pace hydration', (tester) async {
        final gate = Completer<void>();
        final read = await mountDelayedBoard(tester, gate, autoStartLecture: true);
        final canvas = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
        final dock = tester.widget<EduBoardVoiceDock>(find.byType(EduBoardVoiceDock));
        expect(tester.widget<EduBoardCard>(find.byType(EduBoardCard)).writeProgress, 0);
        switch (takeover) {
          case 'voice':
            dock.onActiveChanged!(true);
            dock.onActiveChanged!(false);
          case 'pan':
            canvas.onUserMoved();
          case 'lasso':
            // The canvas now reports the final visible selection, including ink.
            canvas.onLassoCompleted!(const EduLassoSelection(
              lassoPolygon: [Offset(20, 20)],
              gesture: EduLassoGesture.tap,
              stepIds: ['s1'],
              inkStrokes: [],
            ));
        }
        dock.onPlaybackSpeedChanged!(1.25);
        gate.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(read.lastToggledId, isNull);
        expect(read.lastPrefetchedId, isNull);
        expect(tester.widget<EduBoardCard>(find.byType(EduBoardCard)).writeProgress, 1);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    testWidgets('standalone reading defers a later word even if an earlier cue matches', (tester) async {
      final read = await mountDelayedBoard(tester, Completer<void>()..complete(), autoStartLecture: false);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-board-clear-cues')));
      await tester.pump();
      await tester.tap(find.text('朗读').first);
      await tester.pump();
      final canvas = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
      Iterable<String?> words() => canvas.teacherCuesGetter!().map((entry) => entry.cue.word);
      const first = EdgeWordBoundary(offsetMs: 0, durationMs: 200, text: '等式');
      final partial = ReadAloudState(
        id: read.lastToggledId!,
        phase: ReadAloudPhase.playing,
        activeBoundaries: const [first],
      );
      read.emitState(partial);
      await tester.pump(const Duration(milliseconds: 500));
      expect(words(), ['等式']);
      final complete = partial.copyWith(
        elapsedMs: 500,
        activeBoundaries: const [
          first,
          EdgeWordBoundary(offsetMs: 750, durationMs: 300, text: '负号'),
        ],
        boundariesComplete: true,
      );
      read.emitState(complete);
      // A buffered clip can remain at 500 ms longer than the entire line.
      await tester.pump(const Duration(milliseconds: 1200));
      expect(words(), ['等式']);
      read.emitState(complete.copyWith(elapsedMs: 629));
      await tester.pump(const Duration(milliseconds: 129));
      expect(words(), ['等式']);
      read.emitState(complete.copyWith(elapsedMs: 630));
      await tester.pump(const Duration(milliseconds: 1));
      expect(words().first, '负号');
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('overview cancels a pending lecture advance without hiding the current card', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final study = _DelayedStudy();
      addTearDown(study.container.dispose);

      const s1 = EduBoardStep(
        id: 's1',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.problem,
        title: '题干',
        body: '求函数导数并写出切线方程。',
      );
      const s2 = EduBoardStep(
        id: 's2',
        columnIndex: 0,
        order: 1,
        kind: EduStepKind.hint,
        title: '提示',
        body: '先对多项式逐项求导。',
      );
      const doc = EduBoardDoc(
        id: 'ledger-cancel-board',
        title: 'Ledger Cancel',
        revealStepByStep: false,
        columns: [EduBoardColumn(id: 'c1', title: 'Col', steps: [s1, s2])],
        steps: [s1, s2],
      );
      final archive = EduBoardArchive(rootDir: () async => throw StateError('memory'));

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            locale: const Locale('zh'),
            theme: buildLightTheme(),
            home: EduBoardPage(doc: doc, archive: archive, study: study, autoStartLecture: true),
          ),
        ),
      );
      // Even reveal=all must wait until the lecture reaches the hint.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      Finder card(String id) => find.byWidgetPredicate((w) => w is EduBoardCard && w.step.id == id);
      expect(study.requests, isEmpty);
      expect(card('s2'), findsNothing);
      expect(tester.widget<EduBoardCard>(card('s1')).writeProgress, 0.0);
      for (var i = 0; i < 150 && study.requests.isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(study.requests, ['s2']);
      expect(card('s2'), findsNothing);

      // Cancel by tapping overview BEFORE study ledger authorization completes.
      await tester.tap(find.byTooltip('全览白板'));
      await tester.pump();

      // The previous step stays visible and the pending hint stays hidden.
      expect(tester.widget<EduBoardCard>(card('s1')).writeProgress, 1.0);

      // Completing the stale ledger write later must keep step 1 visible and not re-hold it.
      study.writes.single.complete(true);
      await tester.pump();
      expect(card('s2'), findsNothing);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.widget<EduBoardCard>(card('s1')).writeProgress, 1.0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    test('fast pace mid-write late voice start preserves word-aligned cue until delayed word boundary (R2a)', () {
      const cue = EduBoardCue(id: 'c_late_tts', kind: EduCueKind.circle, stepId: 's1', word: '负号');
      // ~14 chars at fast pace (18 chars/s) -> ~778ms write duration (fallback slot ~389ms < 600ms elapsed at 2100ms).
      const s1 = EduBoardStep(
        id: 's1',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '推导',
        body: '这里注意负号变化规律总结',
        say: '这里注意负号变化',
        cues: [cue],
      );
      const doc = EduBoardDoc(
        id: 'b-fast-late-voice',
        title: 'Fast Late Voice',
        columns: [EduBoardColumn(id: 'c1', title: 'Col', steps: [s1])],
        steps: [s1],
      );

      final player = EduBoardPlayer(
        doc: doc,
        pace: EduBoardWritePace.fast,
        gateMs: 1500,
        gapMs: 450,
        maxVoiceLoadWaitMs: 4500,
      )..start(nowMs: 0);
      expect(player.onVoiceLoadingChanged('s1', loading: true, nowMs: 0), isEmpty);

      final startWrite = player.tick(1500).whereType<EduPlayerStartWritingEffect>().single;
      expect(startWrite.durationMs, inInclusiveRange(700, 900));

      // 600ms of silent writing pass (past the ~389ms fallback slot) while TTS is still loading.
      expect(player.tick(2099), isEmpty);

      // Voice starts at 2100ms while writing is STILL mid-way (600ms / ~778ms):
      // clearing loading MUST NOT let _emitDueCues immediately consume c_late_tts before boundaries arrive!
      expect(player.onVoiceStarted('s1', nowMs: 2100), isEmpty);
      expect(
        player.onWordBoundaries(
          's1',
          const [
            EdgeWordBoundary(offsetMs: 0, durationMs: 300, text: '这里注意'),
            EdgeWordBoundary(offsetMs: 600, durationMs: 250, text: '负号'),
            EdgeWordBoundary(offsetMs: 850, durationMs: 250, text: '变化'),
          ],
          elapsedMs: 0,
          nowMs: 2100,
        ),
        isEmpty,
      );

      expect(player.tick(2579), isEmpty);
      final due = player.tick(2580);
      expect(due, hasLength(1));
      final cueEffect = due.single as EduPlayerCueEffect;
      expect(cueEffect.cue.id, 'c_late_tts');
      expect(cueEffect.triggerMs, 480);
      expect(cueEffect.matchedPhrase, isTrue);
      expect(player.tick(2700).whereType<EduPlayerCueEffect>(), isEmpty);
    });

    test('chunked Edge boundaries defer unmatched explicit keyword until second chunk and degrade on end/failure (R2b)', () {
      const cue = EduBoardCue(id: 'c_neg', kind: EduCueKind.circle, stepId: 's1', word: '负号');
      const s1 = EduBoardStep(
        id: 's1',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.derivation,
        title: '移项',
        body: '先把所有项移到左边，再看负号变化',
        say: '先把所有项移到左边，再看负号变化',
        cues: [cue],
      );
      const s2 = EduBoardStep(
        id: 's2',
        columnIndex: 0,
        order: 1,
        kind: EduStepKind.derivation,
        title: '下一步',
        body: '整理结果',
      );
      const doc = EduBoardDoc(
        id: 'b-chunked-boundaries',
        title: 'Chunked Boundaries',
        columns: [EduBoardColumn(id: 'c1', title: 'Col', steps: [s1, s2])],
        steps: [s1, s2],
      );

      const chunk1 = [
        EdgeWordBoundary(offsetMs: 0, durationMs: 500, text: '先把所有项'),
        EdgeWordBoundary(offsetMs: 500, durationMs: 500, text: '移到'),
        EdgeWordBoundary(offsetMs: 1000, durationMs: 500, text: '左边'),
      ];
      const chunk1And2 = [
        ...chunk1,
        EdgeWordBoundary(offsetMs: 1500, durationMs: 400, text: '再看'),
        EdgeWordBoundary(offsetMs: 1900, durationMs: 300, text: '负号'),
        EdgeWordBoundary(offsetMs: 2200, durationMs: 300, text: '变化'),
      ];

      // 1. Chunk 1 (1500ms) does not yet contain '负号'; chunk 2 arrives at 1200ms with offset 1900 (-120 -> 1780ms).
      final player = EduBoardPlayer(doc: doc, pace: EduBoardWritePace.fast, gapMs: 450)..start(nowMs: 0);
      expect(player.onVoiceStarted('s1', nowMs: 0).whereType<EduPlayerStartWritingEffect>(), hasLength(1));
      expect(player.onWordBoundaries('s1', chunk1, elapsedMs: 0, nowMs: 0), isEmpty);

      // Must NOT consume c_neg early via chunk-1 fallback estimate (even past 1199ms).
      expect(player.tick(600), isEmpty);
      expect(player.tick(1199), isEmpty);

      // Second chunk arrives at 1200ms with '负号' at 1900ms -> triggerMs = 1780ms.
      expect(player.onWordBoundaries('s1', chunk1And2, elapsedMs: 1200, nowMs: 1200), isEmpty);
      expect(player.tick(1779), isEmpty);
      final due = player.tick(1780);
      expect(due, hasLength(1));
      final matched = due.single as EduPlayerCueEffect;
      expect(matched.cue.id, 'c_neg');
      expect(matched.triggerMs, 1780);
      expect(matched.matchedPhrase, isTrue);
      expect(player.tick(2500).whereType<EduPlayerCueEffect>(), isEmpty);

      // 2. Degradation on natural voice end when keyword never matches any boundary chunk.
      final naturalFallback = EduBoardPlayer(doc: doc, pace: EduBoardWritePace.upstream, gapMs: 450)..start(nowMs: 0);
      naturalFallback.onVoiceStarted('s1', nowMs: 0);
      expect(naturalFallback.onWordBoundaries('s1', chunk1, elapsedMs: 0, nowMs: 0), isEmpty);
      expect(naturalFallback.tick(1200), isEmpty);
      final endFlush = naturalFallback.onVoiceEnded('s1', nowMs: 1500, natural: true);
      expect(endFlush.whereType<EduPlayerCueEffect>().single.cue.id, 'c_neg');
      expect(endFlush.whereType<EduPlayerCueEffect>().single.matchedPhrase, isFalse);
      expect(naturalFallback.tick(1950).whereType<EduPlayerAdvanceEffect>().single.toStepId, 's2');

      // 3. Degradation on voice failure (natural=false): flushes deferred cue without auto-advancing.
      final failFallback = EduBoardPlayer(doc: doc, pace: EduBoardWritePace.upstream, gapMs: 450)..start(nowMs: 0);
      failFallback.onVoiceStarted('s1', nowMs: 0);
      expect(failFallback.onWordBoundaries('s1', chunk1, elapsedMs: 0, nowMs: 0), isEmpty);
      expect(failFallback.tick(900), isEmpty);
      final failFlush = failFallback.onVoiceEnded('s1', nowMs: 1000, natural: false);
      expect(failFlush.whereType<EduPlayerCueEffect>().single.cue.id, 'c_neg');
      expect(failFlush.whereType<EduPlayerCueEffect>().single.matchedPhrase, isFalse);
      expect(failFallback.tick(3000), isEmpty);
      expect(failFallback.currentStepId, 's1');
    });

    testWidgets(
      'EduBoardPage reports empty boundaries on system TTS so dual word circles stagger along fast writing, while Edge keeps waiting (R2c)',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const c1 = EduBoardCue(
          id: 'c1',
          kind: EduCueKind.circle,
          stepId: 's1',
          target: EduCueTarget.formula,
          word: '斜率',
          note: '圈出斜率',
        );
        const c2 = EduBoardCue(
          id: 'c2',
          kind: EduCueKind.circle,
          stepId: 's1',
          target: EduCueTarget.formula,
          word: '切线',
          note: '圈出切线',
        );
        // 21 visible runes: 2 (title) + 12 (body) + 7 (formula) = 21 chars.
        // At fast pace (18 chars/s): 21 * 1000 / 18 = 1167ms -> 2 cues stagger at ~389ms & ~778ms.
        const s1 = EduBoardStep(
          id: 's1',
          columnIndex: 0,
          order: 0,
          kind: EduStepKind.derivation,
          title: '求导',
          body: '先求导数斜率再写切线方程',
          formula: 'y=2x-10',
          say: '先求导数斜率再写切线方程',
          cues: [c1, c2],
        );
        const doc = EduBoardDoc(
          id: 'page-r2c-board',
          title: 'R2c Page Dual Circle',
          columns: [EduBoardColumn(id: 'c1', title: 'Col', steps: [s1])],
          steps: [s1],
        );
        final archive = EduBoardArchive(rootDir: () async => throw StateError('memory'));

        // 1. Production ReadAloudController + CompanionVoiceSource.system (3000ms utterance, no word boundaries):
        // boundariesComplete == true triggers explicit empty-boundaries fallback so c1 and c2 fire separately
        // around ~583ms and ~1166ms during writing rather than colliding in a single end-of-speech frame at 3000ms.
        final fakeVoice = _FakeSystemCompanionVoice(speechDuration: const Duration(milliseconds: 3000));
        addTearDown(fakeVoice.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              eduBoardWritePaceProvider.overrideWith(() => _HydratedPaceController(EduBoardWritePace.fast)),
              speechVoiceSettingsProvider.overrideWith(
                () => _FixedVoiceSettingsController(const CompanionVoiceSettings(source: CompanionVoiceSource.system)),
              ),
              companionVoiceProvider.overrideWithValue(fakeVoice),
            ],
            child: MaterialApp(
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              locale: const Locale('zh'),
              theme: buildLightTheme(),
              home: EduBoardPage(doc: doc, archive: archive, autoStartLecture: true),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final container = ProviderScope.containerOf(tester.element(find.byType(EduBoardPage)));
        final readState = container.read(readAloudProvider);
        expect(readState.phase, ReadAloudPhase.playing);
        expect(readState.activeBoundaries, isEmpty);
        expect(readState.boundariesComplete, isTrue);

        List<String> activeCueIds() {
          final canvas = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
          return [for (final c in canvas.teacherCuesGetter!()) c.cue.id];
        }

        // Before first fallback slot (~389ms): neither circle cue active yet.
        await tester.pump(const Duration(milliseconds: 250));
        expect(activeCueIds(), isEmpty);

        // Past first slot (~389ms) and before second (~778ms): c1 is shown on screen ALONE.
        await tester.pump(const Duration(milliseconds: 250));
        expect(activeCueIds(), ['c1']);

        // Past second slot (~778ms) and still well before 3000ms speech end: c2 appears separately after c1 (not collided at 3000ms!).
        await tester.pump(const Duration(milliseconds: 350));
        expect(activeCueIds().first, 'c2');

        // Let 3000ms system utterance finish cleanly.
        await tester.pump(const Duration(milliseconds: 2150));
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        // 2. Edge TTS with incomplete chunks (boundariesComplete == false): page MUST NOT report empty
        // boundaries early, waiting until chunked boundaries arrive to fire c1 and c2 on the voice clock.
        final controlled = _ControlledReadAloudController();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              eduBoardWritePaceProvider.overrideWith(() => _HydratedPaceController(EduBoardWritePace.fast)),
              readAloudProvider.overrideWith(() => controlled),
            ],
            child: MaterialApp(
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              locale: const Locale('zh'),
              theme: buildLightTheme(),
              home: EduBoardPage(doc: doc, archive: archive, autoStartLecture: true),
            ),
          ),
        );
        await tester.pump();
        final readId = controlled.lastToggledId!;

        // Edge starts playing while chunk 1 boundaries haven't landed yet (boundariesComplete == false).
        controlled.emitState(
          ReadAloudState(
            id: readId,
            phase: ReadAloudPhase.playing,
            elapsedMs: 0,
            activeBoundaries: const [],
            boundariesComplete: false,
          ),
        );
        await tester.pump();
        // Past both writing fallback slots (~583ms and ~1166ms): neither explicit word cue fired early!
        await tester.pump(const Duration(milliseconds: 1200));
        expect(activeCueIds(), isEmpty);

        // Chunked boundaries arrive at 1200ms placing '斜率' at 1500ms (-120 -> 1380ms) and '切线' at 2100ms (-120 -> 1980ms).
        final timed = ReadAloudState(
          id: readId,
          phase: ReadAloudPhase.playing,
          elapsedMs: 1200,
          activeBoundaries: const [
            EdgeWordBoundary(offsetMs: 0, durationMs: 600, text: '先求导数'),
            EdgeWordBoundary(offsetMs: 1500, durationMs: 300, text: '斜率'),
            EdgeWordBoundary(offsetMs: 2100, durationMs: 300, text: '切线'),
          ],
          boundariesComplete: true,
        );
        controlled.emitState(timed);
        await tester.pump();
        expect(activeCueIds(), isEmpty);
        await tester.pump(const Duration(milliseconds: 250));
        expect(activeCueIds(), isEmpty);
        controlled.emitState(timed.copyWith(elapsedMs: 1450));
        await tester.pump();
        expect(activeCueIds(), ['c1']);

        await tester.pump(const Duration(milliseconds: 600));
        expect(activeCueIds(), ['c1']);
        controlled.emitState(timed.copyWith(elapsedMs: 2050));
        await tester.pump();
        expect(activeCueIds().first, 'c2');

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });
}
