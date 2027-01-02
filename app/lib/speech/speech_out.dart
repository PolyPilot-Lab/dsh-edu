// Speaking text as it comes: a whole reply for 朗读, or a reply still being
// written during a 语音通话. Text is cut into short pieces at sentence ends;
// each piece is asked for while the one before plays, so the first words are
// heard after one short request.
//
// DeepSeek's voice streams PCM into one native stream (speech_audio.dart), so
// pieces join without gaps. Any other voice goes sentence by sentence through
// the same speaker as her voice in 伙伴小屋 (companion_voice.dart).

import 'dart:async';
import 'dart:collection';
import 'dart:io' show Platform;
import 'dart:math';
import 'dart:typed_data';

import 'package:clock/clock.dart';

import '../diagnostics/diagnostics_channel.dart';
import '../companion/companion_voice.dart';
import '../companion/companion_voice_source.dart';
import 'deepseek_speech.dart';
import 'speech_audio.dart';
import 'speech_compat.dart';

part 'ohos_speech_out.dart';
part 'ohos_speech_preview.dart';

sealed class SpeechOutEvent {
  const SpeechOutEvent();
}

/// The first sound is playing.
final class SpeechOutStarted extends SpeechOutEvent {
  const SpeechOutStarted({this.fallbackToSystem = false});

  /// True when an external engine (e.g. Edge TTS) fell back to system TTS
  /// before playback began, so no Edge word boundaries will be produced.
  final bool fallbackToSystem;
}

/// One chunk in a multi-chunk utterance started playing natively.
final class SpeechOutChunkStarted extends SpeechOutEvent {
  const SpeechOutChunkStarted(this.chunkIndex, {this.fallback = false, this.positionMs, this.durationMs});

  /// Zero-based index of the chunk within this utterance.
  final int chunkIndex;

  /// True when this chunk fell back from an external voice to system TTS.
  final bool fallback;

  /// Audio position at native start, excluding waits between chunks.
  /// Null for outputs that do not expose a playback clock.
  final int? positionMs;

  /// Native clip length, excluding any earlier clips and handoff gaps.
  final int? durationMs;
}

/// One chunk fell back from an external voice to system TTS before playback,
/// or ended without ever starting native playback ([settled] = true).
final class SpeechOutChunkFallback extends SpeechOutEvent {
  const SpeechOutChunkFallback(this.chunkIndex, {this.settled = false});

  /// Zero-based index of the chunk within this utterance.
  final int chunkIndex;

  /// True when the chunk errored or completed without emitting a native start
  /// event, so neither a start event nor external word boundaries will arrive.
  final bool settled;
}

/// How loud the voice is now (0–1).
final class SpeechOutLevel extends SpeechOutEvent {
  const SpeechOutLevel(this.value);
  final double value;
}

/// Everything given was spoken (or [stop] ended it).
final class SpeechOutDone extends SpeechOutEvent {
  const SpeechOutDone({this.natural = true});

  /// False if the output stopped or skipped part of the utterance.
  final bool natural;
}

final class SpeechOutFailed extends SpeechOutEvent {
  const SpeechOutFailed(this.error);
  final Object error;
}

/// Live word-level progress reported while speech plays (e.g. from native
/// system TTS `onRangeStart` on Android or `willSpeakRangeOfSpeechString` on
/// iOS/macOS via [CompanionVoiceEventType.range]).
final class SpeechWordProgress {
  const SpeechWordProgress({
    required this.text,
    required this.start,
    required this.end,
    required this.word,
    required this.elapsedMs,
  });

  /// Full text of the active spoken line.
  final String text;

  /// Inclusive UTF-16 start offset of [word] within [text].
  final int start;

  /// Exclusive UTF-16 end offset of [word] within [text].
  final int end;

  /// Spoken substring `text.substring(start, end)`.
  final String word;

  /// Monotonic elapsed milliseconds since playback started for this output.
  final int elapsedMs;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SpeechWordProgress &&
          other.text == text &&
          other.start == start &&
          other.end == end &&
          other.word == word &&
          other.elapsedMs == elapsedMs;

  @override
  int get hashCode => Object.hash(text, start, end, word, elapsedMs);

  @override
  String toString() => 'SpeechWordProgress($start..$end "$word" @${elapsedMs}ms)';
}

/// Live audio playback position and known total duration in milliseconds.
final class SpeechPlaybackPosition {
  const SpeechPlaybackPosition({
    required this.positionMs,
    this.durationMs,
  });

  /// Monotonic playback position in milliseconds (`>= 0`).
  final int positionMs;

  /// Known total duration in milliseconds, or `null` when unavailable.
  final int? durationMs;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SpeechPlaybackPosition &&
          other.positionMs == positionMs &&
          other.durationMs == durationMs;

  @override
  int get hashCode => Object.hash(positionMs, durationMs);

  @override
  String toString() => 'SpeechPlaybackPosition(${positionMs}ms / ${durationMs ?? "?"}ms)';
}

