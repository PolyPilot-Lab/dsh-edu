// Deep Focus Flow Timer controller, session analytics, and JSON persistence
// for DSH-EDU study sessions.
//
// Kept outside lib/ui/ to obey test/arch/import_direction_test.dart.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../speech/edu_ambient_synth.dart';

/// Focus duration preset for DSH-EDU deep study sessions.
enum EduFocusPreset {
  pomodoro25(label: '经典番茄', shortLabel: '25m', focusMinutes: 25, breakMinutes: 5),
  deepWork50(label: '深度攻坚', shortLabel: '50m', focusMinutes: 50, breakMinutes: 10),
  examSprint90(label: '模考冲刺', shortLabel: '90m', focusMinutes: 90, breakMinutes: 15),
  custom(label: '自定义', shortLabel: '自定义', focusMinutes: 35, breakMinutes: 7);

  const EduFocusPreset({
    required this.label,
    required this.shortLabel,
    required this.focusMinutes,
    required this.breakMinutes,
  });

  final String label;
  final String shortLabel;
  final int focusMinutes;
  final int breakMinutes;

  int resolvedFocusMinutes(int customMinutes) =>
      this == EduFocusPreset.custom ? customMinutes.clamp(minCustomMinutes, maxCustomMinutes) : focusMinutes;

  int resolvedBreakMinutes(int customMinutes) =>
      this == EduFocusPreset.custom ? (resolvedFocusMinutes(customMinutes) / 5).round().clamp(3, 20) : breakMinutes;

  static const int minCustomMinutes = 5;
  static const int maxCustomMinutes = 180;

  static EduFocusPreset fromNameOrDefault(String? name) {
    if (name == null) return EduFocusPreset.pomodoro25;
    for (final preset in EduFocusPreset.values) {
      if (preset.name == name) return preset;
    }
    return EduFocusPreset.pomodoro25;
  }
}

/// Lifecycle phase of the focus flow timer.
enum EduFocusPhase {
  idle(label: '准备专注'),
  focusing(label: '专注中'),
  shortBreak(label: '短暂休息'),
  completed(label: '本轮完成');

  const EduFocusPhase({required this.label});

  final String label;

  static EduFocusPhase fromNameOrDefault(String? name) {
    if (name == null) return EduFocusPhase.idle;
    for (final phase in EduFocusPhase.values) {
      if (phase.name == name) return phase;
    }
    return EduFocusPhase.idle;
  }
}

/// Immutable record of a focus study session.
@immutable
class EduFocusSessionRecord {
  const EduFocusSessionRecord({
    required this.id,
    required this.startedAt,
    required this.durationSeconds,
    required this.plannedMinutes,
    required this.subject,
    required this.preset,
    required this.completed,
    this.endedAt,
  });

  final String id;
  final DateTime startedAt;
  final DateTime? endedAt;
  final int durationSeconds;
  final int plannedMinutes;
  final String subject;
  final EduFocusPreset preset;
  final bool completed;

  int get focusedMinutes => durationSeconds <= 0 ? 0 : durationSeconds ~/ 60;

  Map<String, dynamic> toJson() => {
    'id': id,
    'startedAt': startedAt.toIso8601String(),
    if (endedAt != null) 'endedAt': endedAt!.toIso8601String(),
    'durationSeconds': durationSeconds,
    'plannedMinutes': plannedMinutes,
    'subject': subject,
    'preset': preset.name,
    'completed': completed,
  };

