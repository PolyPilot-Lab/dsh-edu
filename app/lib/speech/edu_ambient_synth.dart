// Pure-Dart zero-asset procedural ambient soundscape synthesizer and
// teacher-voice ducking gain controller for DSH-EDU focus sessions.
//
// Generates seamlessly loopable 16-bit signed mono PCM RIFF/WAVE audio buffers
// entirely in memory with deterministic seeded DSP (zero external audio files,
// zero copyright risk, zero imports from lib/ui/).

import 'dart:math' as math;
import 'dart:typed_data';

/// Built-in procedural study ambient soundscape presets.
enum EduAmbientPreset {
  off(label: '关闭', subtitle: '静默专注', shortLabel: '关闭'),
  brownNoise(label: '暖棕噪', subtitle: '暖棕噪 · 屏蔽杂音', shortLabel: '暖棕噪'),
  softRain(label: '书窗微雨', subtitle: '书窗微雨 · 柔和雨滴', shortLabel: '微雨'),
  libraryHum(label: '静谧书房', subtitle: '静谧书房 · 温润底噪', shortLabel: '书房');

  const EduAmbientPreset({required this.label, required this.subtitle, required this.shortLabel});

  final String label;
  final String subtitle;
  final String shortLabel;

  bool get isSilent => this == EduAmbientPreset.off;
  bool get isAudible => !isSilent;

  static EduAmbientPreset fromNameOrDefault(String? name) {
    if (name == null) return EduAmbientPreset.off;
    for (final value in EduAmbientPreset.values) {
      if (value.name == name) return value;
    }
    return EduAmbientPreset.off;
  }
}

/// Smooth voice-ducking gain controller for ambient study audio.
///
/// Automatically attenuates background ambient audio by `-12 dB` (`0.25x`
/// linear amplitude) whenever teacher TTS or live explanation audio is active.
class EduAmbientDuckController {
  EduAmbientDuckController({double baseVolume = 0.45, this._autoDuckEnabled = true, this._teacherVoiceActive = false})
    : _baseVolume = baseVolume.clamp(0.0, 1.0) {
    _previousGain = effectiveGain;
  }

  /// Linear amplitude factor corresponding to `-12 dB` (`20 * log10(0.25) ≈ -12.04 dB`).
  static const double duckFactor = 0.25;

  /// Nominal attenuation in decibels while teacher voice is active.
  static const double duckDecibels = -12.0;

  double _baseVolume;
  bool _autoDuckEnabled;
  bool _teacherVoiceActive;
  late double _previousGain;

  double get baseVolume => _baseVolume;
  bool get autoDuckEnabled => _autoDuckEnabled;
  bool get teacherVoiceActive => _teacherVoiceActive;

  /// Whether background audio is currently being ducked for teacher voice.
  bool get isDucked => _teacherVoiceActive && _autoDuckEnabled;

  /// Target linear gain in `[0.0, 1.0]`.
  double get effectiveGain => isDucked ? _baseVolume * duckFactor : _baseVolume;

  /// Gain immediately before the latest state change (ramp origin).
  double get previousGain => _previousGain;

  /// Updates user-chosen base volume in `[0.0, 1.0]`.
  void setBaseVolume(double volume) {
    final clamped = volume.clamp(0.0, 1.0);
    if (clamped == _baseVolume) return;
    _previousGain = effectiveGain;
    _baseVolume = clamped;
  }

  /// Enables or disables automatic `-12 dB` ducking during teacher speech.
  void setAutoDuckEnabled(bool enabled) {
    if (enabled == _autoDuckEnabled) return;
    _previousGain = effectiveGain;
    _autoDuckEnabled = enabled;
  }

  /// Signals whether teacher TTS/voice playback is currently speaking.
  void setTeacherVoiceActive(bool active) {
    if (active == _teacherVoiceActive) return;
    _previousGain = effectiveGain;
    _teacherVoiceActive = active;
  }

  /// Commits the current transition so [previousGain] equals [effectiveGain].
  void commitTransition() {
    _previousGain = effectiveGain;
  }

