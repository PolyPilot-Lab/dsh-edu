import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_layout.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/ui/board/edu_board_controllers.dart';
import 'package:dsh_app/ui/board/edu_board_minimap.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

EduBoardDoc _makeDoc({int stepCount = 12}) {
  final steps = [
    for (var i = 0; i < stepCount; i++)
      EduBoardStep(
        id: 's${i + 1}',
        columnIndex: i ~/ 4,
        order: i,
        kind: i == 0 ? EduStepKind.problem : EduStepKind.derivation,
        title: '步骤 ${i + 1}',
        body: '推导第 ${i + 1} 步内容，用来验证多卡片渲染隔离。',
        formula: 'f_${i + 1}(x) = x^${i + 1}',
      ),
  ];
  final columns = <EduBoardColumn>[];
  for (var c = 0; c < (stepCount + 3) ~/ 4; c++) {
    final start = c * 4;
    final end = (start + 4).clamp(0, stepCount);
    columns.add(
      EduBoardColumn(
        id: 'c${c + 1}',
        title: '第 ${c + 1} 列',
        steps: steps.sublist(start, end),
      ),
    );
  }
  return EduBoardDoc(
    id: 'perf-doc',
    title: '性能优化白板',
    revealStepByStep: false,
    columns: columns,
    steps: steps,
  );
}

Widget _appWrap(Widget child) => MaterialApp(
  theme: buildLightTheme(),
  home: Scaffold(body: Center(child: child)),
);

class _CountedCard extends StatelessWidget {
  const _CountedCard({
    super.key,
    required this.stepId,
    required this.buildCounts,
    this.progress = 1.0,
  });

  final String stepId;
  final Map<String, int> buildCounts;
  final double progress;

  @override
  Widget build(BuildContext context) {
    buildCounts[stepId] = (buildCounts[stepId] ?? 0) + 1;
    return SizedBox(
      width: 120,
      height: 40,
      child: Text('$stepId:${progress.toStringAsFixed(2)}'),
    );
  }
}

class _SpyCuePainter extends CustomPainter {
  _SpyCuePainter(this.notifier, this.onPaint) : super(repaint: notifier);

  final EduBoardCueOverlayNotifier notifier;
  final void Function(int cueCount, double? firstProgress) onPaint;

  @override
  void paint(Canvas canvas, Size size) {
    final list = notifier.visibleCues;
    onPaint(list.length, list.isEmpty ? null : list.first.progress);
  }

  @override
  bool shouldRepaint(_SpyCuePainter old) => old.notifier != notifier;
}

class _PerfHarness extends StatefulWidget {
  const _PerfHarness({
    required this.doc,
    required this.onReady,
    required this.cardBuildCounts,
    required this.onChromeBuild,
    required this.onCameraWrapperBuild,
    required this.onAutoPlayBarBuild,
    required this.onCuePaint,
  });

  final EduBoardDoc doc;
  final void Function(
    TickerProvider vsync,
    EduBoardCameraNotifier camera,
    EduBoardWritingNotifier writing,
    EduBoardCueOverlayNotifier cues,
    EduBoardAutoPlayNotifier autoPlay,
  ) onReady;
  final Map<String, int> cardBuildCounts;
  final VoidCallback onChromeBuild;
  final VoidCallback onCameraWrapperBuild;
  final VoidCallback onAutoPlayBarBuild;
  final void Function(int cueCount, double? firstProgress) onCuePaint;

  @override
  State<_PerfHarness> createState() => _PerfHarnessState();
}

class _PerfHarnessState extends State<_PerfHarness> with TickerProviderStateMixin {
  late final EduBoardCameraNotifier _camera = EduBoardCameraNotifier();
  late final EduBoardWritingNotifier _writing = EduBoardWritingNotifier(vsync: this);
  late final EduBoardCueOverlayNotifier _cues = EduBoardCueOverlayNotifier(vsync: this);
  late final EduBoardAutoPlayNotifier _autoPlay = EduBoardAutoPlayNotifier(vsync: this);