/// Optional live progress streams implemented by [SpeechOut] backends that
/// emit native word-boundary progress and/or audio playback position.
abstract interface class SpeechOutProgressSource {
  Stream<SpeechWordProgress>? get wordProgress;
  Stream<SpeechPlaybackPosition>? get playbackPosition;
}

/// Non-breaking accessors for live word-boundary progress and audio playback
/// position on any [SpeechOut], returning `null` for implementations (such as
/// HarmonyOS outputs or minimal test fakes) that do not expose them.
extension SpeechOutProgress on SpeechOut {
  Stream<SpeechWordProgress>? get wordProgress => switch (this) {
    final SpeechOutProgressSource source => source.wordProgress,
    _ => null,
  };

  Stream<SpeechPlaybackPosition>? get playbackPosition => switch (this) {
    final SpeechOutProgressSource source => source.playbackPosition,
    _ => null,
  };
}

/// Monotonic broadcast stream + on-demand 50 ms ticker shared by [DeepSeekOut]
/// and [SpeakerOut] (allocates no timer when idle or unlistened).
class _PositionChannel {
  _PositionChannel({
    required this.sample,
    required this.isPlaying,
    required this.needsTimer,
  });

  static const _interval = Duration(milliseconds: 50);

  final SpeechPlaybackPosition Function() sample;
  final bool Function() isPlaying;
  final bool Function() needsTimer;
  late final _controller = StreamController<SpeechPlaybackPosition>.broadcast(
    onListen: _onListen,
    onCancel: _onCancel,
  );
  Timer? _timer;
  bool _closed = false;
  int _maxPos = 0;
  int? _lastPos;
  int? _lastDur;

  Stream<SpeechPlaybackPosition> get stream => _controller.stream;
  int get maxPositionMs => _maxPos;

  void emit({int? positionMs, int? durationMs, bool useSampledDuration = true}) {
    if (_closed || _controller.isClosed) return;
    final sampled = (positionMs == null || (durationMs == null && useSampledDuration)) ? sample() : null;
    final pos = max(_maxPos, max(0, positionMs ?? sampled!.positionMs));
    _maxPos = pos;
    final rawDur = useSampledDuration ? (durationMs ?? sampled?.durationMs) : durationMs;
    final dur = rawDur == null ? null : max(pos, rawDur);
    if (!_controller.hasListener) return;
    if (pos == _lastPos && dur == _lastDur) return;
    _lastPos = pos;
    _lastDur = dur;
    _controller.add(SpeechPlaybackPosition(positionMs: pos, durationMs: dur));
  }

  void syncTimer() {
    if (_closed || !_controller.hasListener || !needsTimer()) {
      stopTimer();
      return;
    }
    _timer ??= Timer.periodic(_interval, (_) => emit());
  }

  void stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  void _onListen() {
    if (_closed || !isPlaying()) return;
    syncTimer();
    scheduleMicrotask(() {
      if (isPlaying()) emit();
    });
  }

  void _onCancel() {
    stopTimer();
    _lastPos = null;
    _lastDur = null;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    stopTimer();
    if (!_controller.isClosed) unawaited(_controller.close());
  }
}

abstract class SpeechOut {
  /// More text to say (deltas, appended in order).
  void add(String text);

  /// Nothing more is coming: what is left is said, then [SpeechOutDone].
  void finish();

  /// Silence now; [SpeechOutDone] follows.
  void stop();

  Stream<SpeechOutEvent> get events;

  /// Ended: done, stopped or failed.
  bool get ended;

  /// What has been heard of the text so far (the person may cut in midway).
  String get heard;

  /// Quieter while the person may be speaking over it ([on]), or back to full.
  void duck(bool on);

  /// [duck] turns it down (else it cannot, and stops instead).
  bool get canDuck;
}

/// [pieces] joined as they were said: a space only between two Latin ends.
String _joined(Iterable<String> pieces) {
  final out = StringBuffer();
  String? last;
  for (final piece in pieces) {
    if (piece.isEmpty) continue;
    if (last != null && _latin.hasMatch(last[last.length - 1]) && _latin.hasMatch(piece[0])) {
      out.write(' ');
    }
    out.write(piece);
    last = piece;
  }
  return out.toString();
}

final _latin = RegExp(r'[A-Za-z0-9.,!?;:]');

// ── Text ───────────────────────────────────────────────────────────────────

final _fence = RegExp(r'```[\s\S]*?(```|$)');
final _displayMath = RegExp(r'\$\$[\s\S]*?(\$\$|$)');
final _image = RegExp(r'!\[[^\]]*\]\([^)]*\)');
final _link = RegExp(r'\[([^\]]+)\]\([^)]*\)');
final _bareUrl = RegExp(r'https?://\S+');
final _html = RegExp(r'<[^>\n]{1,80}>');
final _inlineCode = RegExp(r'`([^`\n]*)`');
final _emphasis = RegExp(r'(\*\*|__|\*|_|~~)(?=\S)(.+?)(?<=\S)\1');
final _lineMarks = RegExp(r'^\s{0,3}(#{1,6}\s+|>\s?|[-*+]\s+|\d{1,3}[.)]\s+)', multiLine: true);
final _tableRow = RegExp(r'^\s*\|.*\|\s*$', multiLine: true);
final _rule = RegExp(r'^\s*([-*_]\s*){3,}$', multiLine: true);