  /// Returns smoothly interpolated linear gain along `[0.0, 1.0]` using a
  /// zero-slope cosine ease curve to prevent zipper noise or clicks.
  double gainAt(double progress) {
    final t = progress.clamp(0.0, 1.0);
    final eased = 0.5 - 0.5 * math.cos(math.pi * t);
    return _previousGain + (effectiveGain - _previousGain) * eased;
  }

  /// Applies a smooth cosine gain ramp across [samples] in place.
  void applyGainRamp(Float64List samples, {double? startGain, double? endGain}) {
    final count = samples.length;
    if (count == 0) return;
    final from = (startGain ?? _previousGain).clamp(0.0, 1.0);
    final to = (endGain ?? effectiveGain).clamp(0.0, 1.0);
    if (count == 1) {
      samples[0] = (samples[0] * to).clamp(-1.0, 1.0);
      return;
    }
    final denom = count - 1;
    for (var i = 0; i < count; i++) {
      final t = i / denom;
      final eased = 0.5 - 0.5 * math.cos(math.pi * t);
      final gain = from + (to - from) * eased;
      samples[i] = (samples[i] * gain).clamp(-1.0, 1.0);
    }
  }
}

/// Deterministic Mulberry32 PRNG producing identical sequences across Dart VM
/// and web runtimes without 64-bit integer truncation drift.
class _Mulberry32 {
  _Mulberry32(int seed) : _state = (seed & 0xFFFFFFFF) == 0 ? 0x9E3779B9 : (seed & 0xFFFFFFFF);

  int _state;

  int nextUint32() {
    _state = (_state + 0x6D2B79F5) & 0xFFFFFFFF;
    var t = _state;
    t = _imul32(t ^ (t >>> 15), t | 1);
    t ^= (t + _imul32(t ^ (t >>> 7), t | 61)) & 0xFFFFFFFF;
    return (t ^ (t >>> 14)) & 0xFFFFFFFF;
  }

  static int _imul32(int a, int b) {
    final ah = (a >>> 16) & 0xFFFF;
    final al = a & 0xFFFF;
    final bh = (b >>> 16) & 0xFFFF;
    final bl = b & 0xFFFF;
    return ((al * bl) + (((ah * bl + al * bh) & 0xFFFF) << 16)) & 0xFFFFFFFF;
  }

  /// Uniform sample in `[0.0, 1.0)`.
  double nextDouble() => nextUint32() / 4294967296.0;

  /// Uniform sample in `[-1.0, 1.0)`.
  double nextSigned() => nextDouble() * 2.0 - 1.0;
}

/// Single damped sinusoidal raindrop voice with a click-free smooth onset.
class _RaindropVoice {
  _RaindropVoice({
    required this.angularVelocity,
    required this.decayRate,
    required this.attackRate,
    required this.amplitude,
  });

  final double angularVelocity;
  final double decayRate;
  final double attackRate;
  final double amplitude;

  double _phase = 0.0;
  double _decayEnv = 1.0;
  double _attackEnv = 1.0;

  bool get isAlive => _decayEnv > 1e-4;

  double nextSample() {
    final envelope = amplitude * (1.0 - _attackEnv) * _decayEnv;
    final sample = envelope * math.sin(_phase);
    _phase += angularVelocity;
    _decayEnv *= decayRate;
    _attackEnv *= attackRate;
    return sample;
  }
}

/// Pure-Dart procedural ambient audio synthesizer and RIFF/WAVE PCM16 encoder.
class EduAmbientSynthesizer {
  const EduAmbientSynthesizer();

  static const int defaultSampleRate = 22050;
  static const double defaultLoopDurationSeconds = 6.0;
  static const int defaultCrossfadeMs = 120;
  static const int defaultSeed = 0x517CC1B7;

