// 朗读: one reply read aloud at a time, from the button under it (主对话) or
// its menu (酒馆). Tapping the one being read stops it; starting another,
// sending a message, or leaving the conversation stops it too.

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../companion/companion_voice.dart';
import '../companion/companion_voice_source.dart';
import '../diagnostics/secret_mask.dart' show maskSecrets;
import 'deepseek_speech.dart';
import 'edge_tts.dart';
import 'speech_audio.dart';
import 'speech_out.dart';
import 'speech_settings.dart';

/// Optional WebSocket connector override used by [ReadAloudController.prefetch]
/// (defaults to `null`, which connects via the standard Edge TTS socket).
final edgeTtsPrefetchConnectorProvider = Provider<EdgeTtsConnector?>((ref) => null);

enum ReadAloudPhase { idle, loading, playing }

class ReadAloudState {
  const ReadAloudState({
    this.id,
    this.completedId,
    this.phase = ReadAloudPhase.idle,
    this.playbackRate = 1.0,
    this.elapsedMs = 0,
    this.activeBoundaries = const [],
    this.boundariesComplete = false,
  });

  /// The reply being read (its message id), or null.
  final String? id;

  /// Set only on the transition to idle after a whole utterance played.
  /// Cancellation, replacement and failures must not advance a lecture.
  final String? completedId;
  final ReadAloudPhase phase;

  /// Playback speed multiplier (`0.75..1.5`, default `1.0`).
  final double playbackRate;

  /// Elapsed playback time in milliseconds while [phase] is [ReadAloudPhase.playing].
  final int elapsedMs;

  /// Edge word timings for chunks whose native playback has started.
  final List<EdgeWordBoundary> activeBoundaries;

  /// True once all word boundaries for the active utterance are known (including
  /// non-Edge engines such as system/DeepSeek TTS that never emit word timings,
  /// or Edge TTS after every chunk has resolved).
  final bool boundariesComplete;

  ReadAloudPhase phaseOf(String messageId) => messageId == id ? phase : ReadAloudPhase.idle;

  ReadAloudState copyWith({
    String? id,
    bool clearId = false,
    ReadAloudPhase? phase,
    double? playbackRate,
    int? elapsedMs,
    List<EdgeWordBoundary>? activeBoundaries,
    bool? boundariesComplete,
  }) => ReadAloudState(
    id: clearId ? null : (id ?? this.id),
    phase: phase ?? this.phase,
    playbackRate: playbackRate ?? this.playbackRate,
    elapsedMs: elapsedMs ?? this.elapsedMs,
    activeBoundaries: activeBoundaries ?? this.activeBoundaries,
    boundariesComplete: boundariesComplete ?? this.boundariesComplete,
  );
}

class ReadAloudController extends Notifier<ReadAloudState> {
  static const playbackRatePrefKey = 'speech_read_aloud_rate_v1';
  static const defaultPrefetchMaxChunks = 6;

  SpeechOut? _out;

  /// Goes up with every start and stop: a start that waited across one gives up.
  int _run = 0;
  StreamSubscription<SpeechOutEvent>? _sub;
  Timer? _ticker;
  Stopwatch? _playClock;
  List<String> _activeChunks = const [];
  final Map<int, int> _chunkStartMs = {};
  final Set<int> _fallbackChunkIndices = {};
  final Set<int> _settledWithoutStartChunks = {};
  String? _activeEdgeVoice;
  String? _activeEdgeRate;
  bool _waitingForBoundaryCache = false;
  bool _modifiedEdgeDefaultSpeed = false;
  bool _hasUserSetPlaybackRate = false;
  int _rateWriteSerial = 0;
  Future<void> _loadedRate = Future<void>.value();
  Future<void> _rateWriteChain = Future<void>.value();
  final Map<String, Future<void>> _prefetchInFlight = {};

  static double _clampPlaybackRate(double rate) =>
      rate.isFinite ? rate.clamp(0.75, 1.5).toDouble() : 1.0;