/// [markdown] as it should sound: no code blocks, tables, images, links'
/// addresses or formatting marks. (DeepSeek also filters on its side; other
/// voices would read the marks out.)
String speakable(String markdown) {
  var s = markdown
      .replaceAll(_fence, '\n')
      .replaceAll(_displayMath, ' ')
      .replaceAll(_image, '')
      .replaceAllMapped(_link, (m) => m[1]!)
      .replaceAll(_bareUrl, '')
      .replaceAll(_html, '')
      .replaceAll(_tableRow, '')
      .replaceAll(_rule, '')
      .replaceAllMapped(_inlineCode, (m) => m[1]!)
      .replaceAll(_lineMarks, '');
  s = s.replaceAllMapped(_emphasis, (m) => m[2]!);
  return s.replaceAll(RegExp(r'\n{2,}'), '\n').trim();
}

final _sentenceEnd = RegExp(r'[。！？!?…~～；;\n]+|[.](?=\s)');
final _pause = RegExp(r'[，,、：:）)」』]');

/// Where the first piece may end before its sentence does: a comma or a colon
/// (an ASCII one only before a space, so 1,000 and 3:30 stay whole).
final _firstPause = RegExp(r'[，、：；]|[,:](?=\s)');

/// Cuts text arriving in pieces into what can be spoken: whole sentences,
/// the first one short (to start soon: it may end at a comma once it has
/// [first] characters when [splitFirstOnPause] is true), later ones grouped
/// up to [target].
class SpeechChunker {
  SpeechChunker({
    this.first = 8,
    this.target = 120,
    this.max = 300,
    this.splitFirstOnPause = true,
    this.singleClipMax = 0,
  });

  /// Single shared chunker strategy for [SpeakerOut] and [ReadAloudController].
  ///
  /// Streaming voice calls (`streaming: true`) keep a short comma-breakable
  /// first piece (`first: 8`) for low first-token latency; general full-text
  /// read-aloud (`streaming: false`, `preferSingleClip: false`) keeps responsive
  /// sentence-level chunking (`first: 24, target: 60, max: 200`); board-step
  /// playback (`preferSingleClip: true`) preserves utterances up to 160 chars as
  /// one clip for instant exact `audioDurationMs` calibration while splitting
  /// longer steps at normal sentence boundaries.
  factory SpeechChunker.forSpeakerOut({bool streaming = false, bool preferSingleClip = false}) => streaming
      ? SpeechChunker(first: 8, target: 60, max: 200, splitFirstOnPause: true)
      : SpeechChunker(
          first: 24,
          target: 60,
          max: 200,
          splitFirstOnPause: false,
          singleClipMax: preferSingleClip ? 160 : 0,
        );

  final int first;
  final int target;
  final int max;
  final bool splitFirstOnPause;
  final int singleClipMax;
  final _buffer = StringBuffer();
  int _given = 0;

  void add(String text) => _buffer.write(text);

  /// The pieces ready now; with [final_], everything left.
  List<String> take({bool final_ = false}) {
    final out = <String>[];
    var rest = _buffer.toString();
    if (_given == 0 && singleClipMax > 0 && rest.length <= singleClipMax) {
      if (!final_) return out;
      final piece = rest.trim();
      _buffer.clear();
      if (piece.isNotEmpty && RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(piece)) {
        out.add(piece);
        _given++;
      }
      return out;
    }
    while (rest.isNotEmpty) {
      final want = _given == 0 ? first : target;
      // The first sentence end once there is enough to say.
      int? cut = _sentenceEnd.allMatches(rest).where((m) => m.end >= want).firstOrNull?.end;
      // The very first piece goes at a comma already when streaming: her voice starts sooner.
      if (_given == 0 && splitFirstOnPause) {
        final pause = _firstPause.allMatches(rest).where((m) => m.end >= want).firstOrNull?.end;
        if (pause != null && (cut == null || pause < cut)) cut = pause;
      }
      if (cut != null && cut > max) cut = null;
      if (cut == null && rest.length >= max) {
        // Too long without an end: the last sentence end or pause before max, else max.
        final head = rest.substring(0, max);
        cut = _sentenceEnd.allMatches(head).lastOrNull?.end ?? _pause.allMatches(head).lastOrNull?.end ?? max;
      }
      if (cut == null) {
        if (!final_) break;
        cut = rest.length;
      }
      final piece = rest.substring(0, cut).trim();
      rest = rest.substring(cut);
      if (piece.isNotEmpty && RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(piece)) {
        out.add(piece);
        _given++;
      }
    }
    _buffer
      ..clear()
      ..write(rest);
    return out;
  }
}