  @override
  void initState() {
    super.initState();
    widget.onReady(this, _camera, _writing, _cues, _autoPlay);
  }

  @override
  void dispose() {
    _camera.dispose();
    _writing.dispose();
    _cues.dispose();
    _autoPlay.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    widget.onChromeBuild();

    // Build step card subtree once so camera transforms pass it via `child` and never rebuild cards.
    final cardsLayer = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final step in widget.doc.steps)
          ValueListenableBuilder<double>(
            valueListenable: _writing.progressFor(step.id),
            builder: (context, progress, _) => _CountedCard(
              key: ValueKey('card-${step.id}'),
              stepId: step.id,
              buildCounts: widget.cardBuildCounts,
              progress: progress,
            ),
          ),
      ],
    );

    return Stack(
      children: [
        ValueListenableBuilder<EduBoardCamera>(
          valueListenable: _camera,
          child: cardsLayer,
          builder: (context, cam, child) {
            widget.onCameraWrapperBuild();
            return Transform.translate(
              offset: Offset(cam.x, cam.y),
              child: Transform.scale(
                scale: cam.zoom,
                alignment: Alignment.topLeft,
                child: child,
              ),
            );
          },
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _SpyCuePainter(_cues, widget.onCuePaint),
              ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 4,
          child: ListenableBuilder(
            listenable: _autoPlay,
            builder: (context, _) {
              widget.onAutoPlayBarBuild();
              return FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: _autoPlay.active ? _autoPlay.progress.clamp(0.0, 1.0) : 0.0,
                child: const ColoredBox(color: Colors.blue),
              );
            },
          ),
        ),
      ],
    );
  }
}