  factory EduFocusSessionRecord.fromJson(Map<String, dynamic> json) {
    final startedRaw = json['startedAt']?.toString();
    final endedRaw = json['endedAt']?.toString();
    final startedAt =
        (startedRaw != null ? DateTime.tryParse(startedRaw) : null) ?? DateTime.fromMillisecondsSinceEpoch(0);
    final endedAt = endedRaw != null ? DateTime.tryParse(endedRaw) : null;
    final rawSubject = json['subject']?.toString().trim() ?? '';
    return EduFocusSessionRecord(
      id: json['id']?.toString() ?? 'focus_${startedAt.millisecondsSinceEpoch}',
      startedAt: startedAt,
      endedAt: endedAt,
      durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
      plannedMinutes: (json['plannedMinutes'] as num?)?.toInt() ?? 25,
      subject: rawSubject.isEmpty ? EduFocusTimerController.defaultSubject : rawSubject,
      preset: EduFocusPreset.fromNameOrDefault(json['preset']?.toString()),
      completed: json['completed'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduFocusSessionRecord &&
          other.id == id &&
          other.startedAt == startedAt &&
          other.endedAt == endedAt &&
          other.durationSeconds == durationSeconds &&
          other.plannedMinutes == plannedMinutes &&
          other.subject == subject &&
          other.preset == preset &&
          other.completed == completed;

  @override
  int get hashCode => Object.hash(id, startedAt, endedAt, durationSeconds, plannedMinutes, subject, preset, completed);
}

/// Aggregated daily focus minutes, consecutive streak days, and subject breakdown.
@immutable
class EduFocusStats {
  const EduFocusStats({
    required this.todayFocusedMinutes,
    required this.todayFocusedSeconds,
    required this.todayCompletedSessions,
    required this.totalFocusedMinutes,
    required this.totalCompletedSessions,
    required this.streakDays,
    required this.subjectMinutes,
  });

  static const EduFocusStats empty = EduFocusStats(
    todayFocusedMinutes: 0,
    todayFocusedSeconds: 0,
    todayCompletedSessions: 0,
    totalFocusedMinutes: 0,
    totalCompletedSessions: 0,
    streakDays: 0,
    subjectMinutes: <String, int>{},
  );

  final int todayFocusedMinutes;
  final int todayFocusedSeconds;
  final int todayCompletedSessions;
  final int totalFocusedMinutes;
  final int totalCompletedSessions;
  final int streakDays;
  final Map<String, int> subjectMinutes;

  factory EduFocusStats.fromRecords(Iterable<EduFocusSessionRecord> records, {required DateTime now}) {
    final todayDay = _dayOnly(now);
    var todaySeconds = 0;
    var todayCompleted = 0;
    var totalSeconds = 0;
    var totalCompleted = 0;
    final subjectSeconds = <String, int>{};
    final activeDays = <DateTime>{};

    for (final record in records) {
      final secs = record.durationSeconds < 0 ? 0 : record.durationSeconds;
      final stamp = _dayOnly(record.endedAt ?? record.startedAt);
      totalSeconds += secs;
      if (record.completed) {
        totalCompleted++;
      }
      if (secs > 0) {
        subjectSeconds[record.subject] = (subjectSeconds[record.subject] ?? 0) + secs;
      }
      if (stamp == todayDay) {
        todaySeconds += secs;
        if (record.completed) {
          todayCompleted++;
        }
      }
      if (record.completed || secs >= 60) {
        activeDays.add(stamp);
      }
    }

    // Count consecutive study days ending today (or ending yesterday if the
    // student hasn't completed today's first focus block yet).
    var streak = 0;
    DateTime? cursor;
    if (activeDays.contains(todayDay)) {
      cursor = todayDay;
    } else {
      final yesterday = DateTime(todayDay.year, todayDay.month, todayDay.day - 1);
      if (activeDays.contains(yesterday)) {
        cursor = yesterday;
      }
    }
    while (cursor != null && activeDays.contains(cursor)) {
      streak++;
      cursor = DateTime(cursor.year, cursor.month, cursor.day - 1);
    }

    final subjectMins = <String, int>{for (final entry in subjectSeconds.entries) entry.key: entry.value ~/ 60};

    return EduFocusStats(
      todayFocusedMinutes: todaySeconds ~/ 60,
      todayFocusedSeconds: todaySeconds,
      todayCompletedSessions: todayCompleted,
      totalFocusedMinutes: totalSeconds ~/ 60,
      totalCompletedSessions: totalCompleted,
      streakDays: streak,
      subjectMinutes: Map<String, int>.unmodifiable(subjectMins),
    );
  }

  static DateTime _dayOnly(DateTime dt) => DateTime(dt.year, dt.month, dt.day);
}

/// Persistence adapter for [EduFocusTimerController] state and session history.
abstract interface class EduFocusPersistence {
  Future<String?> read();
  Future<void> write(String payload);
}

/// Lightweight in-memory persistence adapter for deterministic unit tests.
class InMemoryEduFocusPersistence implements EduFocusPersistence {
  InMemoryEduFocusPersistence([this._stored]);

  String? _stored;
  int writeCount = 0;

  String? get rawValue => _stored;

  @override
  Future<String?> read() async => _stored;

  @override
  Future<void> write(String payload) async {
    _stored = payload;
    writeCount++;
  }
}

/// SharedPreferences-backed persistence adapter for on-device focus state.
class SharedPreferencesEduFocusPersistence implements EduFocusPersistence {
  const SharedPreferencesEduFocusPersistence({this.storageKey = defaultStorageKey});

  static const String defaultStorageKey = 'dsh_edu_focus_timer_v1';

  final String storageKey;

  @override
  Future<String?> read() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(storageKey);
  }

  @override
  Future<void> write(String payload) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(storageKey, payload);
  }
}

/// Stateful controller managing the DSH-EDU Deep Focus Flow Timer, break
/// scheduling, daily/streak analytics, ambient soundscape selection, and
/// teacher-voice `-12 dB` ducking.
class EduFocusTimerController extends ChangeNotifier {
  EduFocusTimerController({
    DateTime Function()? clock,
    this._persistence,
    this._synthesizer = const EduAmbientSynthesizer(),
    EduFocusPreset initialPreset = EduFocusPreset.pomodoro25,
    int customFocusMinutes = 35,
    String activeSubject = defaultSubject,
    this._autoStartBreak = true,
    this._autoStartTicker = true,
    EduAmbientPreset initialAmbientPreset = EduAmbientPreset.off,
    double initialAmbientVolume = 0.45,
    bool autoDuckOnTeacherVoice = true,
    this.onAmbientAudioChanged,
  }) : _clock = clock ?? DateTime.now,
       _preset = initialPreset,
       _customFocusMinutes = customFocusMinutes.clamp(EduFocusPreset.minCustomMinutes, EduFocusPreset.maxCustomMinutes),
       _activeSubject = _normalizeSubject(activeSubject),
       _ambientPreset = initialAmbientPreset,
       duckController = EduAmbientDuckController(
         baseVolume: initialAmbientVolume,
         autoDuckEnabled: autoDuckOnTeacherVoice,
       ) {
    final focusSecs = currentFocusDurationSeconds;
    _totalPhaseSeconds = focusSecs;
    _remainingSeconds = focusSecs;
  }