  /// Synthesizes seamlessly loopable normalized mono floating-point samples in
  /// `[-1.0, 1.0]` for [preset].
  Float64List generateSamples(
    EduAmbientPreset preset, {
    int sampleRate = defaultSampleRate,
    double durationSeconds = defaultLoopDurationSeconds,
    int seed = defaultSeed,
    int crossfadeMs = defaultCrossfadeMs,
  }) {
    if (sampleRate < 8000) {
      throw ArgumentError.value(sampleRate, 'sampleRate', 'Sample rate must be >= 8000 Hz');
    }
    if (durationSeconds <= 0) {
      throw ArgumentError.value(durationSeconds, 'durationSeconds', 'Duration must be positive');
    }

    final frameCount = math.max(64, (sampleRate * durationSeconds).round());
    if (preset.isSilent) {
      return Float64List(frameCount);
    }

    final fadeSamples = math.max(1, math.min((sampleRate * crossfadeMs / 1000.0).round(), frameCount ~/ 4));
    final totalRaw = frameCount + fadeSamples;
    final rng = _Mulberry32(seed ^ (preset.index * 0x45D9F3B));

    final Float64List raw;
    final double targetPeak;
    switch (preset) {
      case EduAmbientPreset.off:
        return Float64List(frameCount);
      case EduAmbientPreset.brownNoise:
        raw = _synthesizeBrownNoise(totalRaw, sampleRate, rng);
        targetPeak = 0.84;
      case EduAmbientPreset.softRain:
        raw = _synthesizeSoftRain(totalRaw, frameCount, sampleRate, rng);
        targetPeak = 0.80;
      case EduAmbientPreset.libraryHum:
        raw = _synthesizeLibraryHum(totalRaw, frameCount, sampleRate, rng);
        targetPeak = 0.72;
    }

    final looped = _applySeamlessLoopCrossfade(raw, frameCount, fadeSamples);
    _removeDcOffset(looped);
    _normalizePeak(looped, targetPeak: targetPeak);
    return looped;
  }

  /// Synthesizes [preset] directly into a complete RIFF/WAVE 16-bit mono PCM
  /// buffer, optionally scaled by [gain] in `[0.0, 1.0]`.
  Uint8List synthesizeWav(
    EduAmbientPreset preset, {
    int sampleRate = defaultSampleRate,
    double durationSeconds = defaultLoopDurationSeconds,
    int seed = defaultSeed,
    int crossfadeMs = defaultCrossfadeMs,
    double gain = 1.0,
  }) {
    final samples = generateSamples(
      preset,
      sampleRate: sampleRate,
      durationSeconds: durationSeconds,
      seed: seed,
      crossfadeMs: crossfadeMs,
    );
    final clampedGain = gain.clamp(0.0, 1.0);
    if (clampedGain != 1.0) {
      for (var i = 0; i < samples.length; i++) {
        samples[i] *= clampedGain;
      }
    }
    return encodeWavPcm16(samples, sampleRate: sampleRate);
  }

