// Regression guards for MagicPad 13 / Android Skia OpenGL 120fps & zero-stall
// rendering optimizations:
// - Backend-agnostic !ui.ImageFilter.isShaderFilterSupported fast paths in
//   ProgressiveBlur, GlassSurface, and EduDeskGlass (mobile + desktop Skia)
// - PassiveMotionHandle registration and zero-idle-frame gating in GlowMotion,
//   AppBackdrop, EduDeskGlass, and edu_studio_tokens
// - Static BambooShadow corner sprite pre-baking (zero per-frame saveLayer/dstIn
//   and pixel-equivalent output)

import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/performance/refresh_rate.dart';
import 'package:dsh_app/state/edu_desk_theme.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/common/progressive_blur.dart';
import 'package:dsh_app/ui/edu/edu_desk_glass.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:dsh_app/ui/edu/edu_study_desk.dart';
import 'package:dsh_app/ui/theme/bamboo_shadow.dart';
import 'package:dsh_app/ui/theme/glow_motion.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Intercepts [Canvas.saveLayer] and [Canvas.drawImage] calls to verify static
/// [BambooShadow] paints emit zero offscreen saveLayer FBO passes.
class _CountingCanvas implements Canvas {
  _CountingCanvas(this._inner);

  final Canvas _inner;
  int saveLayerCount = 0;
  int drawImageCount = 0;

  @override
  void saveLayer(Rect? bounds, Paint paint) {
    saveLayerCount++;
    _inner.saveLayer(bounds, paint);
  }

  @override
  void drawImage(ui.Image image, Offset offset, Paint paint) {
    drawImageCount++;
    _inner.drawImage(image, offset, paint);
  }

  @override
  void save() => _inner.save();

  @override
  void restore() => _inner.restore();

  @override
  void translate(double dx, double dy) => _inner.translate(dx, dy);

  @override
  void scale(double sx, [double? sy]) => _inner.scale(sx, sy);

  @override
  dynamic noSuchMethod(Invocation invocation) => _inner.noSuchMethod(invocation);
}

/// Uncached reference implementation of static [BambooShadow.paint] (strength == 0)
/// for exact pixel-parity verification.
void _paintBambooReferenceStatic(Canvas canvas, Size size, ui.Image photo, Color light) {
  final scale = math.min(1.5, math.min(size.width / 1130, size.height / 745));
  final paint = Paint()
    ..filterQuality = FilterQuality.low
    ..colorFilter = ColorFilter.matrix(<double>[
      0,
      light.r * 0.94,
      0,
      0,
      0,
      0,
      light.g * 0.94,
      0,
      0,
      2,
      0,
      light.b * 0.94,
      0,
      0,
      6,
      0,
      0,
      0,
      1,
      0,
    ]);

  void corner(Offset origin, double factor, double opacity, double start) {
    final source = Rect.fromLTWH(start, 0, 478, 292);
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    canvas.scale(factor, -factor);
    final rect = Offset.zero & source.size;
    canvas.saveLayer(rect, Paint());
    canvas.drawImageRect(photo, source, rect, paint);
    final mask = Paint()..blendMode = BlendMode.dstIn;
    Color alpha(double value) => const Color(0xFFFFFFFF).withValues(alpha: value);
    mask.shader = ui.Gradient.radial(
      Offset.zero,
      175,
      [alpha(opacity * 0.24), alpha(opacity * 0.24), alpha(opacity * 0.24)],
      const [0, 0.48, 1],
    );
    canvas.drawRect(rect.inflate(2), mask);
    canvas.scale(rect.width, rect.height);
    mask.shader = ui.Gradient.radial(const Offset(0, 0.08), 0.92, [alpha(1), alpha(0.83), alpha(0)], const [0, 0.4, 1]);
    canvas.drawRect(const Rect.fromLTRB(-0.01, -0.01, 1.01, 1.01), mask);
    canvas.restore();
    canvas.restore();
  }

  corner(Offset(size.width, 0), -scale, 1, 0);
  corner(Offset(0, size.height), scale * 0.69, 0.65, 120);
}

ui.Image _syntheticBambooPhoto() {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, 640, 320));
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 640, 320),
    Paint()
      ..shader = ui.Gradient.linear(
        const Offset(0, 0),
        const Offset(640, 320),
        const [Color(0xFF203824), Color(0xFFC8E4C0), Color(0xFF446B48)],
        const [0, 0.5, 1],
      ),
  );
  for (var i = 0; i < 6; i++) {
    canvas.drawRect(
      Rect.fromLTWH(40.0 + i * 95, 10, 36, 260),
      Paint()..color = const Color(0xFF0C180E),
    );
  }
  final picture = recorder.endRecording();
  try {
    return picture.toImageSync(640, 320);
  } finally {
    picture.dispose();
  }
}

