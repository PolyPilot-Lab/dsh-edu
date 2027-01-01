// 朗读: one reply read aloud at a time, from the button under it (主对话) or
// its menu (酒馆). Tapping the one being read stops it; starting another,
// sending a message, or leaving the conversation stops it too.

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../companion/companion_voice.dart';
import '../companion/companion_voice_source.dart';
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
    this.boundariesComplete = false,
    // Public named param backs private override so audioDurationMs falls back to activeBoundaries.
    // ignore: prefer_initializing_formals
  }) : _audioDurationMs = audioDurationMs;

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

  final int? _audioDurationMs;

  /// Known total utterance duration in milliseconds (explicitly reported or
  /// derived from the final [EdgeWordBoundary] end time once [boundariesComplete]
  /// is true), or `null` while unknown.
  int? get audioDurationMs {
    final explicit = _audioDurationMs;
    if (explicit != null && explicit > 0) return explicit;
    if (!boundariesComplete || activeBoundaries.isEmpty) return null;
    var maxEnd = 0;
    for (final b in activeBoundaries) {
      if (b.endMs > maxEnd) maxEnd = b.endMs;
    }
    return maxEnd > 0 ? maxEnd : null;
  }

  /// Word-level timing boundaries captured from Edge TTS for the active utterance.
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
    int? audioDurationMs,
    bool clearAudioDuration = false,
    List<EdgeWordBoundary>? activeBoundaries,
    bool? boundariesComplete,
  }) => ReadAloudState(
    id: clearId ? null : (id ?? this.id),
    phase: phase ?? this.phase,
    playbackRate: playbackRate ?? this.playbackRate,
    elapsedMs: elapsedMs ?? this.elapsedMs,
    audioDurationMs: clearAudioDuration ? null : (audioDurationMs ?? _audioDurationMs),
    activeBoundaries: activeBoundaries ?? this.activeBoundaries,
    boundariesComplete: boundariesComplete ?? this.boundariesComplete,
  );
}

class ReadAloudController extends Notifier<ReadAloudState> {
  SpeechOut? _out;

  /// Goes up with every start and stop: a start that waited across one gives up.
  int _run = 0;
  StreamSubscription<SpeechOutEvent>? _sub;
  Timer? _ticker;
  Stopwatch? _playClock;
  List<String> _activeChunks = const [];
  String? _activeEdgeVoice;
  String? _activeEdgeRate;
  bool _boundariesComplete = false;
  bool _modifiedEdgeDefaultSpeed = false;
  final Map<String, Future<void>> _prefetchInFlight = {};