/// Splits complete [text] with the exact same chunker used by [SpeakerOut] so
/// prefetching and playback always share identical cache keys.
List<String> chunkForSpeakerOut(String text, {bool streaming = false, bool preferSingleClip = false}) {
  final chunker = SpeechChunker.forSpeakerOut(streaming: streaming, preferSingleClip: preferSingleClip)..add(text);
  return [...chunker.take(), ...chunker.take(final_: true)];
}

// ── DeepSeek, streamed ─────────────────────────────────────────────────────

/// Where one piece's audio lies in the stream (bytes), so what was heard can be told.
class _Span {
  _Span(this.text, this.start) : end = start;
  final String text;
  final int start;
  int end;

  /// All its audio is written: [end] is final.
  bool closed = false;

  /// Characters heard once [played] bytes have played. Until its audio is all
  /// there it is measured against a slow reading of the text, so playback that
  /// has caught up with the synthesis does not count it all heard.
  int heardBy(int played) {
    final last = closed ? end : max(end, start + _slowBytes(text));
    if (played <= start || last <= start) return 0;
    if (closed && played >= last) return text.length;
    return min(text.length, text.length * (played - start) ~/ (last - start));
  }

  /// About 0.3 s a CJK character and 0.09 s any other, at the voice's rate.
  static int _slowBytes(String text) {
    var seconds = 0.0;
    for (final rune in text.runes) {
      seconds += rune >= 0x2E80 ? 0.3 : 0.09;
    }
    return (seconds * deepSeekTtsRate * 2).round();
  }
}

class _Piece {
  _Piece(this.text);
  final String text;
  final chunks = <Uint8List>[];
  bool done = false;
  Object? error;
  bool claimed = false;
  StreamSubscription<Uint8List>? fetch;
  Completer<void> _more = Completer<void>();

  Future<void> get more => _more.future;

  void _signal() {
    if (!_more.isCompleted) _more.complete();
    _more = Completer<void>();
  }
}

int _streams = 0;

/// DeepSeek's voice, streamed into one native PCM stream. [call] plays it as
/// the voice of a call; [levels] reports its loudness.
class DeepSeekOut implements SpeechOut, SpeechOutProgressSource {
  DeepSeekOut(
    this._resolve,
    this._audio, {
    this.voice = 'stella',
    this.call = false,
    this.levels = false,
    DeepSeekSpeechFailure Function()? gap,
  }) : _gap = gap ?? _noCredential {
    _sub = _audio.events.listen(_heard);
  }

  /// What to say when nobody can pay ([deepSeekSpeechGapProvider]).
  final DeepSeekSpeechFailure Function() _gap;

  static DeepSeekSpeechFailure _noCredential() => DeepSeekSpeechFailure.noCredential;

  final DeepSeekSpeechResolver _resolve;
  final SpeechAudio _audio;
  final String voice;
  final bool call;
  final bool levels;

  final id = 'ds${++_streams}';
  final _chunker = SpeechChunker();
  final _pieces = Queue<_Piece>();
  final _events = StreamController<SpeechOutEvent>.broadcast();
  late final _positions = _PositionChannel(
    sample: _samplePosition,
    isPlaying: () => _playing,
    needsTimer: () => _playing && !levels && !_sawLevelTicks,
  );
  late final StreamSubscription<SpeechAudioEvent> _sub;
  Future<DeepSeekSpeech?>? _speech;
  bool _finished = false;
  bool _stopped = false;
  bool _ended = false;
  bool _opened = false;
  bool _writing = false;
  bool _endSent = false;
  bool _playing = false;
  bool _sawLevelTicks = false;
  final _spans = <_Span>[];
  int _written = 0;
  int _played = 0;
  Stopwatch? _playClock;

  /// Each level tick is 40 ms heard (the native PcmStream posts it when that audio plays).
  static const _tickBytes = deepSeekTtsRate * 2 * 40 ~/ 1000;

  static int _pcmMs(int bytes) => bytes * 1000 ~/ (deepSeekTtsRate * 2);

  @override
  Stream<SpeechOutEvent> get events => _events.stream;

  @override
  Stream<SpeechWordProgress>? get wordProgress => null;

  @override
  Stream<SpeechPlaybackPosition> get playbackPosition => _positions.stream;

  @override
  bool get ended => _ended;

  /// How many pieces are asked for ahead of the one playing.
  static const _ahead = 2;

  /// At most this much audio waits on the phone to be played (3 s): beyond
  /// it, writing waits for playback to catch up.
  static const _waitingBytes = deepSeekTtsRate * 2 * 3;

  @override
  void add(String text) {
    if (_finished || _stopped) return;
    _chunker.add(text);
    _queue(_chunker.take());
  }

  @override
  void finish() {
    if (_finished || _stopped) return;
    _finished = true;
    _queue(_chunker.take(final_: true));
    if (_pieces.isEmpty && !_writing) _end();
  }

  void _queue(List<String> texts) {
    for (final text in texts) {
      _pieces.add(_Piece(text));
    }
    _prefetch();
    unawaited(_write());
  }