  static const String defaultSubject = '综合自习';
  static const int maxHistoryRecords = 500;

  final DateTime Function() _clock;
  final EduFocusPersistence? _persistence;
  final EduAmbientSynthesizer _synthesizer;
  final bool _autoStartTicker;

  /// Optional host hook notified whenever ambient preset, volume, or ducked gain changes.
  final void Function(EduAmbientPreset preset, double effectiveGain)? onAmbientAudioChanged;

  /// Gain controller managing ambient volume and automatic `-12 dB` teacher voice ducking.
  final EduAmbientDuckController duckController;

  EduFocusPreset _preset;
  int _customFocusMinutes;
  EduFocusPhase _phase = EduFocusPhase.idle;
  bool _isPaused = false;
  late int _totalPhaseSeconds;
  late int _remainingSeconds;
  int _elapsedFocusSeconds = 0;
  DateTime? _currentSessionStartedAt;
  String _activeSubject;
  bool _autoStartBreak;
  EduAmbientPreset _ambientPreset;
  final List<EduFocusSessionRecord> _history = <EduFocusSessionRecord>[];

  Timer? _ticker;
  int _recordSequence = 0;
  bool _disposed = false;
  Future<void> _persistQueue = Future<void>.value();

  /// Completes once all queued persistence writes have finished in FIFO order.
  Future<void> flushPersistence() => _persistQueue;

  EduFocusPreset get preset => _preset;
  int get customFocusMinutes => _customFocusMinutes;
  EduFocusPhase get phase => _phase;
  bool get isPaused => _isPaused;
  bool get autoStartBreak => _autoStartBreak;
  String get activeSubject => _activeSubject;
  int get remainingSeconds => _remainingSeconds;
  int get totalPhaseSeconds => _totalPhaseSeconds;

  int get currentFocusMinutes => _preset.resolvedFocusMinutes(_customFocusMinutes);
  int get currentBreakMinutes => _preset.resolvedBreakMinutes(_customFocusMinutes);
  int get currentFocusDurationSeconds => currentFocusMinutes * 60;
  int get currentBreakDurationSeconds => currentBreakMinutes * 60;

