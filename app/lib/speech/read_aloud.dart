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
    int? audioDurationMs,
    this.activeBoundaries = const [],
    List<EdgeWordBoundary>? playbackBoundaries,
    this.boundariesComplete = false,
    this.hasFinalBoundary = true,
  }) : playbackBoundaries = playbackBoundaries ?? activeBoundaries,
       // ignore: prefer_initializing_formals
       _audioDurationMs = audioDurationMs;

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

  /// Native-start timestamps, including handoff gaps, for existing consumers.
  /// Compare [playbackBoundaries] with [elapsedMs] for playback-driven UI.
  final List<EdgeWordBoundary> activeBoundaries;

  /// Timings on the same media clock as [elapsedMs], excluding buffering.
  final List<EdgeWordBoundary> playbackBoundaries;

  /// A final chunk spoken by the system can complete the boundary lookup
  /// without providing an ending timestamp for the utterance.
  final bool hasFinalBoundary;
  final int? _audioDurationMs;

  int? get audioDurationMs {
    final explicit = _audioDurationMs;
    if (explicit != null && explicit > 0) return explicit;
    if (!boundariesComplete || !hasFinalBoundary) return null;
    var maxEnd = 0;
    for (final b in playbackBoundaries) {
      if (b.endMs > maxEnd) maxEnd = b.endMs;
    }
    return maxEnd > 0 ? maxEnd : null;
  }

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
    int? audioDurationMs,
    bool clearAudioDuration = false,
    List<EdgeWordBoundary>? activeBoundaries,
    List<EdgeWordBoundary>? playbackBoundaries,
    bool? hasFinalBoundary,
    bool? boundariesComplete,
  }) => ReadAloudState(
    id: clearId ? null : (id ?? this.id),
    phase: phase ?? this.phase,
    playbackRate: playbackRate ?? this.playbackRate,
    elapsedMs: elapsedMs ?? this.elapsedMs,
    audioDurationMs: clearAudioDuration ? null : (audioDurationMs ?? _audioDurationMs),
    activeBoundaries: activeBoundaries ?? this.activeBoundaries,
    playbackBoundaries: playbackBoundaries ?? activeBoundaries ?? this.playbackBoundaries,
    hasFinalBoundary: hasFinalBoundary ?? this.hasFinalBoundary,
    boundariesComplete: boundariesComplete ?? this.boundariesComplete,
  );
}

class ReadAloudController extends Notifier<ReadAloudState> {
  static const playbackRatePrefKey = 'speech_read_aloud_rate_v1';
  static const defaultPrefetchMaxChunks = 6;

  /// Hard cap on concurrent in-flight prefetch tasks so rapid step navigation
  /// cannot accumulate unbounded background tasks or WebSocket handshakes.
  static const maxConcurrentPrefetches = 4;

  SpeechOut? _out;

  /// Goes up with every start and stop: a start that waited across one gives up.
  int _run = 0;

  /// Monotonic prefetch generation epoch incremented on stop, rate change,
  /// utterance switch, and explicit cancellation so stale prefetches never
  /// outlive a step switch or leak stale audio into [edgeTtsCache].
  int _prefetchEpoch = 0;
  StreamSubscription<SpeechOutEvent>? _sub;
  StreamSubscription<SpeechPlaybackPosition>? _positionSub;
  Timer? _ticker;
  Stopwatch? _playClock;
  List<String> _activeChunks = const [];
  final Map<int, ({int wall, int playback, int? duration})> _chunkStartMs = {};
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
  final _prefetchInFlight = <
    ({int epoch, int run, String id, String text, int limit, bool singleClip}),
    ({Completer<void> cancel, Future<void> done})
  >{};
  final _handoffPrefetchCancels = <int, List<({String id, String text, bool singleClip, Completer<void> cancel})>>{};

  /// Whether [messageId] belongs to whiteboard step playback or prefetch,
  /// scoping single-clip chunking strictly to board narration.
  static bool isBoardMessageId(String messageId) =>
      messageId.startsWith('edu_board:') || messageId.contains(':edu_board:');