  void _prefetch() {
    var started = 0;
    for (final piece in _pieces) {
      if (started >= _ahead + 1) break;
      started++;
      if (piece.claimed || piece.done) continue;
      unawaited(_start(piece));
    }
  }

  Future<void> _start(_Piece piece) async {
    piece.claimed = true;
    final speech = await (_speech ??= _resolve());
    if (_stopped) return;
    if (speech == null) {
      piece
        ..error = DeepSeekSpeechError(_gap())
        ..done = true
        .._signal();
      return;
    }
    if (_pieces.isNotEmpty && identical(_pieces.first, piece) && _written == 0) {
      unawaited(const DiagnosticsChannel().recordVoiceStage('synthesis_requested', backend: 'deepseek'));
    }
    piece.fetch = speech
        .synthesize(piece.text, voice: voice)
        .listen(
          (chunk) {
            piece.chunks.add(chunk);
            piece._signal();
          },
          onError: (Object error) {
            piece
              ..error = error
              ..done = true
              .._signal();
          },
          onDone: () {
            piece
              ..done = true
              .._signal();
          },
          cancelOnError: true,
        );
  }

  Future<void> _write() async {
    if (_writing) return;
    _writing = true;
    try {
      while (_pieces.isNotEmpty && !_stopped) {
        final piece = _pieces.first;
        final span = _Span(piece.text, _written);
        _spans.add(span);
        while (!_stopped) {
          while (piece.chunks.isNotEmpty && !_stopped) {
            final chunk = piece.chunks.removeAt(0);
            _written += chunk.length;
            span.end = _written;
            if (!_opened) {
              _opened = true;
              unawaited(const DiagnosticsChannel().recordVoiceStage('playback_opening', backend: 'deepseek'));
              if (!await _audio.open(id, call: call, levels: levels)) {
                _fail(const DeepSeekSpeechError(DeepSeekSpeechFailure.protocol, 'no audio output'));
                return;
              }
            }
            var waiting = await _audio.write(id, chunk);
            if (_playing) _positions.emit();
            while (waiting > _waitingBytes && !_stopped) {
              await Future<void>.delayed(const Duration(milliseconds: 150));
              waiting = await _audio.waiting(id);
            }
          }
          if (piece.done) break;
          await piece.more;
        }
        span.closed = piece.done && piece.chunks.isEmpty;
        if (_stopped) return;
        if (piece.error case final error?) {
          _fail(error);
          return;
        }
        _pieces.removeFirst();
        _prefetch();
      }
    } finally {
      _writing = false;
    }
    if (_finished && _pieces.isEmpty && !_stopped) _end();
  }

  void _end() {
    if (_endSent) return;
    _endSent = true;
    if (_opened) {
      unawaited(_audio.end(id));
    } else {
      _close(const SpeechOutDone());
    }
  }

  void _fail(Object error) {
    if (_ended) return;
    _stopped = true;
    _cancelFetches();
    if (_opened) unawaited(_audio.stop());
    _close(SpeechOutFailed(error));
  }

  @override
  void stop() {
    if (_stopped || _ended) return;
    _stopped = true;
    _cancelFetches();
    if (_opened) unawaited(_audio.stop());
    _close(const SpeechOutDone(natural: false));
  }

  @override
  String get heard {
    final out = <String>[];
    for (final span in _spans) {
      final n = span.heardBy(_played);
      if (n == span.text.length) {
        out.add(span.text);
        continue;
      }
      if (n > 0) out.add(span.text.substring(0, n));
      break;
    }
    return _joined(out);
  }

  @override
  void duck(bool on) {
    if (_opened && !_stopped) unawaited(_audio.duck(id, on));
  }

  @override
  bool get canDuck => true;

  void _cancelFetches() {
    for (final piece in _pieces) {
      unawaited(piece.fetch?.cancel());
      piece._signal();
    }
    _pieces.clear();
    unawaited(_speech?.then((s) => s?.close()));
  }

  SpeechPlaybackPosition _samplePosition() {
    final dur = _written > 0 ? _pcmMs(_written) : null;
    final raw = (_sawLevelTicks || levels) ? _pcmMs(_played) : max(0, _playClock?.elapsedMilliseconds ?? 0);
    return SpeechPlaybackPosition(positionMs: dur == null ? raw : min(raw, dur), durationMs: dur);
  }

  void _heard(SpeechAudioEvent event) {
    if (_ended) return;
    switch (event) {
      case PlayEvent(id: final which, :final phase) when which == id:
        switch (phase) {
          case PlayPhase.start:
            _playing = true;
            _playClock ??= clock.stopwatch()..start();
            unawaited(const DiagnosticsChannel().recordVoiceStage('playback_started', backend: 'deepseek'));
            if (!_events.isClosed) _events.add(const SpeechOutStarted());
            _positions
              ..emit()
              ..syncTimer();
          case PlayPhase.done:
            _played = _written;
            final totalMs = _pcmMs(_written);
            _positions.emit(positionMs: totalMs, durationMs: totalMs, useSampledDuration: false);
            _close(const SpeechOutDone());
          case PlayPhase.stopped:
            _close(const SpeechOutDone(natural: false));
          case PlayPhase.error:
            _close(const SpeechOutFailed('playback'));
        }
      case PlayLevel(id: final which, :final value) when which == id:
        _played += _tickBytes;
        _sawLevelTicks = true;
        _positions
          ..stopTimer()
          ..emit();
        if (!_events.isClosed) _events.add(SpeechOutLevel(value));
      default:
        break;
    }
  }