  bool get isRunning => (_phase == EduFocusPhase.focusing || _phase == EduFocusPhase.shortBreak) && !_isPaused;

  /// Elapsed fraction in `[0.0, 1.0]` for the circular dial arc.
  double get progress {
    if (_phase == EduFocusPhase.idle) return 0.0;
    if (_phase == EduFocusPhase.completed) return 1.0;
    if (_totalPhaseSeconds <= 0) return 0.0;
    return (1.0 - (_remainingSeconds / _totalPhaseSeconds)).clamp(0.0, 1.0);
  }

  /// Remaining fraction in `[0.0, 1.0]`.
  double get remainingFraction {
    if (_totalPhaseSeconds <= 0) return 0.0;
    return (_remainingSeconds / _totalPhaseSeconds).clamp(0.0, 1.0);
  }

  /// Tabular `MM:SS` countdown readout (e.g. `25:00`, `50:00`, `90:00`).
  String get formattedRemaining {
    final safe = _remainingSeconds < 0 ? 0 : _remainingSeconds;
    final minutes = safe ~/ 60;
    final seconds = safe % 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  EduAmbientPreset get ambientPreset => _ambientPreset;
  double get ambientVolume => duckController.baseVolume;
  bool get autoDuckOnTeacherVoice => duckController.autoDuckEnabled;
  bool get teacherVoiceActive => duckController.teacherVoiceActive;
  bool get isAmbientActive => _ambientPreset.isAudible && ambientVolume > 0.0;
  bool get isAmbientDucked => isAmbientActive && duckController.isDucked;
  double get effectiveAmbientGain => _ambientPreset.isSilent ? 0.0 : duckController.effectiveGain;

  List<EduFocusSessionRecord> get history => List<EduFocusSessionRecord>.unmodifiable(_history);

  EduFocusStats get stats => EduFocusStats.fromRecords(_history, now: _clock());

  /// Loads persisted timer, ambient preferences, and session records.
  Future<void> restore() async {
    final store = _persistence;
    if (store == null) return;
    final raw = await store.read();
    if (raw == null || raw.trim().isEmpty || _disposed) return;
    restoreFromJsonString(raw);
  }

  /// Selects a focus preset and resets an idle/completed timer (or switches
  /// cleanly to the new preset's focus duration).
  void selectPreset(EduFocusPreset preset, {int? customMinutes}) {
    final nextCustom = customMinutes != null
        ? customMinutes.clamp(EduFocusPreset.minCustomMinutes, EduFocusPreset.maxCustomMinutes)
        : _customFocusMinutes;
    final changed = preset != _preset || nextCustom != _customFocusMinutes || _phase != EduFocusPhase.idle;
    _preset = preset;
    _customFocusMinutes = nextCustom;
    _cancelTicker();
    _phase = EduFocusPhase.idle;
    _isPaused = false;
    _elapsedFocusSeconds = 0;
    _currentSessionStartedAt = null;
    _totalPhaseSeconds = currentFocusDurationSeconds;
    _remainingSeconds = _totalPhaseSeconds;
    if (changed) {
      _notifyAndPersist();
    }
  }

  /// Updates the custom focus duration (in minutes) and selects [EduFocusPreset.custom].
  void setCustomFocusMinutes(int minutes) {
    selectPreset(EduFocusPreset.custom, customMinutes: minutes);
  }

  /// Updates the active subject label for upcoming/current focus sessions.
  void setActiveSubject(String subject) {
    final normalized = _normalizeSubject(subject);
    if (normalized == _activeSubject) return;
    _activeSubject = normalized;
    _notifyAndPersist();
  }

  /// Configures whether finishing a focus session automatically enters [EduFocusPhase.shortBreak].
  void setAutoStartBreak(bool enabled) {
    if (enabled == _autoStartBreak) return;
    _autoStartBreak = enabled;
    _notifyAndPersist();
  }

  /// Starts a fresh focus session using the selected preset.
  void start({String? subject}) {
    if (subject != null) {
      _activeSubject = _normalizeSubject(subject);
    }
    _cancelTicker();
    _phase = EduFocusPhase.focusing;
    _isPaused = false;
    _totalPhaseSeconds = currentFocusDurationSeconds;
    _remainingSeconds = _totalPhaseSeconds;
    _elapsedFocusSeconds = 0;
    _currentSessionStartedAt = _clock();
    _startTickerIfEnabled();
    _notifyAndPersist();
  }

  /// Pauses an active focus or break countdown and persists state.
  void pause() {
    if (!isRunning) return;
    _isPaused = true;
    _cancelTicker();
    _notifyAndPersist();
  }

  /// Resumes a paused focus or break countdown and persists state.
  void resume() {
    if ((_phase != EduFocusPhase.focusing && _phase != EduFocusPhase.shortBreak) || !_isPaused) {
      return;
    }
    _isPaused = false;
    _startTickerIfEnabled();
    _notifyAndPersist();
  }

  /// Convenience toggle for primary focus pill/sheet action button.
  void toggleStartPause() {
    if (_phase == EduFocusPhase.idle || _phase == EduFocusPhase.completed) {
      start();
    } else if (_isPaused) {
      resume();
    } else {
      pause();
    }
  }

  /// Skips directly into the short break phase.
  void skipToBreak({bool recordPartialFocus = false}) {
    if (recordPartialFocus && _phase == EduFocusPhase.focusing && _elapsedFocusSeconds > 0) {
      _appendHistory(
        EduFocusSessionRecord(
          id: _nextRecordId(),
          startedAt: _currentSessionStartedAt ?? _clock().subtract(Duration(seconds: _elapsedFocusSeconds)),
          endedAt: _clock(),
          durationSeconds: _elapsedFocusSeconds,
          plannedMinutes: currentFocusMinutes,
          subject: _activeSubject,
          preset: _preset,
          completed: false,
        ),
      );
    }
    _cancelTicker();
    _phase = EduFocusPhase.shortBreak;
    _isPaused = false;
    _elapsedFocusSeconds = 0;
    _currentSessionStartedAt = null;
    _totalPhaseSeconds = currentBreakDurationSeconds;
    _remainingSeconds = _totalPhaseSeconds;
    _startTickerIfEnabled();
    _notifyAndPersist();
  }

  /// Manually completes the current focus or break session and persists analytics.
  void complete({bool recordCurrentFocus = true}) {
    final wasFocusing = _phase == EduFocusPhase.focusing;
    if (wasFocusing && recordCurrentFocus) {
      final elapsed = _elapsedFocusSeconds > 0 ? _elapsedFocusSeconds : (_totalPhaseSeconds - _remainingSeconds);
      final recordedSeconds = elapsed > 0 ? elapsed : _totalPhaseSeconds;
      final now = _clock();
      _appendHistory(
        EduFocusSessionRecord(
          id: _nextRecordId(),
          startedAt: _currentSessionStartedAt ?? now.subtract(Duration(seconds: recordedSeconds)),
          endedAt: now,
          durationSeconds: recordedSeconds,
          plannedMinutes: currentFocusMinutes,
          subject: _activeSubject,
          preset: _preset,
          completed: true,
        ),
      );
    }
    _cancelTicker();
    _phase = EduFocusPhase.completed;
    _isPaused = false;
    _remainingSeconds = 0;
    _elapsedFocusSeconds = 0;
    _currentSessionStartedAt = null;
    _notifyAndPersist();
  }

  /// Resets the timer back to [EduFocusPhase.idle] at the selected preset duration.
  void reset() {
    _cancelTicker();
    _phase = EduFocusPhase.idle;
    _isPaused = false;
    _elapsedFocusSeconds = 0;
    _currentSessionStartedAt = null;
    _totalPhaseSeconds = currentFocusDurationSeconds;
    _remainingSeconds = _totalPhaseSeconds;
    _notifyAndPersist();
  }

  /// Advances the active timer by [seconds] (used by the 1-second ticker and
  /// directly by deterministic unit tests without real sleeps).
  void tick({int seconds = 1}) {
    if (!isRunning || seconds <= 0) return;

    var remainingStep = seconds;
    var shouldPersist = false;

    while (remainingStep > 0 && isRunning) {
      if (remainingStep < _remainingSeconds) {
        _remainingSeconds -= remainingStep;
        if (_phase == EduFocusPhase.focusing) {
          _elapsedFocusSeconds += remainingStep;
        }
        remainingStep = 0;
      } else {
        final consumed = _remainingSeconds;
        remainingStep -= consumed;
        if (_phase == EduFocusPhase.focusing) {
          _elapsedFocusSeconds += consumed;
          final now = _clock();
          final duration = _elapsedFocusSeconds > 0 ? _elapsedFocusSeconds : _totalPhaseSeconds;
          _appendHistory(
            EduFocusSessionRecord(
              id: _nextRecordId(),
              startedAt: _currentSessionStartedAt ?? now.subtract(Duration(seconds: duration)),
              endedAt: now,
              durationSeconds: duration,
              plannedMinutes: currentFocusMinutes,
              subject: _activeSubject,
              preset: _preset,
              completed: true,
            ),
          );
          _elapsedFocusSeconds = 0;
          _currentSessionStartedAt = null;
          shouldPersist = true;
          if (_autoStartBreak) {
            _phase = EduFocusPhase.shortBreak;
            _totalPhaseSeconds = currentBreakDurationSeconds;
            _remainingSeconds = _totalPhaseSeconds;
          } else {
            _phase = EduFocusPhase.completed;
            _remainingSeconds = 0;
            _cancelTicker();
          }
        } else if (_phase == EduFocusPhase.shortBreak) {
          _phase = EduFocusPhase.completed;
          _remainingSeconds = 0;
          _cancelTicker();
          shouldPersist = true;
        }
      }
    }

    if (shouldPersist) {
      _notifyAndPersist();
    } else {
      notifyListeners();
    }
  }

  /// Switches the procedural ambient soundscape preset.
  void setAmbientPreset(EduAmbientPreset preset) {
    if (preset == _ambientPreset) return;
    _ambientPreset = preset;
    onAmbientAudioChanged?.call(_ambientPreset, effectiveAmbientGain);
    _notifyAndPersist();
  }

  /// Sets user base ambient volume in `[0.0, 1.0]`.
  void setAmbientVolume(double volume) {
    final clamped = volume.clamp(0.0, 1.0);
    if ((clamped - duckController.baseVolume).abs() < 1e-6) return;
    duckController.setBaseVolume(clamped);
    onAmbientAudioChanged?.call(_ambientPreset, effectiveAmbientGain);
    _notifyAndPersist();
  }

  /// Toggles automatic `-12 dB` ducking while the teacher is speaking.
  void setAutoDuckOnTeacherVoice(bool enabled) {
    if (enabled == duckController.autoDuckEnabled) return;
    duckController.setAutoDuckEnabled(enabled);
    onAmbientAudioChanged?.call(_ambientPreset, effectiveAmbientGain);
    _notifyAndPersist();
  }

  /// Signals whether teacher TTS/voice is currently active.
  void setTeacherVoiceActive(bool active) {
    if (active == duckController.teacherVoiceActive) return;
    duckController.setTeacherVoiceActive(active);
    onAmbientAudioChanged?.call(_ambientPreset, effectiveAmbientGain);
    notifyListeners();
  }

  /// Synthesizes a seamlessly loopable PCM16 WAV buffer for the active ambient
  /// preset at [effectiveAmbientGain], or returns `null` when soundscape is off.
  Uint8List? synthesizeCurrentAmbientWav({
    int sampleRate = EduAmbientSynthesizer.defaultSampleRate,
    double durationSeconds = EduAmbientSynthesizer.defaultLoopDurationSeconds,
    int seed = EduAmbientSynthesizer.defaultSeed,
  }) {
    if (_ambientPreset.isSilent) return null;
    return _synthesizer.synthesizeWav(
      _ambientPreset,
      sampleRate: sampleRate,
      durationSeconds: durationSeconds,
      seed: seed,
      gain: effectiveAmbientGain,
    );
  }

  /// Serializes timer state, ambient preferences, and session history to JSON.
  Map<String, dynamic> toJson() => {
    'version': 1,
    'preset': _preset.name,
    'customFocusMinutes': _customFocusMinutes,
    'phase': _phase.name,
    'isPaused': _isPaused,
    'totalPhaseSeconds': _totalPhaseSeconds,
    'remainingSeconds': _remainingSeconds,
    'elapsedFocusSeconds': _elapsedFocusSeconds,
    if (_currentSessionStartedAt != null) 'currentSessionStartedAt': _currentSessionStartedAt!.toIso8601String(),
    'activeSubject': _activeSubject,
    'autoStartBreak': _autoStartBreak,
    'ambientPreset': _ambientPreset.name,
    'ambientVolume': duckController.baseVolume,
    'autoDuckOnTeacherVoice': duckController.autoDuckEnabled,
    'history': [for (final record in _history) record.toJson()],
  };

  String toJsonString() => jsonEncode(toJson());

  /// Restores controller state and session history from a decoded JSON map.
  void restoreFromJson(Map<String, dynamic> json) {
    _cancelTicker();
    _preset = EduFocusPreset.fromNameOrDefault(json['preset']?.toString());
    final rawCustom = (json['customFocusMinutes'] as num?)?.toInt();
    if (rawCustom != null) {
      _customFocusMinutes = rawCustom.clamp(EduFocusPreset.minCustomMinutes, EduFocusPreset.maxCustomMinutes);
    }
    _phase = EduFocusPhase.fromNameOrDefault(json['phase']?.toString());
    _isPaused = json['isPaused'] == true;
    final defaultTotal = _phase == EduFocusPhase.shortBreak ? currentBreakDurationSeconds : currentFocusDurationSeconds;
    _totalPhaseSeconds = ((json['totalPhaseSeconds'] as num?)?.toInt() ?? defaultTotal).clamp(1, 24 * 3600);
    _remainingSeconds = ((json['remainingSeconds'] as num?)?.toInt() ?? _totalPhaseSeconds).clamp(
      0,
      _totalPhaseSeconds,
    );
    _elapsedFocusSeconds = ((json['elapsedFocusSeconds'] as num?)?.toInt() ?? 0).clamp(0, _totalPhaseSeconds);
    final startedRaw = json['currentSessionStartedAt']?.toString();
    _currentSessionStartedAt = startedRaw != null ? DateTime.tryParse(startedRaw) : null;
    _activeSubject = _normalizeSubject(json['activeSubject']?.toString() ?? defaultSubject);
    if (json['autoStartBreak'] is bool) {
      _autoStartBreak = json['autoStartBreak'] as bool;
    }
    _ambientPreset = EduAmbientPreset.fromNameOrDefault(json['ambientPreset']?.toString());
    final rawVolume = (json['ambientVolume'] as num?)?.toDouble();
    if (rawVolume != null) {
      duckController.setBaseVolume(rawVolume);
    }
    if (json['autoDuckOnTeacherVoice'] is bool) {
      duckController.setAutoDuckEnabled(json['autoDuckOnTeacherVoice'] as bool);
    }
    duckController.commitTransition();

    _history.clear();
    final rawHistory = json['history'];
    if (rawHistory is List) {
      for (final item in rawHistory) {
        if (item is Map) {
          _history.add(EduFocusSessionRecord.fromJson(Map<String, dynamic>.from(item)));
        }
      }
      if (_history.length > maxHistoryRecords) {
        _history.removeRange(0, _history.length - maxHistoryRecords);
      }
    }

    if (isRunning) {
      _startTickerIfEnabled();
    }
    notifyListeners();
  }

  /// Restores state from a JSON string; ignores malformed payloads gracefully.
  void restoreFromJsonString(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        restoreFromJson(decoded);
      } else if (decoded is Map) {
        restoreFromJson(Map<String, dynamic>.from(decoded));
      }
    } on FormatException {
      // Ignore corrupt persistence payloads and keep clean defaults.
    }
  }

  void _appendHistory(EduFocusSessionRecord record) {
    _history.add(record);
    if (_history.length > maxHistoryRecords) {
      _history.removeRange(0, _history.length - maxHistoryRecords);
    }
  }

  String _nextRecordId() => 'focus_${_clock().microsecondsSinceEpoch}_${++_recordSequence}';

  void _startTickerIfEnabled() {
    if (!_autoStartTicker || _disposed) return;
    _cancelTicker();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => tick());
  }

  void _cancelTicker() {
    _ticker?.cancel();
    _ticker = null;
  }

  void _notifyAndPersist() {
    if (_disposed) return;
    notifyListeners();
    final store = _persistence;
    if (store != null) {
      final payload = toJsonString();
      final next = _persistQueue.then((_) => store.write(payload), onError: (_) => store.write(payload));
      _persistQueue = next.catchError((Object _) {});
      unawaited(_persistQueue);
    }
  }

  static String _normalizeSubject(String raw) {
    final trimmed = raw.trim();
    return trimmed.isEmpty ? defaultSubject : trimmed;
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelTicker();
    super.dispose();
  }
}