  /// Encodes floating-point mono [samples] into a standards-compliant 16-bit
  /// signed little-endian RIFF/WAVE PCM buffer.
  ///
  /// If any input sample exceeds [targetPeak], the buffer is uniformly scaled
  /// down to [targetPeak] before quantization to guarantee zero clipping.
  Uint8List encodeWavPcm16(Float64List samples, {int sampleRate = defaultSampleRate, double targetPeak = 0.92}) {
    if (sampleRate <= 0) {
      throw ArgumentError.value(sampleRate, 'sampleRate', 'Sample rate must be positive');
    }
    final safeTarget = targetPeak.clamp(0.05, 0.99);
    const numChannels = 1;
    const bitsPerSample = 16;
    const bytesPerSample = bitsPerSample ~/ 8;
    final dataBytes = samples.length * bytesPerSample;
    final totalBytes = 44 + dataBytes;
    final buffer = Uint8List(totalBytes);
    final view = ByteData.sublistView(buffer);

    // RIFF header
    buffer[0] = 0x52; // 'R'
    buffer[1] = 0x49; // 'I'
    buffer[2] = 0x46; // 'F'
    buffer[3] = 0x46; // 'F'
    view.setUint32(4, 36 + dataBytes, Endian.little);
    buffer[8] = 0x57; // 'W'
    buffer[9] = 0x41; // 'A'
    buffer[10] = 0x56; // 'V'
    buffer[11] = 0x45; // 'E'

    // fmt  subchunk
    buffer[12] = 0x66; // 'f'
    buffer[13] = 0x6D; // 'm'
    buffer[14] = 0x74; // 't'
    buffer[15] = 0x20; // ' '
    view.setUint32(16, 16, Endian.little); // PCM fmt chunk length
    view.setUint16(20, 1, Endian.little); // Linear PCM format
    view.setUint16(22, numChannels, Endian.little);
    view.setUint32(24, sampleRate, Endian.little);
    view.setUint32(28, sampleRate * numChannels * bytesPerSample, Endian.little);
    view.setUint16(32, numChannels * bytesPerSample, Endian.little);
    view.setUint16(34, bitsPerSample, Endian.little);

    // data subchunk
    buffer[36] = 0x64; // 'd'
    buffer[37] = 0x61; // 'a'
    buffer[38] = 0x74; // 't'
    buffer[39] = 0x61; // 'a'
    view.setUint32(40, dataBytes, Endian.little);

    // Peak-normalize down cleanly if input exceeds safe headroom.
    var maxAbs = 0.0;
    for (var i = 0; i < samples.length; i++) {
      final value = samples[i];
      if (!value.isFinite) continue;
      final absVal = value.abs();
      if (absVal > maxAbs) maxAbs = absVal;
    }
    final scale = maxAbs > safeTarget ? (safeTarget / maxAbs) : 1.0;

    for (var i = 0; i < samples.length; i++) {
      final raw = samples[i];
      final safe = raw.isFinite ? (raw * scale).clamp(-1.0, 1.0) : 0.0;
      final quantized = (safe * 32767.0).round().clamp(-32767, 32767);
      view.setInt16(44 + i * 2, quantized, Endian.little);
    }

    return buffer;
  }

  /// Warm studio Brownian noise: leaky integrator + gentle low-pass smoothing
  /// + sub-bass DC blocker so it masks distractions without listening fatigue.
  Float64List _synthesizeBrownNoise(int length, int sampleRate, _Mulberry32 rng) {
    final out = Float64List(length);
    final warmup = math.min(sampleRate ~/ 4, 2048);
    // Low-pass around 680 Hz for warm non-fatiguing studio rumble.
    final lpAlpha = 1.0 - math.exp(-2.0 * math.pi * 680.0 / sampleRate);
    // Sub-bass high-pass around 24 Hz to keep headroom clean.
    final hpCoeff = math.exp(-2.0 * math.pi * 24.0 / sampleRate);

    var brown = 0.0;
    var lp = 0.0;
    var hpPrevIn = 0.0;
    var hpPrevOut = 0.0;

    for (var i = -warmup; i < length; i++) {
      final white = rng.nextSigned();
      brown = (0.985 * brown + 0.04 * white).clamp(-1.0, 1.0);
      lp += lpAlpha * (brown - lp);
      final hp = hpCoeff * (hpPrevOut + lp - hpPrevIn);
      hpPrevIn = lp;
      hpPrevOut = hp;
      if (i >= 0) {
        out[i] = hp;
      }
    }
    return out;
  }