void main() {
  setUp(() {
    debugDesktop = false;
    BambooShadow.clearCache();
    BambooShadow.bakedCount = 0;
    RefreshRateService.instance.resetForTest();
    RefreshRateService.operatingSystem = Platform.operatingSystem;
  });

  tearDown(() {
    debugDesktop = false;
    BambooShadow.clearCache();
    RefreshRateService.instance.resetForTest();
    RefreshRateService.operatingSystem = Platform.operatingSystem;
  });

  group('Backend-agnostic Skia (!isShaderFilterSupported) fast paths', () {
    testWidgets('ProgressiveBlur uses soft veil with zero BackdropFilters on Android/mobile Skia across all directions', (
      tester,
    ) async {
      expect(ui.ImageFilter.isShaderFilterSupported, isFalse);
      debugDesktop = false;

      for (final direction in AxisDirection.values) {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildDarkTheme(),
            home: AppMotionScope(
              fluid: true,
              progressiveBlur: true,
              child: Scaffold(
                body: SizedBox(
                  width: 400,
                  height: 200,
                  child: ProgressiveBlur(
                    direction: direction,
                    height: 56,
                    maxSigma: 12,
                    occludedEdge: 8,
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            ),
          ),
        );
        expect(find.byType(BackdropFilter), findsNothing, reason: 'direction=$direction must emit 0 BackdropFilters');
        expect(
          find.descendant(of: find.byType(ProgressiveBlur), matching: find.byType(DecoratedBox)),
          findsOneWidget,
          reason: 'direction=$direction renders single-pass soft gradient veil',
        );
      }
    });

    testWidgets('GlassSurface uses shared unbounded blur capped at skiaMaxBlurSigma on Android/mobile Skia', (
      tester,
    ) async {
      expect(ui.ImageFilter.isShaderFilterSupported, isFalse);
      debugDesktop = false;

      GlassFinish? chromeA;
      GlassFinish? chromeB;
      GlassFinish? sheet;
      GlassFinish? cappedRef;
      const cappedStyle = GlassStyle(
        fill: Color(0xB3071820),
        fallbackFill: Color(0xFF112833),
        hairline: Color(0xFF29404A),
        rim: Color(0x14FFFFFF),
        blurSigma: GlassSurface.skiaMaxBlurSigma,
        saturation: 1.0,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: applyEduStudioTheme(buildDarkTheme(), variant: EduDeskTheme.neon),
          home: Scaffold(
            body: Builder(
              builder: (context) {
                const a = GlassSurface(tier: GlassTier.chrome, grouped: true, stadium: true);
                const b = GlassSurface(tier: GlassTier.chrome, grouped: true, circle: true);
                const s = GlassSurface(tier: GlassTier.sheet);
                const ref = GlassSurface(tier: GlassTier.chrome, style: cappedStyle, grouped: true);
                chromeA = a.resolveFinish(context);
                chromeB = b.resolveFinish(context);
                sheet = s.resolveFinish(context);
                cappedRef = ref.resolveFinish(context);
                return BackdropGroup(
                  child: const Column(
                    children: [
                      SizedBox(width: 160, height: 44, child: a),
                      SizedBox(width: 44, height: 44, child: b),
                      SizedBox(width: 240, height: 80, child: s),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();

      expect(chromeA?.filter?.filter, isNotNull, reason: 'unbounded ui.ImageFilter enables BackdropGroup sharing');
      expect(identical(chromeA!.filter, chromeB!.filter), isTrue);
      // Both chrome (sigma=16, sat=1.08) and sheet (sigma=20, sat=1.08) collapse to sigma=10, sat=1.0.
      expect(identical(chromeA!.filter, cappedRef!.filter), isTrue);
      expect(identical(sheet!.filter, cappedRef!.filter), isTrue);
      expect(tester.takeException(), isNull);
    });
  });

  group('Zero-idle-ticker dark desk & RefreshRateService PassiveMotionHandle', () {
    test('applyEduStudioTheme enables hover-ready animateGlow on non-classic dark variants while keeping classic off', () {
      final darkBase = buildDarkTheme();
      for (final variant in EduDeskTheme.values) {
        final theme = applyEduStudioTheme(darkBase, variant: variant);
        final style = theme.extension<DshThemeStyle>()!;
        expect(
          style.animateGlow,
          variant != EduDeskTheme.classic,
          reason: 'variant=${variant.name} enables hover-only glow tracking on non-classic dark themes',
        );
        if (variant == EduDeskTheme.classic) {
          expect(style.bambooLight, isNull);
        } else {
          expect(style.bambooLight, isNotNull, reason: 'variant=${variant.name} preserves dark bamboo aesthetics');
        }
      }
    });

    testWidgets('GlowMotion registers PassiveMotionHandle so ambient ticks never pin Android 120Hz', (tester) async {
      RefreshRateService.operatingSystem = 'android';
      final calls = <String>[];
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(RefreshRateService.channel, (call) async {
        calls.add('${call.method} ${(call.arguments as Map<Object?, Object?>).values.single}');
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(RefreshRateService.channel, null));

      final service = RefreshRateService.instance..start();
      final motion = GlowMotion(vsync: tester, seconds: 9, ambientDrift: true);
      addTearDown(motion.dispose);

      expect(service.passiveTickerCount, 0);
      motion.setActive(true);
      expect(motion.clock.isAnimating, isTrue);
      expect(service.passiveTickerCount, 1);

      var at = Duration.zero;
      for (var i = 0; i < 16; i++) {
        at += const Duration(milliseconds: 8);
        service.frameForTest(at, activeTickers: 1, pointerMoved: false);
      }
      await tester.pump();
      expect(calls, ['setRefreshRateMode auto']);

      motion.setActive(false);
      expect(motion.clock.isAnimating, isFalse);
      expect(service.passiveTickerCount, 0);
    });

    testWidgets('hover-only GlowMotion stays at 0 Hz idle, wakes on hover, and stops after exit', (tester) async {
      final service = RefreshRateService.instance;
      final motion = GlowMotion(vsync: tester, seconds: 9, ambientDrift: false);
      addTearDown(motion.dispose);
      motion.setActive(true);

      const size = Size(200, 100);
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox.fromSize(
              size: size,
              child: GlowMotion.track(motion, const SizedBox.expand()),
            ),
          ),
        ),
      );
      await tester.pump();

      // Idle: zero scheduled frames, stopped clock, zero passive tickers.
      expect(motion.isEnabled, isTrue);
      expect(motion.clock.isAnimating, isFalse);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(service.passiveTickerCount, 0);

      // Stylus / Magic-Pencil hover must NEVER wake GlowMotion or pin passive tickers.
      for (final kind in const [PointerDeviceKind.stylus, PointerDeviceKind.invertedStylus]) {
        final stylus = await tester.createGesture(kind: kind);
        await stylus.addPointer(location: Offset.zero);
        addTearDown(stylus.removePointer);
        await stylus.moveTo(tester.getCenter(find.byType(SizedBox).first));
        await tester.pump();
        expect(motion.clock.isAnimating, isFalse, reason: '$kind hover must not wake hover-only GlowMotion');
        expect(service.passiveTickerCount, 0, reason: '$kind hover must not register a ticker');
        expect(tester.binding.hasScheduledFrame, isFalse, reason: '$kind hover must schedule zero frames');
        await stylus.moveTo(Offset.zero);
        await tester.pump();
      }

      // Mouse hover wakes pointer-follow under PassiveMotionHandle.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byType(SizedBox).first));
      expect(motion.clock.isAnimating, isTrue);
      expect(service.passiveTickerCount, 1);
      // Frame 1 establishes Ticker start time; frame 2 advances 600ms.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(motion.follow(Offset.zero, size, 1).dx, closeTo(100, 3));

      // A full-window backdrop may never receive a mouse exit.
      for (var i = 0; i < 50; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(motion.clock.isAnimating, isFalse);
      expect(motion.proximity, 0);
      expect(service.passiveTickerCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);

      await mouse.moveBy(const Offset(20, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(motion.follow(Offset.zero, size, 1).dx, closeTo(120, 3));
      expect(service.passiveTickerCount, 1);

      // Moving outside decays weight to 0 and stops clock cleanly.
      await mouse.moveTo(Offset.zero);
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(motion.clock.isAnimating, isFalse);
      expect(motion.proximity, 0);
      expect(service.passiveTickerCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('EduDeskGlass on Android Skia renders 0 BackdropFilters and 0 idle frames while preserving hover', (
      tester,
    ) async {
      expect(ui.ImageFilter.isShaderFilterSupported, isFalse);
      debugDesktop = false;
      final service = RefreshRateService.instance;
      final theme = applyEduStudioTheme(buildDarkTheme(), variant: EduDeskTheme.neon);

      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: const Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                height: 180,
                child: EduDeskGlass(board: true, child: Text('Desk Card')),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Desk Card'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(service.passiveTickerCount, 0);

      // Mouse hover still activates smooth glow tracking and settles back to idle on exit.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byType(EduDeskGlass)));
      expect(service.passiveTickerCount, 1);
      await tester.pump(const Duration(milliseconds: 200));

      await mouse.moveTo(Offset.zero);
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(service.passiveTickerCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);

      // Disposing cleans up cleanly.
      await tester.pumpWidget(const SizedBox.shrink());
      expect(service.passiveTickerCount, 0);
    });

    testWidgets('AppBackdrop with applyEduStudioTheme stays 0Hz idle on Skia, ignores stylus hover, wakes on mouse hover, and respects TickerMode', (
      tester,
    ) async {
      debugDesktop = false;
      final service = RefreshRateService.instance;
      final theme = applyEduStudioTheme(buildDarkTheme(), variant: EduDeskTheme.neon);
      expect(theme.extension<DshThemeStyle>()!.animateGlow, isTrue);
      final ticking = ValueNotifier(true);
      addTearDown(ticking.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: ValueListenableBuilder<bool>(
            valueListenable: ticking,
            builder: (_, enabled, _) => TickerMode(
              enabled: enabled,
              child: const AppBackdrop(child: SizedBox.expand()),
            ),
          ),
        ),
      );
      await tester.pump();

      // Zero idle frames on Skia even though applyEduStudioTheme sets animateGlow: true.
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(service.passiveTickerCount, 0);

      // Stylus hover over dark desk must NOT wake AppBackdrop glow drift.
      final stylus = await tester.createGesture(kind: PointerDeviceKind.stylus);
      await stylus.addPointer(location: Offset.zero);
      addTearDown(stylus.removePointer);
      await stylus.moveTo(const Offset(200, 200));
      await tester.pump();
      expect(service.passiveTickerCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);

      // True mouse hover wakes under PassiveMotionHandle; disabling TickerMode immediately releases it.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(const Offset(200, 200));
      expect(service.passiveTickerCount, 1);

      ticking.value = false;
      await tester.pump();
      await tester.pump();
      expect(service.passiveTickerCount, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('dark EduStudyDesk inside AppBackdrop settles with zero idle tickers and zero BackdropFilters', (
      tester,
    ) async {
      debugDesktop = false;
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);

      final theme = applyEduStudioTheme(buildDarkTheme(), variant: EduDeskTheme.neon);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: AppBackdrop(
              child: EduStudyDesk(
                ledger: StudyLedger.empty,
                subjects: const [],
                now: DateTime(2026, 4, 12, 21, 0),
                onOpenBoard: () {},
                onStartBoardLecture: () {},
                onImportMaterial: () {},
              ),
            ),
          ),
        ),
      );

      // Must settle cleanly without timing out on infinite dark-desk glow tickers.
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(RefreshRateService.instance.passiveTickerCount, 0);
      expect(tester.takeException(), isNull);
    });
  });

  group('BambooShadow static corner sprite cache', () {
    test('pre-bakes once, emits zero saveLayer calls on static paints, and matches reference pixels', () async {
      final photo = _syntheticBambooPhoto();
      addTearDown(photo.dispose);
      const light = Color(0xFF80F3B5);
      const size = Size(400, 300);

      // First static paint bakes the 2 corner sprites once and draws via drawImage with 0 saveLayers.
      final rec1 = ui.PictureRecorder();
      final counter1 = _CountingCanvas(Canvas(rec1, Offset.zero & size));
      BambooShadow.paint(counter1, size, photo, light, null, null);
      final cachedPicture = rec1.endRecording();
      addTearDown(cachedPicture.dispose);

      expect(BambooShadow.bakedCount, 1);
      expect(BambooShadow.cachedEntryCount, 1);
      expect(counter1.saveLayerCount, 0);
      expect(counter1.drawImageCount, 2);

      // Subsequent paints at a different viewport size and veil region reuse the exact cache (0 bakes, 0 saveLayers).
      final rec2 = ui.PictureRecorder();
      final counter2 = _CountingCanvas(Canvas(rec2, const Rect.fromLTWH(0, 0, 1280, 800)));
      BambooShadow.paint(counter2, const Size(1280, 800), photo, light, null, const Rect.fromLTWH(0, 0, 1280, 96));
      rec2.endRecording().dispose();

      expect(BambooShadow.bakedCount, 1);
      expect(counter2.saveLayerCount, 0);
      expect(counter2.drawImageCount, 1, reason: 'top veil region overlaps top-right corner only');

      // Cloned Image handles (delivered by ImageStreamCompleter across stacked routes) must hit the same cache entry.
      final clonedPhoto = photo.clone();
      addTearDown(clonedPhoto.dispose);
      expect(identical(photo, clonedPhoto), isFalse);
      final recClone = ui.PictureRecorder();
      final counterClone = _CountingCanvas(Canvas(recClone, Offset.zero & size));
      BambooShadow.paint(counterClone, size, clonedPhoto, light, null, null);
      recClone.endRecording().dispose();

      expect(BambooShadow.bakedCount, 1, reason: 'cloned Image handles across routes must reuse baked sprites');
      expect(BambooShadow.cachedEntryCount, 1);
      expect(counterClone.saveLayerCount, 0);
      expect(counterClone.drawImageCount, 2);

      // Pixel equivalence against the uncached dual-radial dstIn reference implementation.
      final refRec = ui.PictureRecorder();
      final refCanvas = Canvas(refRec, Offset.zero & size);
      _paintBambooReferenceStatic(refCanvas, size, photo, light);
      final refPicture = refRec.endRecording();
      addTearDown(refPicture.dispose);

      final cachedImg = await cachedPicture.toImage(size.width.toInt(), size.height.toInt());
      final refImg = await refPicture.toImage(size.width.toInt(), size.height.toInt());
      addTearDown(() {
        cachedImg.dispose();
        refImg.dispose();
      });

      final cachedBytes = (await cachedImg.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
      final refBytes = (await refImg.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
      var maxDelta = 0;
      var nonZeroPixels = 0;
      for (var i = 0; i < cachedBytes.length; i += 4) {
        if (cachedBytes[i + 3] > 0) nonZeroPixels++;
        for (var c = 0; c < 4; c++) {
          final delta = (cachedBytes[i + c] - refBytes[i + c]).abs();
          if (delta > maxDelta) maxDelta = delta;
        }
      }
      expect(nonZeroPixels, greaterThan(1000), reason: 'bamboo shadow actually painted visible corner pixels');
      expect(maxDelta, lessThanOrEqualTo(1), reason: 'cached static bamboo sprites must match uncached math');

      // Eviction by a cloned handle disposes all matching entries cleanly.
      BambooShadow.evict(clonedPhoto);
      expect(BambooShadow.cachedEntryCount, 0);

      // LRU bound holds at most 4 entries and keeps recently-used lights cached.
      const lights = <Color>[
        Color(0xFF80F3B5),
        Color(0xFFA2D6FF),
        Color(0xFFC8F2A5),
        Color(0xFFE0C8FF),
        Color(0xFFFFD8A8),
      ];
      final bakesBefore = BambooShadow.bakedCount;
      for (var i = 0; i < 4; i++) {
        final rec = ui.PictureRecorder();
        BambooShadow.paint(Canvas(rec, Offset.zero & size), size, photo, lights[i], null, null);
        rec.endRecording().dispose();
      }
      expect(BambooShadow.cachedEntryCount, 4);
      expect(BambooShadow.bakedCount, bakesBefore + 4);

      // Touch lights[0] so lights[1] becomes least-recently-used.
      final touchRec = ui.PictureRecorder();
      BambooShadow.paint(Canvas(touchRec, Offset.zero & size), size, clonedPhoto, lights[0], null, null);
      touchRec.endRecording().dispose();
      expect(BambooShadow.bakedCount, bakesBefore + 4);

      // Adding a 5th light evicts lights[1], keeping lights[0] cached.
      final fifthRec = ui.PictureRecorder();
      BambooShadow.paint(Canvas(fifthRec, Offset.zero & size), size, photo, lights[4], null, null);
      fifthRec.endRecording().dispose();
      expect(BambooShadow.cachedEntryCount, 4);
      expect(BambooShadow.bakedCount, bakesBefore + 5);

      final revisitZero = ui.PictureRecorder();
      BambooShadow.paint(Canvas(revisitZero, Offset.zero & size), size, photo, lights[0], null, null);
      revisitZero.endRecording().dispose();
      expect(BambooShadow.bakedCount, bakesBefore + 5, reason: 'lights[0] remained MRU and must stay cached');
    });
  });
}