  static double _clampPlaybackRate(double rate) =>
      rate.isFinite ? rate.clamp(0.75, 1.5).toDouble() : 1.0;

  static void _completeCancel(Completer<void> cancel) {
    if (!cancel.isCompleted) cancel.complete();
  }

  /// Identifies one read across loading, rate changes and playback ticks.
  /// Different pages can start successive reads of the same message ID.
  int? get activeRun => state.id == null ? null : _run;

  @visibleForTesting
  int get debugPrefetchEpoch => _prefetchEpoch;

  @visibleForTesting
  int get debugActivePrefetchCount => _prefetchInFlight.length;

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
      _cancelAllPrefetchTasks(bumpEpoch: true);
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
      _cancelAllPrefetchTasks(bumpEpoch: true);
    }
    if (changed || firstOverride) {
      _queuePersistPlaybackRate(clamped);
    }
  }

  // Markdown can both damage a recognizable token and join fragments into one.
  static String _speechText(String markdown) => maskSecrets(speakable(maskSecrets(markdown, mark: '')), mark: '');

  void _cancelAllPrefetchTasks({bool bumpEpoch = false}) {
    if (bumpEpoch) _prefetchEpoch++;
    for (final task in _prefetchInFlight.values) {
      _completeCancel(task.cancel);
    }
    _prefetchInFlight.clear();
    for (final entries in _handoffPrefetchCancels.values) {
      for (final entry in entries) {
        _completeCancel(entry.cancel);
      }
    }
    _handoffPrefetchCancels.clear();
  }

  void _detachPrefetchesForHandoff(String preserveText, {required int ownerRun, required bool singleClip}) {
    _prefetchEpoch++;
    final preserved = <({String id, String text, bool singleClip, Completer<void> cancel})>[];
    for (final entries in _handoffPrefetchCancels.values) {
      for (final entry in entries) {
        if (entry.text == preserveText && entry.singleClip == singleClip && !entry.cancel.isCompleted) {
          preserved.add(entry);
        } else {
          _completeCancel(entry.cancel);
        }
      }
    }
    _handoffPrefetchCancels.clear();
    _prefetchInFlight.removeWhere((key, task) {
      if (key.text == preserveText && key.singleClip == singleClip && !task.cancel.isCompleted) {
        preserved.add((id: key.id, text: key.text, singleClip: key.singleClip, cancel: task.cancel));
      } else {
        _completeCancel(task.cancel);
      }
      return true;
    });
    if (preserved.isNotEmpty) {
      _handoffPrefetchCancels[ownerRun] = preserved;
    }
  }

  void _releaseHandoffForRun(int run) {
    final entries = _handoffPrefetchCancels.remove(run);
    if (entries == null) return;
    for (final entry in entries) {
      _completeCancel(entry.cancel);
    }
  }

  /// Silently pre-synthesizes up to [maxChunks] chunks of [markdown] for
  /// [messageId] into [edgeTtsCache] when the active voice source is
  /// [CompanionVoiceSource.edge].
  ///
  /// Masks credentials before sending externally, deduplicates in-flight
  /// requests, enforces a bounded in-flight registry and monotonic epoch guard,
  /// cancels immediately if playback stops, switches text, or changes speed,
  /// and swallows all network/synthesis errors.
  Future<void> prefetch(
    String messageId,
    String markdown, {
    int maxChunks = defaultPrefetchMaxChunks,
  }) async {
    if (!ref.mounted || maxChunks <= 0) return;
    final text = _speechText(markdown);
    if (text.isEmpty) return;

    final epoch = _prefetchEpoch;
    final run = _run;
    final singleClip = isBoardMessageId(messageId);
    final key = (epoch: epoch, run: run, id: messageId, text: text, limit: maxChunks, singleClip: singleClip);
    final existing = _prefetchInFlight[key];
    if (existing != null) return existing.done;

    // Enforce bounded in-memory prefetch tracking by cancelling the oldest task.
    while (_prefetchInFlight.length >= maxConcurrentPrefetches) {
      final oldestKey = _prefetchInFlight.keys.first;
      final oldest = _prefetchInFlight.remove(oldestKey);
      if (oldest != null) _completeCancel(oldest.cancel);
    }

    // Register before waiting for preferences. A reset can revoke this
    // particular prefetch even after its parent utterance ended naturally.
    final cancel = Completer<void>();
    final task = _prefetchChunks(text, maxChunks, run, epoch, cancel, preferSingleClip: singleClip);
    _prefetchInFlight[key] = (cancel: cancel, done: task);
    try {
      await task;
    } finally {
      if (identical(_prefetchInFlight[key]?.cancel, cancel)) _prefetchInFlight.remove(key);
    }
  }

  /// Withdraw only this consumer of a potentially shared Edge synthesis.
  void cancelPrefetch(String messageId) {
    _handoffPrefetchCancels.removeWhere((_, entries) {
      entries.removeWhere((entry) {
        if (entry.id != messageId) return false;
        _completeCancel(entry.cancel);
        return true;
      });
      return entries.isEmpty;
    });
    _prefetchInFlight.removeWhere((key, task) {
      if (key.id != messageId) return false;
      _completeCancel(task.cancel);
      return true;
    });
  }

  Future<void> _prefetchChunks(
    String text,
    int limit,
    int run,
    int epoch,
    Completer<void> cancel, {
    required bool preferSingleClip,
  }) async {
    bool current() => !cancel.isCompleted && ref.mounted && _run == run && _prefetchEpoch == epoch;
    await _loadedRate;
    if (!current()) return;
    final speed = state.playbackRate;
    try {
      final settings = await ref.read(speechVoiceSettingsProvider.notifier).ready();
      if (!current() || settings.source != CompanionVoiceSource.edge) return;
      final connector = ref.read(edgeTtsPrefetchConnectorProvider);
      for (final chunk in _chunkForEdge(text, preferSingleClip: preferSingleClip).take(limit)) {
        if (!current() || state.playbackRate != speed || isEdgeTtsCircuitOpen()) break;
        await fetchEdgeTtsWithTimings(
          chunk,
          voice: settings.edgeVoice,
          rate: edgeTtsRateForSpeed(speed),
          connect: connector,
          cancel: cancel.future,
        );
      }
    } on Object {
      // Prefetch is strictly best-effort and must never surface errors.
    }
  }

  /// Reads [markdown] (the reply [messageId]) aloud, or stops it when it is
  /// the one being read. [onError] hears why it could not.
  Future<void> toggle(
    String messageId,
    String markdown, {
    void Function(Object error)? onError,
  }) async {
    final reading = state.id;
    if (reading == messageId) {
      stop();
      return;
    }
    final text = _speechText(markdown);
    if (text.isEmpty) {
      stop();
      onError?.call(const DeepSeekSpeechError(DeepSeekSpeechFailure.rejected));
      return;
    }
    final singleClipPreferred = isBoardMessageId(messageId);
    // Preserve any in-flight prefetch for the exact same text across settings
    // awaits so SpeakerOut adopts its active Edge TTS WebSocket without opening
    // a duplicate handshake, while cancelling stale prefetches immediately.
    final run = _stopPlayback(preservePrefetchText: text, preserveSingleClip: singleClipPreferred);
    state = ReadAloudState(
      id: messageId,
      phase: ReadAloudPhase.loading,
      playbackRate: state.playbackRate,
    );
    try {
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
        _activeChunks = _chunkForEdge(text, preferSingleClip: singleClipPreferred);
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
        // Native PCM ticks count heard samples, even when synthesis stalls.
        levels: settings.source == CompanionVoiceSource.deepseek,
        preferSingleClip: singleClipPreferred,
        gap: ref.read(deepSeekSpeechGapProvider),
      );
      _out = out;
      // A position event's duration can describe only the current clip or the
      // PCM written so far. Multi-clip Edge totals use the final chunk's media position.
      final singleClip = settings.source != CompanionVoiceSource.deepseek &&
          (settings.source == CompanionVoiceSource.edge
                  ? _activeChunks
                  : chunkForSpeakerOut(text, preferSingleClip: singleClipPreferred))
              .length ==
              1;
      _positionSub = out.playbackPosition?.listen((sample) {
        if (!ref.mounted || !identical(_out, out) || state.phase != ReadAloudPhase.playing) return;
        final elapsed = sample.positionMs > state.elapsedMs ? sample.positionMs : state.elapsedMs;
        final duration = singleClip && (sample.durationMs ?? 0) > 0 ? sample.durationMs : null;
        if (elapsed == state.elapsedMs && (duration == null || duration == state.audioDurationMs)) return;
        state = state.copyWith(elapsedMs: elapsed, audioDurationMs: duration);
      });
      _sub = out.events.listen((event) {
        if (!identical(_out, out)) return;
        switch (event) {
          case SpeechOutStarted():
            // A system fallback applies only to its chunk. Later chunks may still play via Edge.
            _startTicker(messageId);
          case SpeechOutChunkStarted(:final chunkIndex, :final fallback, :final positionMs, :final durationMs):
            _onChunkStarted(messageId, chunkIndex, fallback: fallback, positionMs: positionMs, durationMs: durationMs);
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
    } finally {
      _releaseHandoffForRun(run);
    }
  }

  static List<String> _chunkForEdge(String text, {bool preferSingleClip = false}) =>
      chunkForSpeakerOut(text, preferSingleClip: preferSingleClip);

  static bool _sameBoundaries(List<EdgeWordBoundary> a, List<EdgeWordBoundary> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _refreshBoundaries(String messageId) {
    if (!ref.mounted || state.phase != ReadAloudPhase.playing || state.id != messageId) return;
    final voice = _activeEdgeVoice;
    final rate = _activeEdgeRate;
    if (voice == null || rate == null || _activeChunks.isEmpty) return;
    final merged = <EdgeWordBoundary>[];
    final playback = <EdgeWordBoundary>[];
    var hasFinalBoundary = false;
    int? finalClipEndMs;
    // Unstarted chunks have their own event. Only a cache miss needs a ticker retry.
    _waitingForBoundaryCache = false;
    for (var i = 0; i < _activeChunks.length; i++) {
      // A prefetch cannot predict the handoff gap. Once a cue fires it cannot be retimed.
      final chunkShiftMs = _chunkStartMs[i];
      if (chunkShiftMs == null || _fallbackChunkIndices.contains(i)) continue;
      final chunk = _activeChunks[i];
      final key = EdgeTtsCache.keyFor(voice: voice, rate: rate, text: chunk);
      final hit = edgeTtsCache.peek(key);
      if (i == _activeChunks.length - 1) {
        // Earlier clips can end early or disappear from the LRU. The actual
        // media position at the final start already accounts for both.
        hasFinalBoundary = hit?.boundaries.any((b) => b.endMs > 0) ?? false;
        final duration = chunkShiftMs.duration ?? hit?.inferredDurationMs;
        if (duration != null && duration > 0) finalClipEndMs = chunkShiftMs.playback + duration;
      }
      if (hit == null) {
        _waitingForBoundaryCache = true;
        continue;
      }
      // A failed or interrupted clip can leave unheard words in the cache.
      // Never let them push the board timeline past the next media start.
      var next = i + 1;
      while (_settledWithoutStartChunks.contains(next)) {
        next++;
      }
      final nextStart = _chunkStartMs[next]?.playback;
      for (final b in hit.boundaries) {
        if (nextStart != null && chunkShiftMs.playback + b.endMs > nextStart) continue;
        EdgeWordBoundary shifted(int start) =>
            EdgeWordBoundary(offsetMs: b.offsetMs + start, durationMs: b.durationMs, text: b.text);
        merged.add(shifted(chunkShiftMs.wall));
        playback.add(chunkShiftMs.wall == chunkShiftMs.playback ? merged.last : shifted(chunkShiftMs.playback));
      }
    }
    final resolvedChunks = _chunkStartMs.length + _settledWithoutStartChunks.length;
    final complete = !_waitingForBoundaryCache && resolvedChunks == _activeChunks.length;
    final clearDuration = _fallbackChunkIndices.contains(_activeChunks.length - 1);
    if (complete != state.boundariesComplete ||
        hasFinalBoundary != state.hasFinalBoundary ||
        (finalClipEndMs != null && finalClipEndMs != state.audioDurationMs) ||
        (clearDuration && state.audioDurationMs != null) ||
        !_sameBoundaries(merged, state.activeBoundaries) ||
        !_sameBoundaries(playback, state.playbackBoundaries)) {
      state = state.copyWith(
        activeBoundaries: List.unmodifiable(merged),
        playbackBoundaries: List.unmodifiable(playback),
        hasFinalBoundary: hasFinalBoundary,
        boundariesComplete: complete,
        audioDurationMs: finalClipEndMs,
        clearAudioDuration: clearDuration,
      );
    }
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

  void _onChunkStarted(
    String messageId,
    int chunkIndex, {
    bool fallback = false,
    int? positionMs,
    int? durationMs,
  }) {
    if (chunkIndex < 0 || chunkIndex >= _activeChunks.length) return;
    // The two streams are asynchronous. Anchor the chunk to its own native
    // start sample even if a later playback tick has already arrived.
    final wall = chunkIndex == 0 ? 0 : (_playClock?.elapsedMilliseconds ?? 0);
    final playback = positionMs ?? (_positionSub == null ? wall : state.elapsedMs);
    _settledWithoutStartChunks.remove(chunkIndex);
    _chunkStartMs.putIfAbsent(chunkIndex, () => (wall: wall, playback: playback, duration: durationMs));
    if (fallback) _fallbackChunkIndices.add(chunkIndex);
    _refreshBoundaries(messageId);
  }

  void _startTicker(String messageId) {
    _ticker?.cancel();
    _playClock?.stop();
    final wallClock = clock.stopwatch()..start();
    _playClock = wallClock;
    final hasMediaClock = _positionSub != null;
    // Only legacy outputs lacking a position stream may advance by wall time.
    // Edge cache retries must never advance a stalled media clock.
    if (!hasMediaClock || _activeChunks.isNotEmpty) {
      _ticker = Timer.periodic(const Duration(milliseconds: 50), (_) {
        if (!ref.mounted || !identical(_playClock, wallClock)) return;
        if (state.phase != ReadAloudPhase.playing || state.id != messageId) return;
        if (!hasMediaClock) state = state.copyWith(elapsedMs: wallClock.elapsedMilliseconds);
        if (_waitingForBoundaryCache) _refreshBoundaries(messageId);
      });
    }
    state = ReadAloudState(
      id: messageId,
      phase: ReadAloudPhase.playing,
      playbackRate: state.playbackRate,
      boundariesComplete: _activeChunks.isEmpty,
      hasFinalBoundary: false,
    );
  }

  void _stopTicker() {
    unawaited(_positionSub?.cancel());
    _positionSub = null;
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
    _stopPlayback();
  }

  int _stopPlayback({String? preservePrefetchText, bool preserveSingleClip = false}) {
    final run = ++_run;
    if (preservePrefetchText == null) {
      _cancelAllPrefetchTasks(bumpEpoch: true);
    } else {
      _detachPrefetchesForHandoff(preservePrefetchText, ownerRun: run, singleClip: preserveSingleClip);
    }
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
    return run;
  }
}

/// The chosen voice isn't filled in (a key, an address).
class ReadAloudNotSetUp implements Exception {
  const ReadAloudNotSetUp();
}

final readAloudProvider = NotifierProvider<ReadAloudController, ReadAloudState>(ReadAloudController.new);