  /// Identifies one read across loading, rate changes and playback ticks.
  /// Different pages can start successive reads of the same message ID.
  int? get activeRun => state.id == null ? null : _run;

  @override
  ReadAloudState build() {
    _hasUserSetPlaybackRate = false;
    _rateWriteSerial = 0;
    _rateWriteChain = Future<void>.value();
    _loadedRate = _loadSavedPlaybackRate();
    ref.onDispose(() {
      _stopTicker();
      _out?.stop();
      unawaited(_sub?.cancel());
      _prefetchInFlight.clear();
      if (_modifiedEdgeDefaultSpeed) {
        setEdgeTtsDefaultSpeed(1.0);
        _modifiedEdgeDefaultSpeed = false;
      }
    });
    return const ReadAloudState();
  }

  Future<void> _loadSavedPlaybackRate() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getDouble(playbackRatePrefKey);
      if (!ref.mounted || _hasUserSetPlaybackRate || saved == null || !saved.isFinite) {
        return;
      }
      final clamped = _clampPlaybackRate(saved);
      if (clamped == state.playbackRate) return;
      state = state.copyWith(playbackRate: clamped);
      ref.read(speechSpeakerProvider).speechRate = clamped;
      final hasInFlightEdgeUtterance =
          _activeEdgeRate != null || state.phase == ReadAloudPhase.loading;
      if (!hasInFlightEdgeUtterance) {
        _modifiedEdgeDefaultSpeed = true;
        setEdgeTtsDefaultSpeed(clamped);
      }
    } on Object {
      // Headless/test environments without SharedPreferences keep the 1.0x default.
    }
  }

  void _queuePersistPlaybackRate(double rate) {
    final serial = ++_rateWriteSerial;
    _rateWriteChain = _rateWriteChain.then((_) async {
      if (serial != _rateWriteSerial) return;
      try {
        final prefs = await SharedPreferences.getInstance();
        if (serial != _rateWriteSerial) return;
        await prefs.setDouble(playbackRatePrefKey, rate);
      } on Object {
        // Best-effort persistence: never fail playback when storage is unavailable.
      }
    });
  }

  /// Waits for persisted playback rate hydration and returns the active rate.
  Future<double> readyPlaybackRate() async {
    await _loadedRate;
    return state.playbackRate;
  }

  @visibleForTesting
  Future<void> flushPlaybackRatePersistence() => _rateWriteChain;

  ReadAloudState _idleState({String? completedId}) =>
      ReadAloudState(playbackRate: state.playbackRate, completedId: completedId);

  /// Updates the read-aloud speed multiplier (clamped to `0.75..1.5`).
  ///
  /// Applies immediately to subsequent Edge TTS fetches, prefetches, and
  /// native system TTS utterances while keeping any in-flight Edge utterance
  /// pinned to the rate it started with so mid-utterance boundary cache lookups
  /// remain consistent. Persists exclusively under [playbackRatePrefKey].
  void setPlaybackRate(double rate) {
    final clamped = _clampPlaybackRate(rate);
    final firstOverride = !_hasUserSetPlaybackRate;
    _hasUserSetPlaybackRate = true;
    _modifiedEdgeDefaultSpeed = true;
    ref.read(speechSpeakerProvider).speechRate = clamped;
    final hasInFlightEdgeUtterance =
        _activeEdgeRate != null || state.phase == ReadAloudPhase.loading;
    if (!hasInFlightEdgeUtterance) {
      setEdgeTtsDefaultSpeed(clamped);
    }
    final changed = state.playbackRate != clamped;
    if (changed) {
      state = state.copyWith(playbackRate: clamped);
    }
    if (changed || firstOverride) {
      _queuePersistPlaybackRate(clamped);
    }
  }

  // Markdown can both damage a recognizable token and join fragments into one.
  static String _speechText(String markdown) => maskSecrets(speakable(maskSecrets(markdown, mark: '')), mark: '');

  /// Silently pre-synthesizes up to [maxChunks] chunks of [markdown] for
  /// [messageId] into [edgeTtsCache] when the active voice source is
  /// [CompanionVoiceSource.edge].
  ///
  /// Masks credentials before sending externally, deduplicates in-flight
  /// requests, cancels immediately if playback starts, stops, or changes speed,
  /// and swallows all network/synthesis errors.
  Future<void> prefetch(
    String messageId,
    String markdown, {
    int maxChunks = defaultPrefetchMaxChunks,
  }) async {
    if (!ref.mounted || maxChunks <= 0) return;
    final text = _speechText(markdown);
    if (text.isEmpty) return;

    final prefetchRun = _run;
    await _loadedRate;
    if (!ref.mounted || _run != prefetchRun) return;
    final prefetchRate = state.playbackRate;

    final CompanionVoiceSettings settings;
    try {
      settings = await ref.read(speechVoiceSettingsProvider.notifier).ready();
    } on Object {
      return;
    }
    if (!ref.mounted ||
        _run != prefetchRun ||
        state.playbackRate != prefetchRate ||
        settings.source != CompanionVoiceSource.edge ||
        isEdgeTtsCircuitOpen()) {
      return;
    }

    final rate = edgeTtsRateForSpeed(prefetchRate);
    final chunks = _chunkForEdge(text);
    if (chunks.isEmpty) return;
    final targetChunks = chunks.take(maxChunks).toList(growable: false);

    final dedupKey = '$prefetchRun|$messageId|${settings.edgeVoice}|$rate|${targetChunks.length}|$text';
    final existing = _prefetchInFlight[dedupKey];
    if (existing != null) {
      await existing;
      return;
    }

    final connector = ref.read(edgeTtsPrefetchConnectorProvider);
    final task = () async {
      for (final chunk in targetChunks) {
        if (!ref.mounted ||
            _run != prefetchRun ||
            state.playbackRate != prefetchRate ||
            isEdgeTtsCircuitOpen()) {
          break;
        }
        await prefetchEdgeTts(
          chunk,
          voice: settings.edgeVoice,
          rate: rate,
          connect: connector,
        );
      }
    }();

    _prefetchInFlight[dedupKey] = task;
    try {
      await task;
    } on Object {
      // Prefetch is strictly best-effort and must never surface errors.
    } finally {
      if (identical(_prefetchInFlight[dedupKey], task)) {
        _prefetchInFlight.remove(dedupKey);
      }
    }
  }

  /// Reads [markdown] (the reply [messageId]) aloud, or stops it when it is
  /// the one being read. [onError] hears why it could not.
  Future<void> toggle(String messageId, String markdown, {void Function(Object error)? onError}) async {
    final reading = state.id;
    stop();
    if (reading == messageId) return;
    final text = _speechText(markdown);
    if (text.isEmpty) {
      onError?.call(const DeepSeekSpeechError(DeepSeekSpeechFailure.rejected));
      return;
    }
    final run = ++_run;
    state = ReadAloudState(
      id: messageId,
      phase: ReadAloudPhase.loading,
      playbackRate: state.playbackRate,
    );
    // Wait for persisted speed and chosen voice before starting playback.
    await _loadedRate;
    if (run != _run || !ref.mounted) return;
    final utteranceRate = state.playbackRate;
    final settings = await ref.read(speechVoiceSettingsProvider.notifier).ready();
    if (run != _run || !ref.mounted) return;
    // Keep Edge cache keys pinned, but honor speed changes during settings
    // loading for the system voice, including fallback from Edge.
    final speaker = ref.read(speechSpeakerProvider)..speechRate = state.playbackRate;
    if (settings.source != CompanionVoiceSource.deepseek && !await speaker.ready(settings)) {
      if (run != _run || !ref.mounted) return;
      state = _idleState();
      if (_modifiedEdgeDefaultSpeed) setEdgeTtsDefaultSpeed(state.playbackRate);
      onError?.call(const ReadAloudNotSetUp());
      return;
    }
    if (run != _run || !ref.mounted) return;
    if (settings.source == CompanionVoiceSource.edge) {
      _modifiedEdgeDefaultSpeed = true;
      setEdgeTtsDefaultSpeed(utteranceRate);
      _activeChunks = _chunkForEdge(text);
      _activeEdgeVoice = settings.edgeVoice;
      _activeEdgeRate = edgeTtsRateForSpeed(utteranceRate);
    } else {
      _activeChunks = const [];
      _activeEdgeVoice = null;
      _activeEdgeRate = null;
      if (_modifiedEdgeDefaultSpeed) setEdgeTtsDefaultSpeed(state.playbackRate);
    }
    final out = speechOutFor(
      settings,
      deepseek: ref.read(deepSeekSpeechProvider),
      audio: ref.read(speechAudioProvider),
      speaker: speaker,
      gap: ref.read(deepSeekSpeechGapProvider),
    );
    _out = out;
    _sub = out.events.listen((event) {
      if (!identical(_out, out)) return;
      switch (event) {
        case SpeechOutStarted():
          // A system fallback applies only to its chunk. Later chunks may still play via Edge.
          _startTicker(messageId);
        case SpeechOutChunkStarted(:final chunkIndex, :final fallback):
          _onChunkStarted(messageId, chunkIndex, fallback: fallback);
        case SpeechOutChunkFallback(:final chunkIndex, :final settled):
          _onChunkFallback(messageId, chunkIndex, settled: settled);
        case SpeechOutDone(:final natural):
          _clear(out, completedId: natural ? messageId : null);
        case SpeechOutFailed(:final error):
          _clear(out);
          onError?.call(error);
        case SpeechOutLevel():
          break;
      }
    });
    out
      ..add(text)
      ..finish();
  }

  static List<String> _chunkForEdge(String text) => chunkForSpeakerOut(text);

  static bool _sameBoundaries(List<EdgeWordBoundary> a, List<EdgeWordBoundary> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  (List<EdgeWordBoundary>, bool) _collectActiveBoundaries() {
    final voice = _activeEdgeVoice;
    final rate = _activeEdgeRate;
    if (voice == null || rate == null || _activeChunks.isEmpty) {
      return (const [], true);
    }
    final merged = <EdgeWordBoundary>[];
    // Unstarted chunks have their own event. Only a cache miss needs a ticker retry.
    _waitingForBoundaryCache = false;
    for (var i = 0; i < _activeChunks.length; i++) {
      // A prefetch cannot predict the handoff gap. Once a cue fires it cannot be retimed.
      final chunkShiftMs = _chunkStartMs[i];
      if (chunkShiftMs == null || _fallbackChunkIndices.contains(i)) continue;
      final chunk = _activeChunks[i];
      final key = EdgeTtsCache.keyFor(voice: voice, rate: rate, text: chunk);
      final hit = edgeTtsCache.peek(key);
      if (hit == null) {
        _waitingForBoundaryCache = true;
        continue;
      }
      for (final b in hit.boundaries) {
        merged.add(
          EdgeWordBoundary(
            offsetMs: b.offsetMs + chunkShiftMs,
            durationMs: b.durationMs,
            text: b.text,
          ),
        );
      }
    }
    final resolvedChunks = _chunkStartMs.length + _settledWithoutStartChunks.length;
    final complete = !_waitingForBoundaryCache && resolvedChunks == _activeChunks.length;
    return (List<EdgeWordBoundary>.unmodifiable(merged), complete);
  }

  void _onChunkFallback(String messageId, int chunkIndex, {bool settled = false}) {
    if (chunkIndex < 0 || chunkIndex >= _activeChunks.length) return;
    _fallbackChunkIndices.add(chunkIndex);
    if (settled && !_chunkStartMs.containsKey(chunkIndex)) {
      _settledWithoutStartChunks.add(chunkIndex);
      _refreshBoundaries(messageId);
      return;
    }
    if (_chunkStartMs.containsKey(chunkIndex)) _refreshBoundaries(messageId);
  }

  void _onChunkStarted(String messageId, int chunkIndex, {bool fallback = false}) {
    if (chunkIndex < 0 || chunkIndex >= _activeChunks.length) return;
    // Chunk 0 defines t=0 of the utterance clock; later chunks anchor to real elapsed playback time.
    final nowMs = chunkIndex == 0 ? 0 : (_playClock?.elapsedMilliseconds ?? 0);
    _settledWithoutStartChunks.remove(chunkIndex);
    _chunkStartMs.putIfAbsent(chunkIndex, () => nowMs);
    if (fallback) _fallbackChunkIndices.add(chunkIndex);
    _refreshBoundaries(messageId);
  }

  void _refreshBoundaries(String messageId) {
    if (!ref.mounted || state.phase != ReadAloudPhase.playing || state.id != messageId) return;
    final (updated, done) = _collectActiveBoundaries();
    if (!_sameBoundaries(updated, state.activeBoundaries) || done != state.boundariesComplete) {
      state = state.copyWith(
        elapsedMs: _playClock?.elapsedMilliseconds ?? state.elapsedMs,
        activeBoundaries: updated,
        boundariesComplete: done,
      );
    }
  }

  void _startTicker(String messageId) {
    _ticker?.cancel();
    _ticker = null;
    _playClock?.stop();
    final clockHandle = clock.stopwatch()..start();
    _playClock = clockHandle;
    final (initialBoundaries, complete) = _collectActiveBoundaries();
    state = ReadAloudState(
      id: messageId,
      phase: ReadAloudPhase.playing,
      playbackRate: state.playbackRate,
      elapsedMs: 0,
      activeBoundaries: initialBoundaries,
      boundariesComplete: complete,
    );
    _ticker = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (!ref.mounted || state.phase != ReadAloudPhase.playing || state.id != messageId) {
        _stopTicker();
        return;
      }
      final (boundaries, done) = _waitingForBoundaryCache
          ? _collectActiveBoundaries()
          : (state.activeBoundaries, state.boundariesComplete);
      state = state.copyWith(
        elapsedMs: clockHandle.elapsedMilliseconds,
        activeBoundaries: _sameBoundaries(boundaries, state.activeBoundaries) ? state.activeBoundaries : boundaries,
        boundariesComplete: done,
      );
    });
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
    _playClock?.stop();
    _playClock = null;
    _activeChunks = const [];
    _chunkStartMs.clear();
    _fallbackChunkIndices.clear();
    _settledWithoutStartChunks.clear();
    _activeEdgeVoice = null;
    _activeEdgeRate = null;
    _waitingForBoundaryCache = false;
  }

  void _clear(SpeechOut out, {String? completedId}) {
    if (!identical(_out, out)) return;
    _stopTicker();
    _out = null;
    unawaited(_sub?.cancel());
    _sub = null;
    state = _idleState(completedId: completedId);
    if (_modifiedEdgeDefaultSpeed) setEdgeTtsDefaultSpeed(state.playbackRate);
  }

  /// Stops reading when what is being read is one [reading] owns (a page closing).
  void stopWhere(bool Function(String id) reading) {
    // Called just after a page closes, by when the whole app may have gone.
    if (!ref.mounted) return;
    final id = state.id;
    if (id != null && reading(id)) stop();
  }

  /// Silence: nothing is read any more.
  void stop() {
    _run++;
    _stopTicker();
    final out = _out;
    _out = null;
    unawaited(_sub?.cancel());
    _sub = null;
    out?.stop();
    if (state.id != null ||
        state.phase != ReadAloudPhase.idle ||
        state.elapsedMs != 0 ||
        state.activeBoundaries.isNotEmpty ||
        state.boundariesComplete) {
      state = _idleState();
    }
    if (_modifiedEdgeDefaultSpeed) setEdgeTtsDefaultSpeed(state.playbackRate);
  }
}

/// The chosen voice isn't filled in (a key, an address).
class ReadAloudNotSetUp implements Exception {
  const ReadAloudNotSetUp();
}

final readAloudProvider = NotifierProvider<ReadAloudController, ReadAloudState>(ReadAloudController.new);