  /// Gentle window rain: pink/brown rain bed + sparse Poisson-distributed
  /// damped sinusoidal water-drop pings + gentle breathing intensity modulation.
  Float64List _synthesizeSoftRain(int length, int loopFrames, int sampleRate, _Mulberry32 rng) {
    final out = Float64List(length);
    final warmup = math.min(sampleRate ~/ 4, 2048);
    // Paul Kellet pink filter state + leaky brown bed.
    var b0 = 0.0;
    var b1 = 0.0;
    var b2 = 0.0;
    var brown = 0.0;

    // Warm 2-stage low-pass (~1400 Hz) + gentle high-pass (~95 Hz) so droplets
    // sound velvety on a windowpane and loop transitions remain click-free.
    final bedLpAlpha = 1.0 - math.exp(-2.0 * math.pi * 1450.0 / sampleRate);
    final outLpAlpha = 1.0 - math.exp(-2.0 * math.pi * 1350.0 / sampleRate);
    final hpCoeff = math.exp(-2.0 * math.pi * 95.0 / sampleRate);
    var bedLp = 0.0;
    var outLp1 = 0.0;
    var outLp2 = 0.0;
    var hpPrevIn = 0.0;
    var hpPrevOut = 0.0;

    // Poisson arrival probability (~8.5 soft droplets per second).
    final dropletProb = 8.5 / sampleRate;
    final voices = <_RaindropVoice>[];
    final lfoCycles = math.max(1, (0.18 * (loopFrames / sampleRate)).round());

    for (var i = -warmup; i < length; i++) {
      final white = rng.nextSigned();
      b0 = 0.99765 * b0 + white * 0.0990460;
      b1 = 0.96300 * b1 + white * 0.2965164;
      b2 = 0.57000 * b2 + white * 1.0526913;
      final pink = (b0 + b1 + b2 + white * 0.1848) * 0.12;
      brown = (0.985 * brown + 0.04 * white).clamp(-1.0, 1.0);

      final rawBed = 0.58 * pink + 0.42 * brown;
      bedLp += bedLpAlpha * (rawBed - bedLp);

      // Spawn sparse water-drop pings via Poisson process.
      if (voices.length < 14 && rng.nextDouble() < dropletProb) {
        final freq = 480.0 + rng.nextDouble() * 680.0;
        final decaySec = 0.018 + rng.nextDouble() * 0.028;
        final attackSec = 0.003 + rng.nextDouble() * 0.003;
        final amp = 0.06 + rng.nextDouble() * 0.11;
        voices.add(
          _RaindropVoice(
            angularVelocity: 2.0 * math.pi * freq / sampleRate,
            decayRate: math.exp(-1.0 / (decaySec * sampleRate)),
            attackRate: math.exp(-1.0 / (attackSec * sampleRate)),
            amplitude: amp,
          ),
        );
      }

      var dropletMix = 0.0;
      for (var v = voices.length - 1; v >= 0; v--) {
        final voice = voices[v];
        dropletMix += voice.nextSample();
        if (!voice.isAlive) {
          voices.removeAt(v);
        }
      }

      final modPhase = i >= 0 ? (2.0 * math.pi * lfoCycles * i / loopFrames) : 0.0;
      final swell = 0.92 + 0.08 * math.sin(modPhase);
      final combined = bedLp * swell + dropletMix;

      outLp1 += outLpAlpha * (combined - outLp1);
      outLp2 += outLpAlpha * (outLp1 - outLp2);
      final hp = hpCoeff * (hpPrevOut + outLp2 - hpPrevIn);
      hpPrevIn = outLp2;
      hpPrevOut = hp;

      if (i >= 0) {
        out[i] = hp;
      }
    }
    return out;
  }