  void _close(SpeechOutEvent last) {
    if (_ended) return;
    if (last is SpeechOutFailed) unawaited(const DiagnosticsChannel().recordVoiceStage('failed', backend: 'deepseek'));
    _ended = true;
    _stopped = true;
    _playing = false;
    _playClock?.stop();
    _playClock = null;
    _positions.close();
    if (!_events.isClosed) {
      _events.add(last);
      unawaited(_events.close());
    }
    unawaited(_sub.cancel());
    unawaited(_speech?.then((s) => s?.close()));
  }
}

// ── Any other voice, sentence by sentence ─────────────────────────────────

int _lines = 0;

/// Another voice (the phone's own, a preset service, an OpenAI-compatible or
/// custom API) through [speaker], which the caller has set up with its settings.
class SpeakerOut implements SpeechOut, SpeechOutProgressSource {
  SpeakerOut(this._speaker, {this.onPlaying, bool streaming = false, bool preferSingleClip = false})
    : _chunker = SpeechChunker.forSpeakerOut(streaming: streaming, preferSingleClip: preferSingleClip) {
    _sub = _speaker.events.listen(_heard);
  }

  final CompanionSpeaker _speaker;

  // One queue per speaker. A first-piece flush can discard pending downloads
  // without a stopped event, so hand off their owner before flushing.
  static final _owners = Expando<SpeakerOut>();

  /// A settings preview flushes the same queue without creating a new SpeakerOut.
  /// A line still downloading has no native ID to receive a stopped event.
  static void retireForPreview(CompanionSpeaker speaker) => _owners[speaker]?._retire();

  /// Told when a line starts and when the last one ends (a call listens
  /// more strictly while the voice plays).
  final void Function(bool playing)? onPlaying;
  final SpeechChunker _chunker;
  final _events = StreamController<SpeechOutEvent>.broadcast();
  final _wordProgress = StreamController<SpeechWordProgress>.broadcast();
  late final _positions = _PositionChannel(
    sample: _samplePosition,
    isPlaying: () => _activeLineId != null,
    needsTimer: () => _activeLineId != null,
  );
  late final StreamSubscription<CompanionVoiceEvent> _sub;
  final _open = <String>{};
  final _startedIds = <String>{};
  final _lineText = <String, String>{};
  final _lineIndex = <String, int>{};
  final _fallbackIds = <String>{};
  final _saidLines = <String>[];

  /// Pieces not handed to the speaker yet: it fetches each line as soon as it
  /// is queued, so only a few go ahead of the one playing.
  final _held = Queue<String>();
  static const _ahead = 3;
  bool _finished = false;
  bool _ended = false;
  bool _started = false;
  bool _fellBackToSystem = false;
  int _failed = 0;
  int _said = 0;
  Timer? _levels;
  Stopwatch? _playClock;
  Stopwatch? _lineClock;
  String? _activeLineId;
  int? _activeLineDurationMs;
  int _completedDurationMs = 0;
  int _lastWordElapsedMs = 0;

  @override
  Stream<SpeechOutEvent> get events => _events.stream;

  @override
  Stream<SpeechWordProgress> get wordProgress => _wordProgress.stream;

  @override
  Stream<SpeechPlaybackPosition> get playbackPosition => _positions.stream;

  @override
  bool get ended => _ended;

  @override
  void add(String text) {
    if (_finished || _ended) return;
    _chunker.add(text);
    _say(_chunker.take());
  }

  @override
  void finish() {
    if (_finished || _ended) return;
    _finished = true;
    _say(_chunker.take(final_: true));
    if (_open.isEmpty && _held.isEmpty) {
      _finishLines();
    }
  }

  void _finishLines() {
    _close(
      _said > 0 && _failed == _said
          ? const SpeechOutFailed('voice')
          : SpeechOutDone(natural: _saidLines.length == _said),
    );
  }

  void _say(List<String> pieces) {
    _held.addAll(pieces);
    _release();
  }

  void _release() {
    while (_held.isNotEmpty && _open.length < _ahead && !_ended) {
      final id = 'r${++_lines}';
      final text = _held.removeFirst();
      final chunkIndex = _said;
      _open.add(id);
      _lineText[id] = text;
      _lineIndex[id] = chunkIndex;
      _said++;
      if (_said == 1) {
        final previous = _owners[_speaker];
        _owners[_speaker] = this;
        previous?._retire();
        if (_ended) return; // The previous owner's callback may start another output.
        unawaited(const DiagnosticsChannel().recordVoiceStage('synthesis_requested'));
      }
      _speakPiece(id, text, flush: _said == 1);
    }
  }

