import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dsh_app/edu/edu_focus_timer.dart';
import 'package:dsh_app/speech/edu_ambient_synth.dart';
import 'package:dsh_app/ui/edu/edu_focus_pill.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fonts.dart';

double _rms(Float64List samples) {
  if (samples.isEmpty) return 0.0;
  var sumSq = 0.0;
  for (var i = 0; i < samples.length; i++) {
    sumSq += samples[i] * samples[i];
  }
  return math.sqrt(sumSq / samples.length);
}

double _lag1Autocorrelation(Float64List samples) {
  if (samples.length < 2) return 0.0;
  var mean = 0.0;
  for (var i = 0; i < samples.length; i++) {
    mean += samples[i];
  }
  mean /= samples.length;

  var num = 0.0;
  var den = 0.0;
  for (var i = 0; i < samples.length - 1; i++) {
    final a = samples[i] - mean;
    final b = samples[i + 1] - mean;
    num += a * b;
    den += a * a;
  }
  if (den <= 1e-18) return 0.0;
  return num / den;
}

String _asciiAt(Uint8List bytes, int offset, int length) =>
    String.fromCharCodes(bytes.sublist(offset, offset + length));

Widget _buildStudioHarness({required Brightness brightness, required Widget child}) {
  final base = brightness == Brightness.dark ? ThemeData.dark(useMaterial3: true) : ThemeData.light(useMaterial3: true);
  final theme = withTestFonts(applyEduStudioTheme(base));
  return MaterialApp(
    theme: theme,
    home: Scaffold(body: SafeArea(child: child)),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('EduAmbientSynthesizer DSP & RIFF/WAVE PCM16', () {
    const synth = EduAmbientSynthesizer();

    test('produces valid standards-compliant RIFF/WAVE PCM16 headers and exact sizes', () {
      const sampleRate = 22050;
      const durationSec = 1.5;
      final expectedSamples = (sampleRate * durationSec).round();
      final expectedDataBytes = expectedSamples * 2;

      for (final preset in EduAmbientPreset.values) {
        final wav = synth.synthesizeWav(preset, sampleRate: sampleRate, durationSeconds: durationSec, seed: 42);
        final view = ByteData.sublistView(wav);

        expect(wav.length, 44 + expectedDataBytes, reason: 'Exact WAV size for ${preset.name}');
        expect(_asciiAt(wav, 0, 4), 'RIFF');
        expect(view.getUint32(4, Endian.little), 36 + expectedDataBytes);
        expect(_asciiAt(wav, 8, 4), 'WAVE');
        expect(_asciiAt(wav, 12, 4), 'fmt ');
        expect(view.getUint32(16, Endian.little), 16); // PCM subchunk size
        expect(view.getUint16(20, Endian.little), 1); // Linear PCM
        expect(view.getUint16(22, Endian.little), 1); // Mono
        expect(view.getUint32(24, Endian.little), sampleRate);
        expect(view.getUint32(28, Endian.little), sampleRate * 2); // byteRate
        expect(view.getUint16(32, Endian.little), 2); // blockAlign
        expect(view.getUint16(34, Endian.little), 16); // bitsPerSample
        expect(_asciiAt(wav, 36, 4), 'data');
        expect(view.getUint32(40, Endian.little), expectedDataBytes);
      }
    });

    test('zero clipping, non-silent RMS for audible presets, exact silence for off', () {
      final silent = synth.generateSamples(EduAmbientPreset.off, durationSeconds: 1.0);
      expect(_rms(silent), 0.0);
      for (final s in silent) {
        expect(s, 0.0);
      }

      for (final preset in [EduAmbientPreset.brownNoise, EduAmbientPreset.softRain, EduAmbientPreset.libraryHum]) {
        final samples = synth.generateSamples(preset, durationSeconds: 2.0, seed: 2026);
        var maxAbs = 0.0;
        for (var i = 0; i < samples.length; i++) {
          final v = samples[i];
          expect(v.isFinite, isTrue);
          expect(v.abs(), lessThanOrEqualTo(1.0), reason: '${preset.name} must not clip');
          if (v.abs() > maxAbs) maxAbs = v.abs();
        }
        final rms = _rms(samples);
        expect(rms, greaterThan(0.05), reason: '${preset.name} must have audible non-silent energy');
        expect(rms, lessThan(0.65), reason: '${preset.name} should stay comfortable and non-harsh');
        expect(maxAbs, greaterThan(0.50));
        expect(maxAbs, lessThanOrEqualTo(0.95));
      }
    });

    test('encodeWavPcm16 peak-normalizes out-of-range inputs cleanly without clipping', () {
      final hot = Float64List.fromList([0.0, 2.5, -4.0, 1.25, -0.5]);
      final wav = synth.encodeWavPcm16(hot, sampleRate: 16000, targetPeak: 0.90);
      final view = ByteData.sublistView(wav);
      expect(wav.length, 44 + hot.length * 2);

      final decoded = [for (var i = 0; i < hot.length; i++) view.getInt16(44 + i * 2, Endian.little)];
      // Peak (-4.0) maps cleanly to -0.90 * 32767 = -29490, preserving linear ratios without clipping.
      expect(decoded[0], 0);
      expect(decoded[2].abs(), closeTo((0.90 * 32767).round(), 2));
      expect(decoded[1], closeTo((0.90 * (2.5 / 4.0) * 32767).round(), 2));
      for (final s in decoded) {
        expect(s.abs(), lessThanOrEqualTo(32767));
      }
    });

    test('brownNoise exhibits strictly higher low-frequency autocorrelation than raw white noise', () {
      const length = 22050 * 2;
      final brown = synth.generateSamples(
        EduAmbientPreset.brownNoise,
        sampleRate: 22050,
        durationSeconds: 2.0,
        seed: 777,
      );
      final rain = synth.generateSamples(EduAmbientPreset.softRain, sampleRate: 22050, durationSeconds: 2.0, seed: 777);
      final library = synth.generateSamples(
        EduAmbientPreset.libraryHum,
        sampleRate: 22050,
        durationSeconds: 2.0,
        seed: 777,
      );

      final rng = math.Random(777);
      final white = Float64List(length);
      for (var i = 0; i < length; i++) {
        white[i] = rng.nextDouble() * 2.0 - 1.0;
      }

      final brownR1 = _lag1Autocorrelation(brown);
      final rainR1 = _lag1Autocorrelation(rain);
      final libraryR1 = _lag1Autocorrelation(library);
      final whiteR1 = _lag1Autocorrelation(white);

      expect(whiteR1.abs(), lessThan(0.05));
      expect(brownR1, greaterThan(0.95), reason: 'Leaky-integrated low-passed brown noise must be strongly correlated');
      expect(brownR1, greaterThan(whiteR1 + 0.85));
      expect(rainR1, greaterThan(0.75), reason: 'Filtered soft rain should be smooth, not raw white noise');
      expect(libraryR1, greaterThan(0.85), reason: 'Warm library hum should be smoothly correlated');
    });

    test('seamless loop boundary continuity keeps |last - first| < 0.05 across presets and seeds', () {
      for (final preset in [EduAmbientPreset.brownNoise, EduAmbientPreset.softRain, EduAmbientPreset.libraryHum]) {
        for (final seed in [11, 42, 1024, 987654, 202605]) {
          final samples = synth.generateSamples(
            preset,
            sampleRate: 22050,
            durationSeconds: 2.0,
            seed: seed,
            crossfadeMs: 120,
          );
          final jump = (samples.last - samples.first).abs();
          expect(
            jump,
            lessThan(0.05),
            reason: 'Loop click detected for ${preset.name} (seed=$seed): |last-first|=$jump',
          );
        }
      }
    });

    test('deterministic output for identical seed and distinct output for different seeds', () {
      final a = synth.synthesizeWav(EduAmbientPreset.softRain, durationSeconds: 1.0, seed: 314159);
      final b = synth.synthesizeWav(EduAmbientPreset.softRain, durationSeconds: 1.0, seed: 314159);
      final c = synth.synthesizeWav(EduAmbientPreset.softRain, durationSeconds: 1.0, seed: 271828);

      expect(a, equals(b));
      expect(a, isNot(equals(c)));
    });
  });

  group('EduAmbientDuckController (-12 dB voice ducking)', () {
    test('computes -12 dB (0.25x) ducked gain and smooth cosine ramp interpolation', () {
      final duck = EduAmbientDuckController(baseVolume: 0.8);
      expect(duck.effectiveGain, closeTo(0.8, 1e-9));
      expect(duck.isDucked, isFalse);

      duck.setTeacherVoiceActive(true);
      expect(duck.isDucked, isTrue);
      expect(duck.effectiveGain, closeTo(0.2, 1e-9)); // 0.8 * 0.25
      final dbDrop = 20.0 * (math.log(duck.effectiveGain / duck.baseVolume) / math.ln10);
      expect(dbDrop, closeTo(-12.04, 0.1));

      // Smooth cosine interpolation from 0.8 -> 0.2.
      expect(duck.gainAt(-0.5), closeTo(0.8, 1e-9));
      expect(duck.gainAt(0.0), closeTo(0.8, 1e-9));
      expect(duck.gainAt(0.25), greaterThan(0.5));
      expect(duck.gainAt(0.25), lessThan(0.8));
      expect(duck.gainAt(0.5), closeTo(0.5, 1e-9));
      expect(duck.gainAt(0.75), greaterThan(0.2));
      expect(duck.gainAt(0.75), lessThan(0.5));
      expect(duck.gainAt(1.0), closeTo(0.2, 1e-9));
      expect(duck.gainAt(2.0), closeTo(0.2, 1e-9));

      // Disabling auto-duck restores base volume even while teacher speaks.
      duck.setAutoDuckEnabled(false);
      expect(duck.isDucked, isFalse);
      expect(duck.effectiveGain, closeTo(0.8, 1e-9));

      // In-place ramp applies smooth gain across PCM block.
      final block = Float64List.fromList([1.0, 1.0, 1.0, 1.0, 1.0]);
      duck.applyGainRamp(block, startGain: 0.8, endGain: 0.2);
      expect(block.first, closeTo(0.8, 1e-9));
      expect(block[2], closeTo(0.5, 1e-9));
      expect(block.last, closeTo(0.2, 1e-9));
    });
  });

  group('EduFocusTimerController lifecycle, analytics & persistence', () {
    test('start, tick, pause, resume, auto-transition to break, and completion lifecycle', () async {
      var now = DateTime(2026, 5, 10, 9, 0);
      final persistence = InMemoryEduFocusPersistence();
      final controller = EduFocusTimerController(
        clock: () => now,
        persistence: persistence,
        autoStartTicker: false,
        activeSubject: '高等数学',
      );
      addTearDown(controller.dispose);

      expect(controller.phase, EduFocusPhase.idle);
      expect(controller.formattedRemaining, '25:00');
      expect(controller.isRunning, isFalse);

      controller.start();
      expect(controller.phase, EduFocusPhase.focusing);
      expect(controller.isRunning, isTrue);

      // Tick 5 minutes forward.
      now = now.add(const Duration(minutes: 5));
      controller.tick(seconds: 300);
      expect(controller.remainingSeconds, 1200);
      expect(controller.formattedRemaining, '20:00');
      expect(controller.progress, closeTo(0.2, 1e-6));

      // Pause ignores ticks and persists state.
      await controller.flushPersistence();
      final writesBeforePause = persistence.writeCount;
      controller.pause();
      await controller.flushPersistence();
      expect(controller.isPaused, isTrue);
      expect(controller.isRunning, isFalse);
      expect(persistence.writeCount, greaterThan(writesBeforePause));

      controller.tick(seconds: 600);
      expect(controller.remainingSeconds, 1200);

      // Resume continues countdown and auto-transitions to 5-min short break at 0.
      controller.resume();
      expect(controller.isPaused, isFalse);
      expect(controller.isRunning, isTrue);

      now = now.add(const Duration(minutes: 20));
      controller.tick(seconds: 1200);
      expect(controller.phase, EduFocusPhase.shortBreak);
      expect(controller.remainingSeconds, 300);
      expect(controller.formattedRemaining, '05:00');
      expect(controller.history, hasLength(1));
      expect(controller.history.single.completed, isTrue);
      expect(controller.history.single.durationSeconds, 1500);
      expect(controller.history.single.subject, '高等数学');

      // Finish short break -> completed phase.
      now = now.add(const Duration(minutes: 5));
      controller.tick(seconds: 300);
      expect(controller.phase, EduFocusPhase.completed);
      expect(controller.remainingSeconds, 0);
      expect(controller.isRunning, isFalse);
    });

    test('presets (25m / 50m / 90m / custom), skipToBreak, manual complete, and reset', () {
      var now = DateTime(2026, 5, 10, 14, 0);
      final controller = EduFocusTimerController(clock: () => now, autoStartTicker: false, autoStartBreak: false);
      addTearDown(controller.dispose);

      controller.selectPreset(EduFocusPreset.deepWork50);
      expect(controller.formattedRemaining, '50:00');
      expect(controller.currentBreakMinutes, 10);

      controller.selectPreset(EduFocusPreset.examSprint90);
      expect(controller.formattedRemaining, '90:00');
      expect(controller.currentBreakMinutes, 15);

      controller.setCustomFocusMinutes(40);
      expect(controller.preset, EduFocusPreset.custom);
      expect(controller.formattedRemaining, '40:00');
      expect(controller.currentBreakMinutes, 8);

      // Start and skip to break.
      controller.start(subject: '线性代数');
      controller.tick(seconds: 120);
      controller.skipToBreak();
      expect(controller.phase, EduFocusPhase.shortBreak);
      expect(controller.formattedRemaining, '08:00');
      expect(controller.history, isEmpty);

      // Reset restores focus preset.
      controller.reset();
      expect(controller.phase, EduFocusPhase.idle);
      expect(controller.formattedRemaining, '40:00');

      // Manual complete records focused elapsed time.
      controller.start();
      now = now.add(const Duration(minutes: 15));
      controller.tick(seconds: 900);
      controller.complete();
      expect(controller.phase, EduFocusPhase.completed);
      expect(controller.history, hasLength(1));
      expect(controller.history.single.durationSeconds, 900);
      expect(controller.history.single.subject, '线性代数');
    });

    test('manual completion counts elapsed focus only, including after a pause', () {
      var now = DateTime(2026, 5, 10, 14);
      final controller = EduFocusTimerController(clock: () => now, autoStartTicker: false, autoStartBreak: false);
      addTearDown(controller.dispose);
      controller.start();
      controller.complete();
      expect(controller.history, isEmpty);
      expect(controller.phase, EduFocusPhase.completed);

      controller.reset();
      controller.start();
      now = now.add(const Duration(seconds: 1));
      controller.tick();
      controller.pause();
      now = now.add(const Duration(minutes: 3));
      controller.complete();
      expect(controller.history.single.durationSeconds, 1);
    });

    test('computes daily focused minutes, subject breakdown, and multi-day streaks accurately', () {
      final today = DateTime(2026, 5, 12, 18, 0);
      final records = [
        EduFocusSessionRecord(
          id: 'r1',
          startedAt: DateTime(2026, 5, 10, 10, 0),
          endedAt: DateTime(2026, 5, 10, 10, 25),
          durationSeconds: 1500,
          plannedMinutes: 25,
          subject: '高数',
          preset: EduFocusPreset.pomodoro25,
          completed: true,
        ),
        EduFocusSessionRecord(
          id: 'r2',
          startedAt: DateTime(2026, 5, 11, 14, 0),
          endedAt: DateTime(2026, 5, 11, 14, 50),
          durationSeconds: 3000,
          plannedMinutes: 50,
          subject: '线性代数',
          preset: EduFocusPreset.deepWork50,
          completed: true,
        ),
        EduFocusSessionRecord(
          id: 'r3',
          startedAt: DateTime(2026, 5, 12, 9, 0),
          endedAt: DateTime(2026, 5, 12, 9, 25),
          durationSeconds: 1500,
          plannedMinutes: 25,
          subject: '高数',
          preset: EduFocusPreset.pomodoro25,
          completed: true,
        ),
        EduFocusSessionRecord(
          id: 'r4',
          startedAt: DateTime(2026, 5, 12, 16, 0),
          endedAt: DateTime(2026, 5, 12, 16, 50),
          durationSeconds: 3000,
          plannedMinutes: 50,
          subject: '概率论',
          preset: EduFocusPreset.deepWork50,
          completed: true,
        ),
      ];

      final stats = EduFocusStats.fromRecords(records, now: today);
      expect(stats.todayFocusedMinutes, 75);
      expect(stats.todayCompletedSessions, 2);
      expect(stats.totalFocusedMinutes, 150);
      expect(stats.totalCompletedSessions, 4);
      expect(stats.streakDays, 3);
      expect(stats.subjectMinutes, {'高数': 50, '线性代数': 50, '概率论': 50});

      // Next morning before today's first session preserves active streak from yesterday.
      final nextMorning = DateTime(2026, 5, 13, 8, 30);
      final morningStats = EduFocusStats.fromRecords(records, now: nextMorning);
      expect(morningStats.todayFocusedMinutes, 0);
      expect(morningStats.streakDays, 3);

      // Skipping a full day resets streak to 0.
      final afterGap = DateTime(2026, 5, 14, 10, 0);
      final gapStats = EduFocusStats.fromRecords(records, now: afterGap);
      expect(gapStats.streakDays, 0);
    });

    test('JSON round-trip and SharedPreferences persistence restore timer, ambient, and history', () async {
      final now = DateTime(2026, 5, 12, 20, 0);
      const prefsStore = SharedPreferencesEduFocusPersistence();
      final source = EduFocusTimerController(clock: () => now, persistence: prefsStore, autoStartTicker: false);
      addTearDown(source.dispose);

      source.selectPreset(EduFocusPreset.deepWork50);
      source.setActiveSubject('物理电磁学');
      source.setAmbientPreset(EduAmbientPreset.softRain);
      source.setAmbientVolume(0.64);
      source.setAutoDuckOnTeacherVoice(true);
      source.setTeacherVoiceActive(true);
      expect(source.isAmbientDucked, isTrue);
      expect(source.effectiveAmbientGain, closeTo(0.16, 1e-6));

      final wav = source.synthesizeCurrentAmbientWav(durationSeconds: 0.5, seed: 99);
      expect(wav, isNotNull);
      expect(_asciiAt(wav!, 0, 4), 'RIFF');

      source.start();
      source.tick(seconds: 600);
      source.pause();
      await source.flushPersistence();

      final restored = EduFocusTimerController(clock: () => now, persistence: prefsStore, autoStartTicker: false);
      addTearDown(restored.dispose);
      await restored.restore();

      expect(restored.preset, EduFocusPreset.deepWork50);
      expect(restored.phase, EduFocusPhase.focusing);
      expect(restored.isPaused, isTrue);
      expect(restored.remainingSeconds, 2400);
      expect(restored.activeSubject, '物理电磁学');
      expect(restored.ambientPreset, EduAmbientPreset.softRain);
      expect(restored.ambientVolume, closeTo(0.64, 1e-6));
      expect(restored.autoDuckOnTeacherVoice, isTrue);

      // Direct JSON round-trip preserves completed session history too.
      source.complete();
      final jsonText = source.toJsonString();
      final fromString = EduFocusTimerController(clock: () => now, autoStartTicker: false);
      addTearDown(fromString.dispose);
      fromString.restoreFromJsonString(jsonText);
      expect(fromString.phase, EduFocusPhase.completed);
      expect(fromString.history, hasLength(1));
      expect(fromString.history.single.subject, '物理电磁学');
      expect(fromString.history.single.durationSeconds, 600);
    });
  });

  group('EduFocusPill & EduFocusControlSheet widgets', () {
    testWidgets('EduFocusPill shows countdown, sound indicator, and opens control sheet on tap', (tester) async {
      final controller = EduFocusTimerController(clock: () => DateTime(2026, 5, 12, 10, 0), autoStartTicker: false);
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _buildStudioHarness(
          brightness: Brightness.light,
          child: Center(child: EduFocusPill(controller: controller)),
        ),
      );

      expect(find.byKey(EduFocusKeys.pill), findsOneWidget);
      expect(find.text('25:00'), findsOneWidget);
      expect(find.byIcon(AppIcons.readAloud), findsNothing);

      // Enabling ambient audio reveals sound wave icon on the header pill.
      controller.setAmbientPreset(EduAmbientPreset.brownNoise);
      await tester.pumpAndSettle();
      expect(find.byIcon(AppIcons.readAloud), findsOneWidget);

      // Tapping pill opens the control sheet.
      await tester.tap(find.byKey(EduFocusKeys.pill));
      await tester.pumpAndSettle();
      expect(find.byKey(EduFocusKeys.sheet), findsOneWidget);
      expect(find.text('深度专注 · 伴读声景'), findsOneWidget);
      expect(find.text('老师讲课时自动压低背景音 (-12dB)'), findsOneWidget);
    });

    testWidgets('EduFocusControlSheet controls presets, start/pause/reset, ambient, and ducking badge', (tester) async {
      var now = DateTime(2026, 5, 12, 11, 0);
      final controller = EduFocusTimerController(clock: () => now, autoStartTicker: false);
      addTearDown(controller.dispose);

      await tester.binding.setSurfaceSize(const Size(768, 1024));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _buildStudioHarness(
          brightness: Brightness.light,
          child: EduFocusControlSheet(controller: controller),
        ),
      );

      expect(find.byKey(EduFocusKeys.dial), findsOneWidget);
      expect(find.text('25:00'), findsOneWidget);

      // Switch to 50m preset.
      await tester.tap(find.byKey(EduFocusKeys.presetChip(EduFocusPreset.deepWork50)));
      await tester.pumpAndSettle();
      expect(controller.preset, EduFocusPreset.deepWork50);
      expect(find.text('50:00'), findsOneWidget);

      // Switch to custom preset and bump minutes.
      await tester.tap(find.byKey(EduFocusKeys.presetChip(EduFocusPreset.custom)));
      await tester.pumpAndSettle();
      expect(find.text('35:00'), findsOneWidget);
      await tester.tap(find.byKey(EduFocusKeys.customPlus));
      await tester.pumpAndSettle();
      expect(controller.customFocusMinutes, 40);
      expect(find.text('40:00'), findsOneWidget);

      // Start -> Pause -> Reset.
      await tester.tap(find.byKey(EduFocusKeys.primaryAction));
      await tester.pumpAndSettle();
      expect(controller.phase, EduFocusPhase.focusing);
      expect(find.text('暂停'), findsOneWidget);
      expect(find.byKey(EduFocusKeys.skipBreakAction), findsOneWidget);

      now = now.add(const Duration(seconds: 65));
      controller.tick(seconds: 65);
      await tester.pumpAndSettle();
      expect(find.text('38:55'), findsOneWidget);

      await tester.tap(find.byKey(EduFocusKeys.primaryAction));
      await tester.pumpAndSettle();
      expect(controller.isPaused, isTrue);
      expect(find.text('继续专注'), findsOneWidget);

      await tester.tap(find.byKey(EduFocusKeys.resetAction));
      await tester.pumpAndSettle();
      expect(controller.phase, EduFocusPhase.idle);
      expect(find.text('开始专注'), findsOneWidget);

      // Ambient preset switch + teacher voice ducking indicator.
      await tester.tap(find.byKey(EduFocusKeys.ambientChip(EduAmbientPreset.libraryHum)));
      await tester.pumpAndSettle();
      expect(controller.ambientPreset, EduAmbientPreset.libraryHum);

      controller.setTeacherVoiceActive(true);
      await tester.pumpAndSettle();
      expect(find.byKey(EduFocusKeys.duckActiveBadge), findsOneWidget);

      // Toggling auto-duck switch off clears the active ducking badge.
      await tester.tap(find.byKey(EduFocusKeys.duckSwitch));
      await tester.pumpAndSettle();
      expect(controller.autoDuckOnTeacherVoice, isFalse);
      expect(find.byKey(EduFocusKeys.duckActiveBadge), findsNothing);

      // Stats strip reflects completed focus minutes & streak.
      controller.selectPreset(EduFocusPreset.pomodoro25);
      controller.start();
      now = now.add(const Duration(minutes: 25));
      controller.tick(seconds: 1500);
      await tester.pumpAndSettle();
      expect(find.text('25 分钟'), findsOneWidget);
      expect(find.text('1 天'), findsOneWidget);
      expect(find.text('1 轮'), findsOneWidget);
    });

    testWidgets('responsive across 360x640, 768x1024, and 1280x800 in light & dark mode with zero overflow', (
      tester,
    ) async {
      final viewports = [const Size(360, 640), const Size(768, 1024), const Size(1280, 800)];
      final brightnesses = [Brightness.light, Brightness.dark];

      final controller = EduFocusTimerController(
        clock: () => DateTime(2026, 5, 12, 19, 0),
        autoStartTicker: false,
        initialPreset: EduFocusPreset.custom,
        initialAmbientPreset: EduAmbientPreset.softRain,
      );
      controller.start(subject: '高等数学 · 微积分');
      controller.setTeacherVoiceActive(true);
      addTearDown(controller.dispose);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      for (final size in viewports) {
        for (final brightness in brightnesses) {
          await tester.binding.setSurfaceSize(size);
          await tester.pumpWidget(
            _buildStudioHarness(
              brightness: brightness,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: EduFocusPill(controller: controller),
                    ),
                  ),
                  Expanded(
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: EduFocusControlSheet(controller: controller, onClose: () {}),
                    ),
                  ),
                ],
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            tester.takeException(),
            isNull,
            reason: 'Unexpected layout/overflow exception at ${size.width}x${size.height} (${brightness.name})',
          );
          expect(find.byKey(EduFocusKeys.pill), findsOneWidget);
          expect(find.byKey(EduFocusKeys.sheet), findsOneWidget);
          expect(find.byKey(EduFocusKeys.duckActiveBadge), findsOneWidget);
        }
      }
    });
  });
}