  /// Quiet study room tone: warm harmonic room resonance modulated by a slow
  /// ~0.15 Hz breathing LFO + faint filtered pink air floor.
  Float64List _synthesizeLibraryHum(int length, int loopFrames, int sampleRate, _Mulberry32 rng) {
    final out = Float64List(length);
    final warmup = math.min(sampleRate ~/ 4, 2048);
    final durationSec = loopFrames / sampleRate;

    // Snap room tone fundamentals and slow 0.15 Hz breath LFO to integer cycles
    // across loopFrames so harmonic components wrap with zero phase jump.
    final lfoCycles = math.max(1, (0.15 * durationSec).round());
    final f1Cycles = math.max(1, (96.0 * durationSec).round());
    final f2Cycles = math.max(1, (144.0 * durationSec).round());
    final f3Cycles = math.max(1, (192.0 * durationSec).round());

    final floorLpAlpha = 1.0 - math.exp(-2.0 * math.pi * 520.0 / sampleRate);
    final rustleLpAlpha = 1.0 - math.exp(-2.0 * math.pi * 1200.0 / sampleRate);
    var b0 = 0.0;
    var b1 = 0.0;
    var b2 = 0.0;
    var brown = 0.0;
    var floorLp = 0.0;
    var rustleLp = 0.0;

    // Faint occasional page-rustle envelope (smooth Hann burst).
    final rustleProb = 0.65 / sampleRate;
    var rustlePos = 0;
    var rustleLen = 0;
    var rustleAmp = 0.0;

    for (var i = -warmup; i < length; i++) {
      final white = rng.nextSigned();
      b0 = 0.99765 * b0 + white * 0.0990460;
      b1 = 0.96300 * b1 + white * 0.2965164;
      b2 = 0.57000 * b2 + white * 1.0526913;
      final pink = (b0 + b1 + b2 + white * 0.1848) * 0.11;
      brown = (0.985 * brown + 0.04 * white).clamp(-1.0, 1.0);

      floorLp += floorLpAlpha * ((0.55 * brown + 0.45 * pink) - floorLp);
      rustleLp += rustleLpAlpha * (pink - rustleLp);

      var rustleSample = 0.0;
      if (rustleLen > 0) {
        final u = rustlePos / rustleLen;
        final hann = 0.5 - 0.5 * math.cos(2.0 * math.pi * u);
        rustleSample = rustleLp * hann * rustleAmp;
        rustlePos++;
        if (rustlePos >= rustleLen) {
          rustleLen = 0;
        }
      } else if (i >= 0 && rng.nextDouble() < rustleProb) {
        rustleLen = math.max(64, (sampleRate * (0.18 + rng.nextDouble() * 0.22)).round());
        rustlePos = 0;
        rustleAmp = 0.14 + rng.nextDouble() * 0.10;
      }

      if (i >= 0) {
        final phaseNorm = i / loopFrames;
        final breath = 0.84 + 0.16 * math.sin(2.0 * math.pi * lfoCycles * phaseNorm);
        final roomTone =
            0.16 * math.sin(2.0 * math.pi * f1Cycles * phaseNorm) +
            0.09 * math.sin(2.0 * math.pi * f2Cycles * phaseNorm + 0.6) +
            0.05 * math.sin(2.0 * math.pi * f3Cycles * phaseNorm + 1.3);
        out[i] = (roomTone * breath) + (floorLp * 0.78) + rustleSample;
      }
    }
    return out;
  }

  /// Folds the extra [fadeSamples] tail (`raw[frameCount .. frameCount + fadeSamples - 1]`)
  /// into the head (`raw[0 .. fadeSamples - 1]`) using an equal-power
  /// sine/cosine (`sin² + cos² = 1`) crossfade.
  ///
  /// Because `out[0] == raw[frameCount]` and `out[frameCount - 1] == raw[frameCount - 1]`,
  /// wrapping from the last sample back to sample 0 is continuous with zero click.
  Float64List _applySeamlessLoopCrossfade(Float64List raw, int frameCount, int fadeSamples) {
    final out = Float64List(frameCount);
    for (var i = 0; i < fadeSamples; i++) {
      final t = i / fadeSamples;
      final angle = 0.5 * math.pi * t;
      final wIn = math.sin(angle);
      final wOut = math.cos(angle);
      out[i] = raw[i] * wIn + raw[frameCount + i] * wOut;
    }
    for (var i = fadeSamples; i < frameCount; i++) {
      out[i] = raw[i];
    }
    return out;
  }

  void _removeDcOffset(Float64List samples) {
    if (samples.isEmpty) return;
    var sum = 0.0;
    for (var i = 0; i < samples.length; i++) {
      sum += samples[i];
    }
    final mean = sum / samples.length;
    for (var i = 0; i < samples.length; i++) {
      samples[i] -= mean;
    }
  }

  void _normalizePeak(Float64List samples, {required double targetPeak}) {
    var maxAbs = 0.0;
    for (var i = 0; i < samples.length; i++) {
      final absVal = samples[i].abs();
      if (absVal > maxAbs) maxAbs = absVal;
    }
    if (maxAbs <= 1e-12) return;
    final scale = targetPeak / maxAbs;
    for (var i = 0; i < samples.length; i++) {
      samples[i] = (samples[i] * scale).clamp(-1.0, 1.0);
    }
  }
}