  void _speakPiece(String id, String text, {required bool flush}) {
    _speaker.speak(id, text, flush: flush);
  }

  static int? _lineDuration(CompanionVoiceEvent event) {
    if (event.boundaries case final boundaries? when boundaries.isNotEmpty) {
      var maxEnd = 0;
      for (final b in boundaries) {
        if (b.endMs > maxEnd) maxEnd = b.endMs;
      }
      if (maxEnd > 0) return maxEnd;
    }
    if (event.durationMs case final dur? when dur > 0) {
      return dur;
    }
    if (event.loudness case final levels? when levels.isNotEmpty) {
      return levels.length * 40;
    }
    return null;
  }

  SpeechPlaybackPosition _samplePosition() {
    final lineElapsed = max(0, _lineClock?.elapsedMilliseconds ?? 0);
    final lineDur = _activeLineDurationMs;
    final clampedLine = lineDur == null ? lineElapsed : min(lineElapsed, lineDur);
    return SpeechPlaybackPosition(
      positionMs: _completedDurationMs + clampedLine,
      durationMs: lineDur == null ? null : _completedDurationMs + lineDur,
    );
  }

  // Snap to the known end only on a successful completion. On interruption
  // retain the part actually played, including any time since the last tick.
  void _finishActiveLine({bool completed = false}) {
    if (_activeLineId == null) return;
    _levels?.cancel();
    _positions.stopTimer();
    final sample = _samplePosition();
    _completedDurationMs = max(
      _positions.maxPositionMs,
      completed ? (sample.durationMs ?? sample.positionMs) : sample.positionMs,
    );
    _lineClock?.stop();
    _lineClock = null;
    _activeLineId = null;
    _activeLineDurationMs = null;
    if (completed) {
      _positions.emit(
        positionMs: _completedDurationMs,
        durationMs: sample.durationMs,
        useSampledDuration: false,
      );
    }
  }

  void _emitWordProgress(CompanionVoiceEvent event) {
    if (_ended || _wordProgress.isClosed || !_wordProgress.hasListener) return;
    final rawStart = event.start;
    final rawEnd = event.end;
    if (rawStart == null || rawEnd == null) return;
    final text = _lineText[event.id];
    if (text == null || text.isEmpty) return;
    // External native TTS engines can report out-of-bounds or inverted ranges.
    final start = rawStart.clamp(0, text.length);
    final end = rawEnd.clamp(start, text.length);
    if (end <= start) return;
    _playClock ??= clock.stopwatch()..start();
    final elapsedMs = max(_lastWordElapsedMs, max(0, _playClock!.elapsedMilliseconds));
    _lastWordElapsedMs = elapsedMs;
    _wordProgress.add(
      SpeechWordProgress(
        text: text,
        start: start,
        end: end,
        word: text.substring(start, end),
        elapsedMs: elapsedMs,
      ),
    );
  }

  void _heard(CompanionVoiceEvent event) {
    if (_ended || !_open.contains(event.id)) return;
    switch (event.type) {
      case CompanionVoiceEventType.start:
        _startedIds.add(event.id);
        if (!_started) {
          unawaited(const DiagnosticsChannel().recordVoiceStage('playback_started'));
          _started = true;
          _playClock ??= clock.stopwatch()..start();
          if (!_events.isClosed) _events.add(SpeechOutStarted(fallbackToSystem: _fellBackToSystem));
        }
        final fallback = _fallbackIds.contains(event.id);
        if (_activeLineId != event.id) {
          _finishActiveLine();
          _activeLineId = event.id;
          // The system voice reuses the failed file's ID. Cached Edge word
          // boundaries and WAV levels say nothing about its actual duration.
          _activeLineDurationMs = fallback ? null : _lineDuration(event);
          _lineClock = clock.stopwatch()..start();
          _positions
            ..emit()
            ..syncTimer();
        }
        if (_lineIndex[event.id] case final chunkIndex?) {
          if (!_events.isClosed) {
            _events.add(
              SpeechOutChunkStarted(
                chunkIndex,
                fallback: fallback,
                positionMs: _completedDurationMs,
                durationMs: fallback ? null : _activeLineDurationMs,
              ),
            );
          }
        }
        onPlaying?.call(true);
        _animate(fallback ? null : event.loudness);
      case CompanionVoiceEventType.done || CompanionVoiceEventType.stopped || CompanionVoiceEventType.error:
        final lineText = _lineText.remove(event.id);
        if (event.type == CompanionVoiceEventType.error) _failed++;
        if (event.type == CompanionVoiceEventType.done) _saidLines.add(lineText ?? '');
        if (_activeLineId == event.id) {
          _finishActiveLine(completed: event.type == CompanionVoiceEventType.done);
        }
        _open.remove(event.id);
        final started = _startedIds.remove(event.id);
        final chunkIndex = _lineIndex.remove(event.id);
        _fallbackIds.remove(event.id);
        if (!started &&
            event.type != CompanionVoiceEventType.stopped &&
            chunkIndex != null &&
            !_events.isClosed) {
          _events.add(SpeechOutChunkFallback(chunkIndex, settled: true));
        }
        _release();
        if (_open.isEmpty) {
          _levels?.cancel();
          _positions.stopTimer();
          onPlaying?.call(false);
          if (_finished) {
            _finishLines();
          }
        }
      case CompanionVoiceEventType.range:
        if (_activeLineId != event.id) return;
        _emitWordProgress(event);
        // The phone's voice: a rough level while it speaks.
        if (!_events.isClosed) _events.add(SpeechOutLevel(0.4 + Random().nextDouble() * 0.4));
      case CompanionVoiceEventType.fallback:
        _fellBackToSystem = true;
        if (_fallbackIds.add(event.id) && _activeLineId == event.id) {
          // The failed player may have reported a start before handing off.
          // Wait for the system's own start before advancing again.
          _finishActiveLine();
        }
        if (_lineIndex[event.id] case final chunkIndex?) {
          if (!_events.isClosed) _events.add(SpeechOutChunkFallback(chunkIndex));
        }
    }
  }