void main() {
  group('Decoupled EduBoard controllers — 0-rebuild isolation', () {
    testWidgets(
      'ticking writing, cue overlay, camera glide, and autoplay triggers 0 rebuilds on sibling step cards',
      (tester) async {
        final doc = _makeDoc(stepCount: 12);
        final cardBuilds = <String, int>{};
        var chromeBuilds = 0;
        var cameraWrapperBuilds = 0;
        var autoPlayBarBuilds = 0;
        var cuePaints = 0;
        double? lastCueProgress;

        late TickerProvider vsync;
        late EduBoardCameraNotifier cameraNotifier;
        late EduBoardWritingNotifier writingNotifier;
        late EduBoardCueOverlayNotifier cueNotifier;
        late EduBoardAutoPlayNotifier autoPlayNotifier;

        await tester.pumpWidget(
          _appWrap(
            _PerfHarness(
              doc: doc,
              cardBuildCounts: cardBuilds,
              onChromeBuild: () => chromeBuilds++,
              onCameraWrapperBuild: () => cameraWrapperBuilds++,
              onAutoPlayBarBuild: () => autoPlayBarBuilds++,
              onCuePaint: (count, progress) {
                cuePaints++;
                lastCueProgress = progress;
              },
              onReady: (v, cam, writing, cues, autoPlay) {
                vsync = v;
                cameraNotifier = cam;
                writingNotifier = writing;
                cueNotifier = cues;
                autoPlayNotifier = autoPlay;
              },
            ),
          ),
        );

        expect(chromeBuilds, 1);
        expect(cameraWrapperBuilds, 1);
        expect(autoPlayBarBuilds, 1);
        for (final step in doc.steps) {
          expect(cardBuilds[step.id], 1);
        }

        // 1. Tick EduBoardWritingNotifier on s1 for multiple frames -> ONLY s1 rebuilds!
        writingNotifier.startWriting('s1', durationMs: 600);
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(cardBuilds['s1']!, greaterThan(4));
        for (var i = 2; i <= 12; i++) {
          expect(cardBuilds['s$i'], 1, reason: 'Sibling card s$i must have 0 rebuilds during s1 writing');
        }
        expect(chromeBuilds, 1);
        expect(cameraWrapperBuilds, 1);
        expect(autoPlayBarBuilds, 1);

        // Finish writing cleanly.
        writingNotifier.finishNow();
        await tester.pump();
        expect(writingNotifier.progressOf('s1'), 1.0);
        expect(writingNotifier.isWriting, isFalse);
        final s1BuildsAfterWrite = cardBuilds['s1']!;

        // 2. Tick EduBoardCueOverlayNotifier -> ONLY the RepaintBoundary CustomPainter repaints (0 card/chrome rebuilds)!
        final cuePaintsBefore = cuePaints;
        cueNotifier.applyCues(
          const [
            EduBoardCue(id: 'c_circle', kind: EduCueKind.circle, stepId: 's2'),
          ],
          doc: doc,
        );
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 60));
        }
        expect(cuePaints, greaterThan(cuePaintsBefore + 3));
        expect(lastCueProgress, isNotNull);
        expect(lastCueProgress!, greaterThan(0.5));
        expect(chromeBuilds, 1);
        expect(cardBuilds['s1'], s1BuildsAfterWrite);
        for (var i = 2; i <= 12; i++) {
          expect(cardBuilds['s$i'], 1, reason: 'Card s$i must have 0 rebuilds during cue overlay ticks');
        }

        // 3. Tick EduBoardCameraNotifier.glideTo -> ONLY camera wrapper rebuilds (0 card/chrome rebuilds)!
        cameraNotifier.glideTo(const EduBoardCamera(x: -180, y: -90, zoom: 1.4), vsync);
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 40));
        }
        await tester.pump(const Duration(milliseconds: 100));
        expect(cameraWrapperBuilds, greaterThan(4));
        expect(cameraNotifier.value.x, closeTo(-180, 1e-3));
        expect(cameraNotifier.value.y, closeTo(-90, 1e-3));
        expect(cameraNotifier.value.zoom, closeTo(1.4, 1e-3));
        expect(chromeBuilds, 1);
        expect(cardBuilds['s1'], s1BuildsAfterWrite);
        for (var i = 2; i <= 12; i++) {
          expect(cardBuilds['s$i'], 1, reason: 'Card s$i must have 0 rebuilds during camera glide');
        }

        // 4. Tick EduBoardAutoPlayNotifier -> ONLY tiny autoplay bar rebuilds (0 card/chrome rebuilds)!
        var completedCount = 0;
        autoPlayNotifier.onStepComplete = () => completedCount++;
        autoPlayNotifier.startStep('s1', duration: const Duration(milliseconds: 300));
        await tester.pump();
        for (var i = 0; i < 7; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(autoPlayBarBuilds, greaterThan(4));
        expect(completedCount, 1);
        expect(chromeBuilds, 1);
        expect(cardBuilds['s1'], s1BuildsAfterWrite);
        for (var i = 2; i <= 12; i++) {
          expect(cardBuilds['s$i'], 1, reason: 'Card s$i must have 0 rebuilds during autoplay ticks');
        }
      },
    );

    testWidgets('EduBoardCameraNotifier deduplicates identical values, supports reducedMotion, and disposes mid-glide cleanly', (
      tester,
    ) async {
      late TickerProvider vsync;
      await tester.pumpWidget(_appWrap(_TickerHost(onReady: (v) => vsync = v)));

      final cam = EduBoardCameraNotifier(const EduBoardCamera(x: 10, y: 20, zoom: 1.0));
      addTearDown(cam.dispose);
      var notifications = 0;
      cam.addListener(() => notifications++);

      // Identical values should not notify listeners.
      cam.value = const EduBoardCamera(x: 10, y: 20, zoom: 1.0);
      expect(notifications, 0);

      // reducedMotion snaps immediately in 0 frames.
      cam.glideTo(const EduBoardCamera(x: 100, y: 50, zoom: 1.5), vsync, reducedMotion: true);
      expect(cam.value.x, 100);
      expect(cam.value.y, 50);
      expect(cam.value.zoom, 1.5);
      expect(cam.isGliding, isFalse);
      expect(notifications, 1);

      // Start a glide and dispose mid-flight: must leave zero active tickers.
      cam.glideTo(const EduBoardCamera(x: 300, y: 200, zoom: 2.0), vsync);
      expect(cam.isGliding, isTrue);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(cam.value.x, greaterThan(100));
      expect(cam.value.x, lessThan(300));

      cam.dispose();
      await tester.pump(const Duration(milliseconds: 400));
    });

    testWidgets('EduBoardWritingNotifier snaps previous step on switch and disposes cleanly mid-write', (tester) async {
      late TickerProvider vsync;
      await tester.pumpWidget(_appWrap(_TickerHost(onReady: (v) => vsync = v)));

      final doc = _makeDoc(stepCount: 3);
      final writing = EduBoardWritingNotifier(vsync: vsync);
      addTearDown(writing.dispose);
      final p1 = writing.progressFor('s1');
      final p2 = writing.progressFor('s2');
      final p3 = writing.progressFor('s3');

      var s3Notifies = 0;
      p3.addListener(() => s3Notifies++);

      writing.startWritingForStep(doc.steps[0], durationMs: 800);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(p1.value, inExclusiveRange(0.0, 1.0));
      expect(p2.value, 1.0);
      expect(s3Notifies, 0);

      // Switching to s2 immediately snaps s1 to 1.0.
      writing.startWriting('s2', durationMs: 800);
      expect(p1.value, 1.0);
      expect(p2.value, 0.0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(p2.value, inExclusiveRange(0.0, 1.0));
      expect(s3Notifies, 0);

      // Reduced motion snaps immediately.
      writing.startWriting('s3', reducedMotion: true);
      expect(p2.value, 1.0);
      expect(p3.value, 1.0);

      // Dispose mid-animation cleanly.
      writing.startWriting('s1', durationMs: 1000);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      writing.dispose();
      await tester.pump(const Duration(milliseconds: 500));
    });

    testWidgets(
      'EduBoardCueOverlayNotifier handles laser auto-removal, atPhrase scheduleTimedCue, clear, and zero-leak dispose',
      (tester) async {
        late TickerProvider vsync;
        await tester.pumpWidget(_appWrap(_TickerHost(onReady: (v) => vsync = v)));

        final doc = _makeDoc(stepCount: 4);
        final cues = EduBoardCueOverlayNotifier(vsync: vsync);
        addTearDown(cues.dispose);

        // Helper estimates delay proportionally to phrase position.
        final estDelay = EduBoardCueOverlayNotifier.estimatePhraseDelayMs(
          '先看原题条件，注意负号不要丢，最后化简结果。',
          '注意负号',
          4000,
        );
        expect(estDelay, inInclusiveRange(800, 2000));

        // 1. Laser cue auto-removes after draw (880ms) + hold (300ms) + fade (620ms) = 1800ms.
        cues.applyCues(
          const [
            EduBoardCue(id: 'laser-1', kind: EduCueKind.laser, stepId: 's1'),
            EduBoardCue(id: 'circle-1', kind: EduCueKind.circle, stepId: 's1'),
          ],
          doc: doc,
          staggerMs: 200,
        );
        expect(cues.length, 1);
        expect(cues.pendingScheduledCount, 1);

        // Halfway through laser draw: both present.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(cues.length, 2);
        expect(cues.cues.first.progress, inExclusiveRange(0.2, 0.9));

        // After laser completes (>1800ms): laser auto-removed, persistent circle remains at 1.0.
        await tester.pump(const Duration(milliseconds: 1450));
        await tester.pump();
        expect(cues.length, 1);
        expect(cues.cues.single.cue.id, 'circle-1');
        expect(cues.cues.single.progress, 1.0);
        expect(cues.cues.single.opacity, 1.0);

        // 2. scheduleTimedCue fires after delayMs and can be canceled early.
        var fired = false;
        cues.scheduleTimedCue(
          const EduBoardCue(id: 'timed-arrow', kind: EduCueKind.arrow, stepId: 's2', note: '注意负号'),
          300,
          doc: doc,
          onFired: () => fired = true,
        );
        final cancelMe = cues.scheduleTimedCue(
          const EduBoardCue(id: 'timed-canceled', kind: EduCueKind.underline, stepId: 's3'),
          300,
          doc: doc,
        );
        expect(cues.pendingScheduledCount, 2);
        cancelMe();
        expect(cues.pendingScheduledCount, 1);

        await tester.pump(const Duration(milliseconds: 200));
        expect(fired, isFalse);
        expect(cues.length, 1);

        await tester.pump(const Duration(milliseconds: 150));
        expect(fired, isTrue);
        expect(cues.pendingScheduledCount, 0);
        expect(cues.cues.any((c) => c.cue.id == 'timed-arrow'), isTrue);
        expect(cues.cues.any((c) => c.cue.id == 'timed-canceled'), isFalse);

        // 3. Reduced motion skips laser and snaps persistent cues immediately.
        cues.clear();
        expect(cues.isEmpty, isTrue);
        cues.applyCues(
          const [
            EduBoardCue(id: 'rm-laser', kind: EduCueKind.laser, stepId: 's1'),
            EduBoardCue(id: 'rm-circle', kind: EduCueKind.circle, stepId: 's2'),
          ],
          doc: doc,
          reducedMotion: true,
        );
        expect(cues.length, 1);
        expect(cues.cues.single.cue.id, 'rm-circle');
        expect(cues.cues.single.progress, 1.0);

        // 4. Disposing with running animations and pending scheduled timers leaves zero leaks.
        cues.applyCues(
          const [EduBoardCue(id: 'active-laser', kind: EduCueKind.laser, stepId: 's1')],
          doc: doc,
        );
        cues.scheduleTimedCue(
          const EduBoardCue(id: 'pending-cue', kind: EduCueKind.underline, stepId: 's3'),
          5000,
          doc: doc,
        );
        cues.dispose();
        await tester.pump(const Duration(milliseconds: 200));
      },
    );

    testWidgets('delayed cues only reveal and focus on activation, and switching documents purges all layers', (
      tester,
    ) async {
      late TickerProvider vsync;
      await tester.pumpWidget(_appWrap(_TickerHost(onReady: (v) => vsync = v)));
      final doc = _makeDoc(stepCount: 3);
      final cues = EduBoardCueOverlayNotifier(vsync: vsync);
      addTearDown(cues.dispose);
      final actions = <EduCueApplyResult>[];
      final now = cues.applyCues(
        const [
          EduBoardCue(id: 'a', kind: EduCueKind.circle, stepId: 's1'),
          EduBoardCue(id: 'b', kind: EduCueKind.underline, stepId: 's2'),
          EduBoardCue(id: 'c', kind: EduCueKind.focus, stepId: 's3'),
        ],
        doc: doc,
        staggerMs: 300,
        onDelayed: actions.add,
      );
      expect(now.revealSteps.map((step) => step.id), ['s1']);
      expect(now.focusStepId, 's1');
      expect(cues.pendingScheduledCount, 2);
      await tester.pump(const Duration(milliseconds: 299));
      expect(actions, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      expect(actions.single.focusStepId, 's2');
      expect(actions.single.revealSteps.single.id, 's2');

      cues.clear();
      expect(cues.cues, isEmpty);
      expect(cues.visibleCues, isNotEmpty);
      cues.applyCues(const [EduBoardCue(id: 'fresh', kind: EduCueKind.circle, stepId: 's1')]);
      cues.clear(immediate: true, notify: false);
      expect(cues.pendingScheduledCount, 0);
      expect(cues.cues, isEmpty);
      expect(cues.visibleCues, isEmpty);
      await tester.pump(const Duration(seconds: 1));
      expect(actions, hasLength(1));
      expect(cues.visibleCues, isEmpty);
    });

    testWidgets('clearing the board purges cached and fading cues even without a notification', (tester) async {
      late TickerProvider vsync;
      await tester.pumpWidget(_appWrap(_TickerHost(onReady: (v) => vsync = v)));
      final cues = EduBoardCueOverlayNotifier(vsync: vsync);
      addTearDown(cues.dispose);
      const cue = EduBoardCue(id: 'a', kind: EduCueKind.circle, stepId: 's1');
      cues.applyCues(const [cue]);
      cues.clear();
      expect(cues.cues, isEmpty);
      expect(cues.visibleCues, isNotEmpty);
      cues.clear(immediate: true, notify: false);
      expect(cues.visibleCues, isEmpty);
      cues.applyCues(const [cue]);
      cues.clear(immediate: true, notify: false);
      expect(cues.cues, isEmpty);
      expect(cues.visibleCues, isEmpty);
      await tester.pump(const Duration(seconds: 1));
      expect(cues.visibleCues, isEmpty);
    });

    testWidgets('EduBoardAutoPlayNotifier supports speech pause watchdog, completion breath, and clean dispose', (
      tester,
    ) async {
      late TickerProvider vsync;
      await tester.pumpWidget(_appWrap(_TickerHost(onReady: (v) => vsync = v)));

      var completions = 0;
      final autoPlay = EduBoardAutoPlayNotifier(
        vsync: vsync,
        onStepComplete: () => completions++,
      );
      addTearDown(autoPlay.dispose);

      autoPlay.startStep('s1', duration: const Duration(milliseconds: 1000));
      expect(autoPlay.active, isTrue);
      expect(autoPlay.currentStepId, 's1');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(autoPlay.progress, inExclusiveRange(0.1, 0.5));

      // Pause for real TTS speech with watchdog.
      autoPlay.pauseForSpeech(watchdogTimeout: const Duration(seconds: 30));
      final pausedProgress = autoPlay.progress;
      await tester.pump(const Duration(milliseconds: 400));
      expect(autoPlay.progress, pausedProgress);
      expect(completions, 0);

      // Speech finishes -> 600ms completion breath advances step.
      autoPlay.runCompletionBreath(duration: const Duration(milliseconds: 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(completions, 1);

      // Stop resets everything cleanly.
      autoPlay.stop();
      expect(autoPlay.active, isFalse);
      expect(autoPlay.progress, 0.0);
      expect(autoPlay.currentStepId, isNull);

      // Start with watchdog and dispose mid-flight -> zero pending timers or tickers.
      autoPlay.startStep('s2', duration: const Duration(milliseconds: 1000));
      autoPlay.pauseForSpeech(watchdogTimeout: const Duration(seconds: 45));
      autoPlay.dispose();
      await tester.pump();
    });
  });

  group('EduBoardMinimap repaint discipline & tap-to-jump', () {
    EduBoardLayout makeLayout() {
      final doc = _makeDoc(stepCount: 6);
      return EduBoardLayout.compute(
        doc,
        measuredHeights: const {},
        viewportBoardHeight: 600,
      );
    }

    CustomPainter minimapPainter(WidgetTester tester) {
      final customPaint = tester.widget<CustomPaint>(
        find.descendant(
          of: find.byType(EduBoardMinimap),
          matching: find.byType(CustomPaint),
        ),
      );
      return customPaint.painter!;
    }

    testWidgets('wraps CustomPaint in RepaintBoundary and shouldRepaint returns false when props unchanged', (
      tester,
    ) async {
      final layout = makeLayout();
      const viewport = Size(800, 600);
      const camA = EduBoardCamera(x: -20, y: -10, zoom: 1.0);

      await tester.pumpWidget(
        _appWrap(
          EduBoardMinimap(
            layout: layout,
            camera: camA,
            viewport: viewport,
            activeStepId: 's1',
            onTap: () {},
          ),
        ),
      );

      // Verify RepaintBoundary wraps CustomPaint directly inside EduBoardMinimap.
      final customPaintFinder = find.descendant(
        of: find.byType(EduBoardMinimap),
        matching: find.byType(CustomPaint),
      );
      expect(customPaintFinder, findsOneWidget);
      expect(
        find.ancestor(of: customPaintFinder, matching: find.byType(RepaintBoundary)),
        findsAtLeastNWidgets(1),
      );

      final painter1 = minimapPainter(tester);

      // Rebuild with identical props -> shouldRepaint MUST be false!
      await tester.pumpWidget(
        _appWrap(
          EduBoardMinimap(
            layout: layout,
            camera: const EduBoardCamera(x: -20, y: -10, zoom: 1.0),
            viewport: viewport,
            activeStepId: 's1',
            onTap: () {},
          ),
        ),
      );
      final painter2 = minimapPainter(tester);
      expect(painter2.shouldRepaint(painter1), isFalse);

      // Moving camera.x -> shouldRepaint MUST be true.
      await tester.pumpWidget(
        _appWrap(
          EduBoardMinimap(
            layout: layout,
            camera: const EduBoardCamera(x: -120, y: -10, zoom: 1.0),
            viewport: viewport,
            activeStepId: 's1',
            onTap: () {},
          ),
        ),
      );
      final painter3 = minimapPainter(tester);
      expect(painter3.shouldRepaint(painter2), isTrue);

      // Changing zoom -> shouldRepaint MUST be true.
      await tester.pumpWidget(
        _appWrap(
          EduBoardMinimap(
            layout: layout,
            camera: const EduBoardCamera(x: -120, y: -10, zoom: 1.5),
            viewport: viewport,
            activeStepId: 's1',
            onTap: () {},
          ),
        ),
      );
      final painter4 = minimapPainter(tester);
      expect(painter4.shouldRepaint(painter3), isTrue);

      // Changing activeStepId -> shouldRepaint MUST be true.
      await tester.pumpWidget(
        _appWrap(
          EduBoardMinimap(
            layout: layout,
            camera: const EduBoardCamera(x: -120, y: -10, zoom: 1.5),
            viewport: viewport,
            activeStepId: 's2',
            onTap: () {},
          ),
        ),
      );
      final painter5 = minimapPainter(tester);
      expect(painter5.shouldRepaint(painter4), isTrue);

      // Changing surface colors -> shouldRepaint MUST be true.
      await tester.pumpWidget(
        _appWrap(
          EduBoardMinimap(
            layout: layout,
            camera: const EduBoardCamera(x: -120, y: -10, zoom: 1.5),
            viewport: viewport,
            activeStepId: 's2',
            surface: EduBoardSurface.chalkboard,
            onTap: () {},
          ),
        ),
      );
      final painter6 = minimapPainter(tester);
      expect(painter6.shouldRepaint(painter5), isTrue);
    });

    testWidgets('cameraListenable repaints minimap directly with 0 parent rebuilds', (tester) async {
      final layout = makeLayout();
      const viewport = Size(800, 600);
      final camNotifier = EduBoardCameraNotifier(const EduBoardCamera(x: 0, y: 0, zoom: 1.0));
      addTearDown(camNotifier.dispose);

      var parentBuilds = 0;
      await tester.pumpWidget(
        _appWrap(
          Builder(
            builder: (context) {
              parentBuilds++;
              return EduBoardMinimap(
                layout: layout,
                camera: camNotifier.value,
                cameraListenable: camNotifier,
                viewport: viewport,
                activeStepId: 's1',
                onTap: () {},
              );
            },
          ),
        ),
      );
      expect(parentBuilds, 1);

      final renderPaint = tester.renderObject<RenderCustomPaint>(
        find.descendant(
          of: find.byType(EduBoardMinimap),
          matching: find.byType(CustomPaint),
        ),
      );
      expect(renderPaint.debugNeedsPaint, isFalse);

      // Mutate cameraListenable -> RenderCustomPaint immediately marked dirty for repaint!
      camNotifier.value = const EduBoardCamera(x: -240, y: -80, zoom: 0.75);
      expect(renderPaint.debugNeedsPaint, isTrue);

      await tester.pump();
      expect(renderPaint.debugNeedsPaint, isFalse);
      // Zero parent rebuilds occurred!
      expect(parentBuilds, 1);
    });

    testWidgets('supports backward-compatible onTap and tap-to-jump onWorldTap coordinate mapping', (tester) async {
      final layout = makeLayout();
      const viewport = Size(800, 600);
      const cam = EduBoardCamera(x: 0, y: 0, zoom: 1.0);

      // 1. Legacy onTap works when onWorldTap is omitted.
      var tapped = 0;
      await tester.pumpWidget(
        _appWrap(
          EduBoardMinimap(
            layout: layout,
            camera: cam,
            viewport: viewport,
            activeStepId: 's1',
            onTap: () => tapped++,
          ),
        ),
      );
      await tester.tap(find.byType(EduBoardMinimap));
      await tester.pump();
      expect(tapped, 1);

      // 2. When onWorldTap is provided, tapping center maps to world bounds center and does NOT invoke onTap.
      Offset? jumpedCenter;
      await tester.pumpWidget(
        _appWrap(
          EduBoardMinimap(
            layout: layout,
            camera: cam,
            viewport: viewport,
            activeStepId: 's1',
            onTap: () => tapped++,
            onWorldTap: (worldPos) => jumpedCenter = worldPos,
          ),
        ),
      );

      final minimapRect = tester.getRect(find.byType(EduBoardMinimap));
      await tester.tapAt(minimapRect.center);
      await tester.pump();

      final expectedWorld = layout.bounds.expandToInclude(cam.visibleWorldRect(viewport)).inflate(40);
      expect(tapped, 1, reason: 'onTap should not fire when onWorldTap handles the tap');
      expect(jumpedCenter, isNotNull);
      expect(jumpedCenter!.dx, closeTo(expectedWorld.center.dx, 2.0));
      expect(jumpedCenter!.dy, closeTo(expectedWorld.center.dy, 2.0));

      // Tapping right of center maps to a larger world X than tapping left of center.
      Offset? leftWorld;
      Offset? rightWorld;
      await tester.pumpWidget(
        _appWrap(
          EduBoardMinimap(
            layout: layout,
            camera: cam,
            viewport: viewport,
            activeStepId: 's1',
            onTap: () {},
            onWorldTap: (p) {
              if (leftWorld == null) {
                leftWorld = p;
              } else {
                rightWorld = p;
              }
            },
          ),
        ),
      );
      await tester.tapAt(Offset(minimapRect.left + 12, minimapRect.center.dy));
      await tester.pump();
      await tester.tapAt(Offset(minimapRect.right - 12, minimapRect.center.dy));
      await tester.pump();

      expect(leftWorld, isNotNull);
      expect(rightWorld, isNotNull);
      expect(rightWorld!.dx, greaterThan(leftWorld!.dx + 100));
    });
  });
}

class _TickerHost extends StatefulWidget {
  const _TickerHost({required this.onReady});

  final void Function(TickerProvider vsync) onReady;

  @override
  State<_TickerHost> createState() => _TickerHostState();
}

class _TickerHostState extends State<_TickerHost> with TickerProviderStateMixin {
  @override
  void initState() {
    super.initState();
    widget.onReady(this);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