  @override
  ReadAloudState build() {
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

  ReadAloudState _idleState({String? completedId}) =>
      ReadAloudState(playbackRate: state.playbackRate, completedId: completedId);

  /// Updates the read-aloud speed multiplier (clamped to `0.75..1.5`).
  ///
  /// Applies immediately to subsequent Edge TTS fetches and prefetches while
  /// keeping any in-flight Edge utterance pinned to the rate it started with so
  /// mid-utterance boundary cache lookups remain consistent.
  void setPlaybackRate(double rate) {
    final clamped = rate.isFinite ? rate.clamp(0.75, 1.5).toDouble() : 1.0;
    _modifiedEdgeDefaultSpeed = true;
    final hasInFlightEdgeUtterance =
        _activeEdgeRate != null || state.phase == ReadAloudPhase.loading;
    if (!hasInFlightEdgeUtterance) {
      setEdgeTtsDefaultSpeed(clamped);
    }
    if (state.playbackRate == clamped) return;
    state = state.copyWith(playbackRate: clamped);
  }

  /// Silently pre-synthesizes [markdown] for [messageId] into [edgeTtsCache]
  /// when the active voice source is [CompanionVoiceSource.edge].
  ///
  /// Deduplicates in-flight requests, cancels immediately if playback starts,
  /// stops, or changes speed, and swallows all network/synthesis errors.
  Future<void> prefetch(String messageId, String markdown) async {
    if (!ref.mounted) return;
    final text = speakable(markdown);
    if (text.isEmpty) return;

    final prefetchRun = _run;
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
        settings.source != CompanionVoiceSource.edge) {
      return;
    }

    final rate = edgeTtsRateForSpeed(prefetchRate);
    final chunks = _chunkForEdge(text);
    if (chunks.isEmpty) return;

    final dedupKey = '$prefetchRun|$messageId|${settings.edgeVoice}|$rate|$text';
    final existing = _prefetchInFlight[dedupKey];
    if (existing != null) {
      await existing;
      return;
    }

    final connector = ref.read(edgeTtsPrefetchConnectorProvider);
    final task = () async {
      for (final chunk in chunks.take(6)) {
        if (!ref.mounted || _run != prefetchRun || state.playbackRate != prefetchRate) break;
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
    // Keys and tokens were masked by the caller (readAloudReply).
    final text = speakable(markdown);
    if (text.isEmpty) {
      onError?.call(const DeepSeekSpeechError(DeepSeekSpeechFailure.rejected));
      return;
    }
    final utteranceRate = state.playbackRate;
    state = ReadAloudState(
      id: messageId,
      phase: ReadAloudPhase.loading,
      playbackRate: utteranceRate,
    );
    final run = ++_run;
    // The chosen voice, once the settings have been read (never a guess).
    final settings = await ref.read(speechVoiceSettingsProvider.notifier).ready();
    if (run != _run || !ref.mounted) return;
    final speaker = ref.read(speechSpeakerProvider);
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
      _boundariesComplete = false;
    } else {
      _activeChunks = const [];
      _activeEdgeVoice = null;
      _activeEdgeRate = null;
      _boundariesComplete = true;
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
        case SpeechOutStarted(:final fallbackToSystem):
          if (fallbackToSystem) {
            _activeChunks = const [];
            _activeEdgeVoice = null;
            _activeEdgeRate = null;
          }
          _startTicker(messageId);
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

  static List<String> _chunkForEdge(String text) {
    final chunker = SpeechChunker(first: 8, target: 60, max: 200)..add(text);
    return [...chunker.take(), ...chunker.take(final_: true)];
  }

  (List<EdgeWordBoundary>, bool, int?) _collectActiveBoundaries() {
    final voice = _activeEdgeVoice;
    final rate = _activeEdgeRate;
    if (voice == null || rate == null || _activeChunks.isEmpty) {
      return (const [], true, null);
    }
    final merged = <EdgeWordBoundary>[];
    var offsetShiftMs = 0;
    var allFound = true;
    for (final chunk in _activeChunks) {
      final key = EdgeTtsCache.keyFor(voice: voice, rate: rate, text: chunk);
      final hit = edgeTtsCache.peek(key);
      if (hit == null) {
        allFound = false;
        break;
      }
      for (final b in hit.boundaries) {
        merged.add(
          EdgeWordBoundary(
            offsetMs: b.offsetMs + offsetShiftMs,
            durationMs: b.durationMs,
            text: b.text,
          ),
        );
      }
      offsetShiftMs += hit.inferredDurationMs;
    }
    final durationMs = allFound && offsetShiftMs > 0 ? offsetShiftMs : null;
    return (List<EdgeWordBoundary>.unmodifiable(merged), allFound, durationMs);
  }

  void _startTicker(String messageId) {
    _ticker?.cancel();
    _ticker = null;
    _playClock?.stop();
    // Use clock.stopwatch() so widget tests using FakeAsync advance elapsedMs
    // in lockstep with pumped frames while production uses a native Stopwatch.
    final playClock = clock.stopwatch()..start();
    _playClock = playClock;
    final (initialBoundaries, complete, initialDurationMs) = _collectActiveBoundaries();
    _boundariesComplete = complete;
    state = ReadAloudState(
      id: messageId,
      phase: ReadAloudPhase.playing,
      playbackRate: state.playbackRate,
      elapsedMs: 0,
      audioDurationMs: initialDurationMs,
      activeBoundaries: initialBoundaries,
      boundariesComplete: complete,
    );
    _ticker = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (!ref.mounted || state.phase != ReadAloudPhase.playing || state.id != messageId) {
        _stopTicker();
        return;
      }
      var boundaries = state.activeBoundaries;
      var durationMs = state.audioDurationMs;
      if (!_boundariesComplete) {
        final (updated, done, resolvedDurationMs) = _collectActiveBoundaries();
        _boundariesComplete = done;
        if (updated.length != boundaries.length) {
          boundaries = updated;
        }
        if (resolvedDurationMs != null) {
          durationMs = resolvedDurationMs;
        }
      }
      final sampledElapsed = playClock.elapsedMilliseconds;
      final monotonicElapsed = sampledElapsed >= state.elapsedMs ? sampledElapsed : state.elapsedMs;
      state = state.copyWith(
        elapsedMs: monotonicElapsed,
        audioDurationMs: durationMs,
        activeBoundaries: boundaries,
        boundariesComplete: _boundariesComplete,
      );
    });
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
    _playClock?.stop();
    _playClock = null;
    _activeChunks = const [];
    _activeEdgeVoice = null;
    _activeEdgeRate = null;
    _boundariesComplete = false;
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
        state.audioDurationMs != null ||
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