  void _animate(List<double>? levels) {
    _levels?.cancel();
    if (levels == null || levels.isEmpty) return;
    var i = 0;
    _levels = Timer.periodic(const Duration(milliseconds: 40), (timer) {
      if (i >= levels.length || _events.isClosed) {
        timer.cancel();
        return;
      }
      _events.add(SpeechOutLevel(levels[i++]));
    });
  }

  /// Whole lines, as each finishes (the phone's voice tells no finer progress).
  @override
  String get heard => _joined(_saidLines);

  /// The phone's voice keeps its volume; the call's echo canceller copes.
  @override
  void duck(bool on) {}

  @override
  bool get canDuck => false;

  @override
  void stop() {
    if (_ended) return;
    if (_open.isNotEmpty && identical(_owners[_speaker], this)) _speaker.stop();
    _retire();
  }

  void _retire() {
    if (_ended) return;
    _open.clear();
    _startedIds.clear();
    _lineIndex.clear();
    _fallbackIds.clear();
    _held.clear();
    _close(const SpeechOutDone(natural: false));
    onPlaying?.call(false);
  }

  void _close(SpeechOutEvent last) {
    if (_ended) return;
    if (last is SpeechOutFailed) unawaited(const DiagnosticsChannel().recordVoiceStage('failed'));
    _ended = true;
    if (identical(_owners[_speaker], this)) _owners[_speaker] = null;
    _startedIds.clear();
    _lineIndex.clear();
    _fallbackIds.clear();
    _levels?.cancel();
    _playClock?.stop();
    _playClock = null;
    _lineClock?.stop();
    _lineClock = null;
    _activeLineId = null;
    _activeLineDurationMs = null;
    _lineText.clear();
    _positions.close();
    if (!_events.isClosed) {
      _events.add(last);
      unawaited(_events.close());
    }
    if (!_wordProgress.isClosed) unawaited(_wordProgress.close());
    unawaited(_sub.cancel());
  }
}

/// A voice for [settings]: DeepSeek's streamed, anything else through [speaker].
SpeechOut speechOutFor(
  CompanionVoiceSettings settings, {
  required DeepSeekSpeechResolver deepseek,
  required SpeechAudio audio,
  required CompanionSpeaker speaker,
  bool call = false,
  bool levels = false,
  bool preferSingleClip = false,
  DeepSeekSpeechFailure Function()? gap,
}) {
  if (Platform.operatingSystem == 'ohos' && settings is OhosSpeechVoiceSettings) {
    return _OhosDeepSeekOut(deepseek, audio, voice: settings.voice, call: call, levels: levels, gap: gap);
  }
  if (settings.source == CompanionVoiceSource.deepseek) {
    if (Platform.operatingSystem == 'ohos') {
      return _OhosDeepSeekOut(deepseek, audio, voice: settings.deepseekVoice, call: call, levels: levels, gap: gap);
    }
    return DeepSeekOut(deepseek, audio, voice: settings.deepseekVoice, call: call, levels: levels, gap: gap);
  }
  if (Platform.operatingSystem == 'ohos' && settings.source != CompanionVoiceSource.system) return _OhosUnavailableOut();
  speaker.settings = settings;
  if (Platform.operatingSystem == 'ohos') {
    final out = _OhosSystemOut(
      speaker,
      streaming: call,
      preferSingleClip: !call && preferSingleClip,
      onPlaying: call ? (on) => unawaited(audio.playing(on)) : null,
    );
    if (speaker is OhosSpeechSpeaker) speaker._attachSystemOut(out, call: call);
    return out;
  }
  return SpeakerOut(
    speaker,
    streaming: call,
    preferSingleClip: !call && preferSingleClip,
    onPlaying: call ? (on) => unawaited(audio.playing(on)) : null,
  );
}
