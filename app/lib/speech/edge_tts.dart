// Pure-Dart Microsoft Edge Read Aloud (Edge TTS) client.
// Zero API key, zero native binary footprint. Requires internet access and uses
// Microsoft Edge's public Read Aloud WebSocket endpoint; callers automatically
// fall back to system TTS on network/rate-limit errors (companion_voice.dart).

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../companion/companion_voice_source.dart';

/// Curated Chinese/English neural voices available on Edge TTS.
const edgeTtsVoices = <({String id, String label})>[
  (id: 'zh-CN-XiaoxiaoNeural', label: '晓晓（中文女声）'),
  (id: 'zh-CN-YunxiNeural', label: '云希（中文男声）'),
  (id: 'zh-CN-XiaoyiNeural', label: '晓伊（中文女声）'),
  (id: 'zh-CN-YunjianNeural', label: '云健（中文沉稳男声）'),
  (id: 'en-US-AriaNeural', label: 'Aria (English)'),
];

const edgeTtsDefaultVoice = 'zh-CN-XiaoxiaoNeural';

const _trustedClientToken = '6A5AA1D4EAFF4E9FB37E23D68491D6F4';
const _chromiumFullVersion = '143.0.3650.75';
const _secMsGecVersion = '1-$_chromiumFullVersion';
const _edgeWssBase =
    'wss://speech.platform.bing.com/consumer/speech/synthesize/readaloud/edge/v1';
const _edgeOrigin = 'chrome-extension://jdiccldimpdaibmpdkjnbmckianbfold';
const _edgeUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36 Edg/143.0.0.0';

/// Minimal WebSocket contract so unit tests can drive Edge TTS deterministically
/// without real network access.
abstract interface class EdgeTtsSocket {
  Stream<Object?> get stream;
  void send(String data);
  Future<void> close();
}

typedef EdgeTtsConnector = Future<EdgeTtsSocket> Function(Uri uri, Map<String, Object> headers);

class _IoEdgeTtsSocket implements EdgeTtsSocket {
  _IoEdgeTtsSocket(this._ws, this._client);
  final WebSocket _ws;
  final HttpClient _client;

  @override
  Stream<Object?> get stream => _ws;

  @override
  void send(String data) => _ws.add(data);

  @override
  Future<void> close() async {
    try {
      await _ws.close();
    } finally {
      _client.close(force: true);
    }
  }
}

EdgeTtsConnector _ioConnector(Duration connectTimeout, {Future<void>? cancel}) => (uri, headers) async {
  final client = HttpClient()..connectionTimeout = connectTimeout;
  var cancelled = false;
  if (cancel != null) {
    unawaited(
      cancel.then(
        (_) {
          cancelled = true;
          client.close(force: true);
        },
        onError: (_) {
          cancelled = true;
          client.close(force: true);
        },
      ),
    );
  }
  try {
    if (cancelled) {
      client.close(force: true);
      throw const CompanionVoiceError('cancelled');
    }
    final ws = await WebSocket.connect(uri.toString(), headers: headers, customClient: client);
    if (cancelled) {
      unawaited(ws.close().catchError((Object _) {}));
      client.close(force: true);
      throw const CompanionVoiceError('cancelled');
    }
    return _IoEdgeTtsSocket(ws, client);
  } catch (_) {
    client.close(force: true);
    rethrow;
  }
};

@visibleForTesting
EdgeTtsConnector debugEdgeTtsIoConnector(Duration connectTimeout, {Future<void>? cancel}) =>
    _ioConnector(connectTimeout, cancel: cancel);

/// Computes Microsoft Edge's 5-minute-bucketed `Sec-MS-GEC` SHA-256 token.
String computeEdgeSecMsGec(DateTime utcNow) {
  const winEpochOffsetSec = 11644473600;
  var sec = utcNow.toUtc().millisecondsSinceEpoch ~/ 1000 + winEpochOffsetSec;
  sec -= sec % 300;
  final ticks = sec * 10000000;
  return sha256.convert(utf8.encode('$ticks$_trustedClientToken')).toString().toUpperCase();
}

/// Builds the signed Edge TTS WebSocket URI.
Uri buildEdgeTtsUri({required DateTime utcNow, required String connectionId}) {
  final gec = computeEdgeSecMsGec(utcNow);
  return Uri.parse(_edgeWssBase).replace(
    queryParameters: {
      'TrustedClientToken': _trustedClientToken,
      'Sec-MS-GEC': gec,
      'Sec-MS-GEC-Version': _secMsGecVersion,
      'ConnectionId': connectionId,
    },
  );
}

/// Escapes XML entities and removes illegal XML control characters.
String escapeEdgeSsml(String input) {
  final cleaned = input.replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), ' ');
  return cleaned
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');
}

String _uuidHex32([Random? rng]) {
  final r = rng ?? Random.secure();
  final buf = StringBuffer();
  for (var i = 0; i < 16; i++) {
    buf.write(r.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return buf.toString();
}

String _jsTimestamp(DateTime utc) {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  String two(int n) => n.toString().padLeft(2, '0');
  final d = utc.toUtc();
  return '${days[d.weekday - 1]} ${months[d.month - 1]} ${two(d.day)} ${d.year} '
      '${two(d.hour)}:${two(d.minute)}:${two(d.second)} GMT+0000 (Coordinated Universal Time)';
}

const _edgeAudioPathPattern = r'(?:^|\r?\n)Path:audio(?:\r?\n|$)';
final _edgeAudioPathRe = RegExp(_edgeAudioPathPattern);
final _edgeTurnEndPathRe = RegExp(r'(?:^|\r?\n)Path:turn\.end(?:\r?\n|$)');
final _edgeAudioMetadataPathRe = RegExp(r'(?:^|\r?\n)Path:\s*audio\.metadata(?:\r?\n|$)');

/// One spoken word/token timing reported by Microsoft Edge TTS (`WordBoundary`).
final class EdgeWordBoundary {
  const EdgeWordBoundary({
    required this.offsetMs,
    required this.durationMs,
    required this.text,
  });

  /// Start time from the beginning of the synthesized audio, in milliseconds.
  final int offsetMs;

  /// Spoken duration of this token, in milliseconds.
  final int durationMs;

  /// Spoken token text.
  final String text;

  /// End time (`offsetMs + durationMs`) in milliseconds.
  int get endMs => offsetMs + durationMs;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EdgeWordBoundary &&
          other.offsetMs == offsetMs &&
          other.durationMs == durationMs &&
          other.text == text;

  @override
  int get hashCode => Object.hash(offsetMs, durationMs, text);

  @override
  String toString() => 'EdgeWordBoundary($offsetMs..${endMs}ms, "$text")';
}

/// Estimates audio duration in milliseconds by walking valid MPEG-1/2/2.5 audio
/// frames in [bytes] (skipping an optional ID3v2 header).
///
/// Returns `0` when [bytes] does not contain at least one complete valid MPEG
/// audio frame (e.g. empty, truncated test stubs, or non-MP3 payloads).
int estimateMp3DurationMs(Uint8List bytes) {
  if (bytes.length < 4) return 0;

  var offset = 0;
  // Skip optional ID3v2 header (10 bytes + syncsafe payload size + optional footer).
  if (bytes.length >= 10 &&
      bytes[0] == 0x49 &&
      bytes[1] == 0x44 &&
      bytes[2] == 0x33 &&
      (bytes[6] & 0x80) == 0 &&
      (bytes[7] & 0x80) == 0 &&
      (bytes[8] & 0x80) == 0 &&
      (bytes[9] & 0x80) == 0) {
    final tagSize = (bytes[6] << 21) | (bytes[7] << 14) | (bytes[8] << 7) | bytes[9];
    final footerSize = (bytes[5] & 0x10) != 0 ? 10 : 0;
    offset = 10 + tagSize + footerSize;
    if (offset >= bytes.length) return 0;
  }

  const mpeg1Layer1 = [0, 32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448];
  const mpeg1Layer2 = [0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384];
  const mpeg1Layer3 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320];
  const mpeg2Layer1 = [0, 32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256];
  const mpeg2Layer23 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160];

  const srMpeg1 = [44100, 48000, 32000];
  const srMpeg2 = [22050, 24000, 16000];
  const srMpeg25 = [11025, 12000, 8000];

  var totalSeconds = 0.0;
  var frames = 0;

  while (offset + 4 <= bytes.length) {
    // Stop cleanly at a trailing ID3v1 tag ("TAG" in final 128 bytes).
    if (frames > 0 &&
        bytes.length - offset == 128 &&
        bytes[offset] == 0x54 &&
        bytes[offset + 1] == 0x41 &&
        bytes[offset + 2] == 0x47) {
      break;
    }

    final b0 = bytes[offset];
    final b1 = bytes[offset + 1];
    if (b0 != 0xFF || (b1 & 0xE0) != 0xE0) {
      offset++;
      continue;
    }

    final versionBits = (b1 >> 3) & 0x03;
    final layerBits = (b1 >> 1) & 0x03;
    final b2 = bytes[offset + 2];
    final bitrateIdx = (b2 >> 4) & 0x0F;
    final sampleRateIdx = (b2 >> 2) & 0x03;
    final padding = (b2 >> 1) & 0x01;

    if (versionBits == 1 || layerBits == 0 || bitrateIdx == 0 || bitrateIdx == 15 || sampleRateIdx == 3) {
      offset++;
      continue;
    }

    final isMpeg1 = versionBits == 3;
    final bitrateKbps = switch (layerBits) {
      3 => isMpeg1 ? mpeg1Layer1[bitrateIdx] : mpeg2Layer1[bitrateIdx],
      2 => isMpeg1 ? mpeg1Layer2[bitrateIdx] : mpeg2Layer23[bitrateIdx],
      1 => isMpeg1 ? mpeg1Layer3[bitrateIdx] : mpeg2Layer23[bitrateIdx],
      _ => 0,
    };
    final sampleRate = switch (versionBits) {
      3 => srMpeg1[sampleRateIdx],
      2 => srMpeg2[sampleRateIdx],
      0 => srMpeg25[sampleRateIdx],
      _ => 0,
    };
    if (bitrateKbps <= 0 || sampleRate <= 0) {
      offset++;
      continue;
    }

    final samplesPerFrame = switch (layerBits) {
      3 => 384,
      2 => 1152,
      1 => isMpeg1 ? 1152 : 576,
      _ => 0,
    };
    final bitrateBps = bitrateKbps * 1000;
    final frameSize = layerBits == 3
        ? ((12 * bitrateBps) ~/ sampleRate + padding) * 4
        : ((samplesPerFrame ~/ 8) * bitrateBps) ~/ sampleRate + padding;
    if (frameSize < 4 || offset + frameSize > bytes.length) {
      if (frames > 0) break;
      offset++;
      continue;
    }

    totalSeconds += samplesPerFrame / sampleRate;
    frames++;
    offset += frameSize;
  }

  return frames > 0 ? (totalSeconds * 1000).round() : 0;
}

/// Synthesized Edge TTS audio paired with its millisecond word timings.
final class EdgeTtsSynthesisResult {
  const EdgeTtsSynthesisResult({
    required this.audio,
    required this.boundaries,
  });

  final CompanionVoiceAudio audio;
  final List<EdgeWordBoundary> boundaries;

  /// Total spoken duration inferred from the latest word boundary end, or
  /// falling back to the synthesized MP3 audio duration when boundaries are
  /// absent. Returns `0` when neither is available.
  int get inferredDurationMs {
    var maxEnd = 0;
    for (final b in boundaries) {
      if (b.endMs > maxEnd) maxEnd = b.endMs;
    }
    if (maxEnd > 0) return maxEnd;
    final explicit = audio.durationMs;
    if (explicit != null && explicit > 0) return explicit;
    return audio.ext == 'mp3' ? estimateMp3DurationMs(audio.bytes) : 0;
  }
}

/// Converts a playback speed multiplier (`0.8` -> `'-20%'`, `1.0` -> `'+0%'`,
/// `1.25` -> `'+25%'`, `1.5` -> `'+50%'`) into Edge SSML `<prosody rate="...">`.
String edgeTtsRateForSpeed(double speed) {
  if (!speed.isFinite) return '+0%';
  final clamped = speed.clamp(0.5, 2.0);
  final pct = ((clamped - 1.0) * 100).round();
  return pct >= 0 ? '+$pct%' : '$pct%';
}

/// Structured HTTP handshake failure carrying an explicit HTTP [statusCode].
final class EdgeTtsHttpException implements HttpException {
  const EdgeTtsHttpException(
    this.statusCode, [
    this.message = 'Edge TTS HTTP handshake failed',
    this.uri,
  ]);

  final int statusCode;

  @override
  final String message;

  @override
  final Uri? uri;

  @override
  String toString() => 'EdgeTtsHttpException: HTTP status code: $statusCode ($message)';
}

/// Fast WebSocket connect timeout so offline, firewalled, or slow-handshake
/// networks fail over cleanly in <=3s instead of blocking for the full
/// synthesis stream budget.
const Duration edgeTtsDefaultConnectTimeout = Duration(milliseconds: 2500);

enum _EdgeTtsCircuitReason {
  auth403,
  network,
}

/// Cooldown after Microsoft's Edge endpoint rejects a WebSocket handshake with
/// HTTP 403, so subsequent chunks fail fast (0ms) and fall back to system TTS.
const Duration _edgeTtsAuthCooldown = Duration(minutes: 5);

/// Cooldown after consecutive Edge TTS network (`SocketException` or
/// connect-timeout) failures so subsequent chunks immediately fall back to
/// system/alternate TTS instead of stalling on every step.
const Duration _edgeTtsNetworkCooldown = Duration(seconds: 60);

/// Consecutive `SocketException` / connect-timeout failures within
/// [_edgeTtsNetworkCooldown] required to open the 60-second network cooldown.
const int _edgeTtsNetworkFailureThreshold = 2;

DateTime? _edgeTtsBlockedUntil;
DateTime? _edgeTtsTrippedAt;
_EdgeTtsCircuitReason? _edgeTtsCircuitReason;
int _edgeTtsCircuitEpoch = 0;
int _edgeTtsSuccessEpoch = 0;
int _edgeTtsConsecutiveNetworkFailures = 0;
DateTime? _edgeTtsLastNetworkFailureAt;
DateTime Function() _edgeTtsCircuitClock = DateTime.now;

final _wsHttpStatusRe = RegExp(r'(?:^|,\s*)HTTP status code:\s*(\d{3})\b');
final _httpStatusRe = RegExp(r'\bHTTP(?:/\d(?:\.\d)?)?\s+(?:status(?:\s+code)?:\s*)?(\d{3})\b');

/// Extracts an explicit HTTP status code from structured WebSocket/HTTP
/// handshake errors, returning `null` for network/timeout/generic errors so
/// incidental "403" substrings never trip the breaker.
int? _edgeTtsHandshakeStatusCode(Object err) {
  if (err is EdgeTtsHttpException) return err.statusCode;
  if (err is WebSocketException) {
    if (err.httpStatusCode != null) return err.httpStatusCode;
    final match = _wsHttpStatusRe.firstMatch(err.message);
    return match == null ? null : int.tryParse(match.group(1)!);
  }
  if (err is HttpException) {
    final match = _httpStatusRe.firstMatch(err.message);
    return match == null ? null : int.tryParse(match.group(1)!);
  }
  return null;
}

bool _isEdgeTtsAuthRejection(Object err) =>
    _edgeTtsHandshakeStatusCode(err) == HttpStatus.forbidden;

void _openEdgeTtsCircuit({
  required DateTime failedAt,
  required Duration cooldown,
  required _EdgeTtsCircuitReason reason,
}) {
  final utc = failedAt.toUtc();
  final until = utc.add(cooldown);
  final upgradingReason =
      reason == _EdgeTtsCircuitReason.auth403 && _edgeTtsCircuitReason == _EdgeTtsCircuitReason.network;
  if (_edgeTtsBlockedUntil != null && !until.isAfter(_edgeTtsBlockedUntil!) && !upgradingReason) {
    return;
  }
  _edgeTtsCircuitEpoch++;
  _edgeTtsConsecutiveNetworkFailures = 0;
  _edgeTtsLastNetworkFailureAt = null;
  if (_edgeTtsTrippedAt == null || utc.isAfter(_edgeTtsTrippedAt!)) {
    _edgeTtsTrippedAt = utc;
  }
  if (_edgeTtsBlockedUntil == null || until.isAfter(_edgeTtsBlockedUntil!)) {
    _edgeTtsBlockedUntil = until;
  }
  _edgeTtsCircuitReason = reason;
}

void _tripEdgeTtsCircuitBreaker(
  DateTime failedAt, {
  required int circuitEpochAtStart,
  required int successEpochAtStart,
}) {
  if (successEpochAtStart != _edgeTtsSuccessEpoch) return;
  if (_edgeTtsCircuitReason == _EdgeTtsCircuitReason.auth403 &&
      circuitEpochAtStart != _edgeTtsCircuitEpoch) {
    return;
  }
  _openEdgeTtsCircuit(
    failedAt: failedAt,
    cooldown: _edgeTtsAuthCooldown,
    reason: _EdgeTtsCircuitReason.auth403,
  );
}

void _recordEdgeTtsNetworkFailure({
  required DateTime failedAt,
  required int circuitEpochAtStart,
  required int successEpochAtStart,
}) {
  // Ignore stale failures from requests that started before a newer breaker
  // trip or before a newer request already proved Edge connectivity recovered.
  if (circuitEpochAtStart != _edgeTtsCircuitEpoch) return;
  if (successEpochAtStart != _edgeTtsSuccessEpoch) return;
  final utc = failedAt.toUtc();
  final last = _edgeTtsLastNetworkFailureAt;
  if (last == null || utc.isBefore(last) || utc.difference(last) > _edgeTtsNetworkCooldown) {
    _edgeTtsConsecutiveNetworkFailures = 1;
  } else {
    _edgeTtsConsecutiveNetworkFailures++;
  }
  _edgeTtsLastNetworkFailureAt = utc;
  if (_edgeTtsConsecutiveNetworkFailures >= _edgeTtsNetworkFailureThreshold) {
    _openEdgeTtsCircuit(
      failedAt: utc,
      cooldown: _edgeTtsNetworkCooldown,
      reason: _EdgeTtsCircuitReason.network,
    );
  }
}

CompanionVoiceError _edgeTtsCircuitOpenError() =>
    _edgeTtsCircuitReason == _EdgeTtsCircuitReason.network
        ? const CompanionVoiceError('edge-tts network cooldown')
        : const CompanionVoiceError('edge-tts 403 cooldown');

void _recordEdgeTtsSuccess({required int circuitEpochAtStart}) {
  // A concurrent request started before a newer breaker trip must not clear the
  // newly opened cooldown window or reset its failure state when it resolves late.
  if (circuitEpochAtStart != _edgeTtsCircuitEpoch) return;
  _edgeTtsSuccessEpoch++;
  _edgeTtsConsecutiveNetworkFailures = 0;
  _edgeTtsLastNetworkFailureAt = null;
  _edgeTtsBlockedUntil = null;
  _edgeTtsTrippedAt = null;
  _edgeTtsCircuitReason = null;
}

/// Returns whether the Edge TTS circuit breaker (403 or network cooldown) is
/// currently open at [now].
bool isEdgeTtsCircuitOpen([DateTime? now]) {
  final until = _edgeTtsBlockedUntil;
  if (until == null) return false;
  final current = (now ?? _edgeTtsCircuitClock()).toUtc();
  final trippedAt = _edgeTtsTrippedAt;
  if (!current.isBefore(until) || (trippedAt != null && current.isBefore(trippedAt))) {
    _edgeTtsBlockedUntil = null;
    _edgeTtsTrippedAt = null;
    _edgeTtsCircuitReason = null;
    _edgeTtsConsecutiveNetworkFailures = 0;
    _edgeTtsLastNetworkFailureAt = null;
    return false;
  }
  return true;
}

/// Resets the Edge TTS circuit breaker state and restores the default clock.
@visibleForTesting
void resetEdgeTtsCircuitBreaker() {
  _edgeTtsBlockedUntil = null;
  _edgeTtsTrippedAt = null;
  _edgeTtsCircuitReason = null;
  _edgeTtsCircuitEpoch = 0;
  _edgeTtsSuccessEpoch = 0;
  _edgeTtsConsecutiveNetworkFailures = 0;
  _edgeTtsLastNetworkFailureAt = null;
  _edgeTtsCircuitClock = DateTime.now;
}

/// Overrides the default wall clock read by the Edge TTS circuit breaker
/// when callers omit `clock`.
@visibleForTesting
void setEdgeTtsCircuitBreakerClock(DateTime Function()? clock) {
  _edgeTtsCircuitClock = clock ?? DateTime.now;
}

String _defaultEdgeTtsRate = '+0%';

/// Active default SSML rate used when callers omit `rate`.
String get edgeTtsDefaultRate => _defaultEdgeTtsRate;

/// Updates the default Edge TTS SSML rate from a playback speed multiplier so
/// existing callers (`companion_voice_source.dart`) automatically match the
/// active read-aloud speed and hit prefetched [EdgeTtsCache] entries.
void setEdgeTtsDefaultSpeed(double speed) {
  _defaultEdgeTtsRate = edgeTtsRateForSpeed(speed);
}

final class _AbortSignal {
  final _completer = Completer<void>();
  final _listeners = <void Function()>[];
  bool _aborted = false;

  Future<void> get future => _completer.future;

  void onAbort(void Function() listener) {
    if (_aborted) {
      listener();
    } else {
      _listeners.add(listener);
    }
  }

  void abort() {
    if (_aborted) return;
    _aborted = true;
    final copy = List<void Function()>.of(_listeners);
    _listeners.clear();
    for (final fn in copy) {
      fn();
    }
    if (!_completer.isCompleted) _completer.complete();
  }
}

final class _InFlightControl {
  _InFlightControl(this.future, this._onAllCancelled);

  final Future<EdgeTtsSynthesisResult> future;
  final void Function() _onAllCancelled;
  int _waiters = 0;
  bool _settled = false;

  void attach() {
    _waiters++;
  }

  void detach({required bool cancelled}) {
    if (_waiters > 0) _waiters--;
    if (cancelled && _waiters == 0 && !_settled) {
      _onAllCancelled();
    }
  }

  void markSettled() {
    _settled = true;
  }
}

/// Bounded in-memory LRU cache for synthesized Edge TTS audio + word timings,
/// keyed by `voice|rate|trimmedText`, with in-flight request deduplication.
final class EdgeTtsCache {
  EdgeTtsCache({this.maxEntries = 24}) : assert(maxEntries > 0);

  final int maxEntries;
  final LinkedHashMap<String, EdgeTtsSynthesisResult> _entries = LinkedHashMap();
  final Map<String, Future<EdgeTtsSynthesisResult>> _inFlight = {};
  final Map<String, _InFlightControl> _inFlightControls = {};

  /// Canonical cache key: `voice|rate|trimmedText`.
  static String keyFor({
    required String voice,
    required String rate,
    required String text,
  }) {
    final safeVoice = voice.trim().isEmpty ? edgeTtsDefaultVoice : voice.trim();
    final safeRate = rate.trim().isEmpty ? '+0%' : rate.trim();
    return '$safeVoice|$safeRate|${text.trim()}';
  }

  int get length => _entries.length;
  bool get isEmpty => _entries.isEmpty;

  /// Returns the cached result for [key], promoting it to most-recently-used.
  EdgeTtsSynthesisResult? get(String key) {
    final hit = _entries.remove(key);
    if (hit == null) return null;
    _entries[key] = hit;
    return hit;
  }

  /// Returns the cached result for [key] without modifying LRU recency order.
  EdgeTtsSynthesisResult? peek(String key) => _entries[key];

  /// Stores [value] under [key], evicting the least-recently-used entry when
  /// capacity exceeds [maxEntries].
  void put(String key, EdgeTtsSynthesisResult value) {
    _entries.remove(key);
    _entries[key] = value;
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  /// Returns an active in-flight synthesis future for [key], if any.
  Future<EdgeTtsSynthesisResult>? inFlight(String key) => _inFlight[key];

  /// Tracks [future] as in-flight for [key], caching its result on success ONLY
  /// if [future] is still the active in-flight request (so [clear] never
  /// resurrects stale entries), and clearing the in-flight entry once settled.
  Future<EdgeTtsSynthesisResult> trackInFlight(
    String key,
    Future<EdgeTtsSynthesisResult> future,
  ) {
    _inFlight[key] = future;
    unawaited(
      future.then<void>(
        (result) {
          if (identical(_inFlight[key], future)) {
            put(key, result);
            _inFlight.remove(key);
            _inFlightControls.remove(key)?.markSettled();
          }
        },
        onError: (Object _) {
          if (identical(_inFlight[key], future)) {
            _inFlight.remove(key);
            _inFlightControls.remove(key)?.markSettled();
          }
        },
      ),
    );
    return future;
  }

  _InFlightControl _trackManagedInFlight(
    String key,
    Future<EdgeTtsSynthesisResult> future,
    void Function() onAllCancelled,
  ) {
    final ctrl = _InFlightControl(future, () {
      if (identical(_inFlight[key], future)) {
        _inFlight.remove(key);
        _inFlightControls.remove(key);
      }
      onAllCancelled();
    });
    _inFlightControls[key] = ctrl;
    trackInFlight(key, future);
    return ctrl;
  }

  _InFlightControl? _controlFor(String key, Future<EdgeTtsSynthesisResult> future) {
    final ctrl = _inFlightControls[key];
    if (ctrl != null && identical(ctrl.future, future)) return ctrl;
    return null;
  }

  void remove(String key) => _entries.remove(key);

  void clear() {
    _entries.clear();
    _inFlight.clear();
    _inFlightControls.clear();
  }
}

/// Shared bounded LRU cache (max 24 entries) used by [fetchEdgeTts],
/// [fetchEdgeTtsWithTimings], and [prefetchEdgeTts].
final EdgeTtsCache edgeTtsCache = EdgeTtsCache(maxEntries: 24);

/// Parses a Microsoft Edge `Path:audio.metadata` text WebSocket frame into
/// millisecond [EdgeWordBoundary] entries (1 ms = 10,000 ticks).
///
/// Returns an empty list for non-metadata frames, malformed JSON, or metadata
/// entries that are not `WordBoundary`.
List<EdgeWordBoundary> parseEdgeWordBoundaryFrame(String textFrame) {
  final crlfSep = textFrame.indexOf('\r\n\r\n');
  final lfSep = crlfSep >= 0 ? -1 : textFrame.indexOf('\n\n');
  final sepIndex = crlfSep >= 0 ? crlfSep : lfSep;
  if (sepIndex < 0) return const [];
  final sepLen = crlfSep >= 0 ? 4 : 2;
  final header = textFrame.substring(0, sepIndex);
  if (!_edgeAudioMetadataPathRe.hasMatch(header)) return const [];

  final body = textFrame.substring(sepIndex + sepLen).trim();
  if (body.isEmpty) return const [];

  final Object? decoded;
  try {
    decoded = jsonDecode(body);
  } on FormatException {
    return const [];
  }
  if (decoded is! Map) return const [];
  final metadata = decoded['Metadata'];
  if (metadata is! List || metadata.isEmpty) return const [];

  final out = <EdgeWordBoundary>[];
  for (final item in metadata) {
    if (item is! Map || item['Type'] != 'WordBoundary') continue;
    final data = item['Data'];
    if (data is! Map) continue;
    final rawOffset = data['Offset'];
    final rawDuration = data['Duration'];
    if (rawOffset is! num || rawDuration is! num) continue;
    if (!rawOffset.isFinite || !rawDuration.isFinite) continue;

    final textObj = data['text'] ?? data['Text'];
    String? rawText;
    if (textObj is Map) {
      final candidate = textObj['Text'] ?? textObj['text'];
      if (candidate is String) rawText = candidate;
    } else if (textObj is String) {
      rawText = textObj;
    }
    if (rawText == null || rawText.isEmpty) continue;

    // Microsoft Edge reports offsets/durations in 100-ns ticks (10,000 ticks = 1 ms).
    final offsetMs = (rawOffset / 10000).round();
    final durationMs = (rawDuration / 10000).round();
    if (offsetMs < 0 || durationMs < 0) continue;
    out.add(EdgeWordBoundary(offsetMs: offsetMs, durationMs: durationMs, text: rawText));
  }
  return out;
}

/// Extracts audio bytes from a binary Edge TTS WebSocket frame, or null when the
/// frame is not a `Path:audio` chunk.
Uint8List? extractEdgeAudioFrame(List<int> frame) {
  if (frame.length < 2) return null;
  final headerLen = (frame[0] << 8) | frame[1];
  final bodyStart = 2 + headerLen;
  if (bodyStart > frame.length) return null;
  final header = utf8.decode(frame.sublist(2, bodyStart), allowMalformed: true);
  if (!_edgeAudioPathRe.hasMatch(header)) return null;
  return Uint8List.fromList(frame.sublist(bodyStart));
}

Future<EdgeTtsSynthesisResult> _awaitSharedInFlight(
  Future<EdgeTtsSynthesisResult> shared, {
  required _InFlightControl? ctrl,
  required Duration timeout,
  required Future<void>? cancel,
}) async {
  ctrl?.attach();
  var detached = false;
  void detach({required bool cancelled}) {
    if (detached) return;
    detached = true;
    ctrl?.detach(cancelled: cancelled);
  }

  try {
    if (cancel == null) {
      final result = await shared.timeout(timeout);
      detach(cancelled: false);
      return result;
    }
    final racers = <Future<EdgeTtsSynthesisResult>>[
      shared,
      cancel.then<EdgeTtsSynthesisResult>(
        (_) => throw const CompanionVoiceError('cancelled'),
        onError: (_) => throw const CompanionVoiceError('cancelled'),
      ),
    ];
    final result = await Future.any(racers).timeout(timeout);
    detach(cancelled: false);
    return result;
  } on TimeoutException {
    detach(cancelled: true);
    throw const CompanionVoiceError('edge-tts timeout');
  } on Object {
    detach(cancelled: true);
    rethrow;
  }
}

/// Synthesizes one sentence of [text] into MP3 bytes plus [EdgeWordBoundary]
/// millisecond timings using Edge TTS.
///
/// Enforces a fast WebSocket handshake budget ([connectTimeout], clamped to
/// [timeout]) separate from the overall synthesis stream [timeout], closes any
/// late-completing socket on timeout/cancellation, rejects truncated streams
/// that close before `Path:turn.end`, and hits [cache] (defaulting to
/// [edgeTtsCache]) with 0ms latency when warm. Deduplicates in-flight requests
/// even when [cancel] is provided, aborting the underlying connection only when
/// every waiting caller cancels or times out.
Future<EdgeTtsSynthesisResult> fetchEdgeTtsWithTimings(
  String text, {
  String voice = edgeTtsDefaultVoice,
  String? rate,
  Duration timeout = const Duration(seconds: 20),
  Duration connectTimeout = edgeTtsDefaultConnectTimeout,
  Future<void>? cancel,
  EdgeTtsConnector? connect,
  DateTime Function()? clock,
  String Function()? idGenerator,
  EdgeTtsCache? cache,
  bool useCache = true,
  bool bypassCircuitBreaker = false,
}) async {
  final trimmed = text.trim();
  if (trimmed.isEmpty) throw const CompanionVoiceError('empty text');

  final effectiveClock = clock ?? _edgeTtsCircuitClock;
  final safeVoice = voice.trim().isEmpty ? edgeTtsDefaultVoice : voice.trim();
  final effectiveRate = (rate == null || rate.trim().isEmpty) ? _defaultEdgeTtsRate : rate.trim();
  // During cooldown a settings preview must open a fresh connection. Neither
  // cached audio nor an older in-flight request proves that Edge recovered.
  final probe = bypassCircuitBreaker && isEdgeTtsCircuitOpen(effectiveClock().toUtc());
  final activeCache = useCache && !probe ? (cache ?? edgeTtsCache) : null;
  final cacheKey = EdgeTtsCache.keyFor(voice: safeVoice, rate: effectiveRate, text: trimmed);

  if (activeCache != null) {
    final cached = activeCache.get(cacheKey);
    if (cached != null) return cached;

    if (!bypassCircuitBreaker && isEdgeTtsCircuitOpen(effectiveClock().toUtc())) {
      throw _edgeTtsCircuitOpenError();
    }

    final pending = activeCache.inFlight(cacheKey);
    if (pending != null) {
      final ctrl = activeCache._controlFor(cacheKey, pending);
      return _awaitSharedInFlight(pending, ctrl: ctrl, timeout: timeout, cancel: cancel);
    }

    final signal = _AbortSignal();
    final future = _synthesizeEdgeTts(
      trimmed,
      safeVoice: safeVoice,
      rate: effectiveRate,
      timeout: timeout,
      connectTimeout: connectTimeout,
      abortSignal: signal,
      connect: connect,
      clock: effectiveClock,
      idGenerator: idGenerator,
    );
    final ctrl = activeCache._trackManagedInFlight(cacheKey, future, signal.abort);
    return _awaitSharedInFlight(future, ctrl: ctrl, timeout: timeout, cancel: cancel);
  }

  if (!bypassCircuitBreaker && isEdgeTtsCircuitOpen(effectiveClock().toUtc())) {
    throw _edgeTtsCircuitOpenError();
  }

  final signal = cancel == null ? null : _AbortSignal();
  if (cancel != null && signal != null) {
    unawaited(
      cancel.then(
        (_) => signal.abort(),
        onError: (_) => signal.abort(),
      ),
    );
  }
  return _synthesizeEdgeTts(
    trimmed,
    safeVoice: safeVoice,
    rate: effectiveRate,
    timeout: timeout,
    connectTimeout: connectTimeout,
    abortSignal: signal,
    connect: connect,
    clock: effectiveClock,
    idGenerator: idGenerator,
  );
}

Future<EdgeTtsSynthesisResult> _synthesizeEdgeTts(
  String trimmed, {
  required String safeVoice,
  required String rate,
  required Duration timeout,
  Duration connectTimeout = edgeTtsDefaultConnectTimeout,
  _AbortSignal? abortSignal,
  EdgeTtsConnector? connect,
  DateTime Function()? clock,
  String Function()? idGenerator,
}) async {
  final wall = Stopwatch()..start();
  Duration remaining() {
    final left = timeout - wall.elapsed;
    return left.isNegative ? Duration.zero : left;
  }

  Duration connectBudget() {
    final left = remaining();
    final effective = connectTimeout.isNegative ? Duration.zero : connectTimeout;
    return effective < left ? effective : left;
  }

  final effectiveClock = clock ?? _edgeTtsCircuitClock;
  final startedAt = effectiveClock().toUtc();
  final circuitEpochAtStart = _edgeTtsCircuitEpoch;
  final successEpochAtStart = _edgeTtsSuccessEpoch;
  final nextId = idGenerator ?? _uuidHex32;
  final connId = nextId();
  final reqId = nextId();
  final muid = nextId().toUpperCase();
  final lang = safeVoice.split('-').take(2).join('-');
  final uri = buildEdgeTtsUri(utcNow: startedAt, connectionId: connId);
  final headers = <String, Object>{
    'Pragma': 'no-cache',
    'Cache-Control': 'no-cache',
    'Origin': _edgeOrigin,
    'User-Agent': _edgeUserAgent,
    'Cookie': 'muid=$muid;',
  };

  EdgeTtsSocket? socket;
  var aborted = false;
  var connected = false;
  var sawTurnEnd = false;
  final audio = BytesBuilder(copy: false);
  final boundaries = <EdgeWordBoundary>[];
  final abort = Completer<void>();

  void triggerAbort() {
    aborted = true;
    if (!abort.isCompleted) abort.complete();
    unawaited(socket?.close().catchError((Object _) {}));
  }

  abortSignal?.onAbort(triggerAbort);

  try {
    if (aborted) throw const CompanionVoiceError('cancelled');
    final handshakeTimeout = connectBudget();
    if (handshakeTimeout <= Duration.zero) throw TimeoutException('edge-tts timeout');
    final connector = connect ?? _ioConnector(handshakeTimeout, cancel: abort.future);
    final connectFuture = connector(uri, headers);
    // Prevent socket leaks if the handshake succeeds after timeout or cancellation.
    unawaited(
      connectFuture.then(
        (ws) {
          if (aborted) unawaited(ws.close().catchError((Object _) {}));
        },
        onError: (Object _) {},
      ),
    );

    final racers = <Future<EdgeTtsSocket>>[
      connectFuture,
      if (abortSignal != null)
        abort.future.then<EdgeTtsSocket>((_) => throw const CompanionVoiceError('cancelled')),
    ];
    socket = await Future.any(racers).timeout(handshakeTimeout);
    if (aborted) throw const CompanionVoiceError('cancelled');
    connected = true;

    final ts = _jsTimestamp(startedAt);
    socket.send(
      'X-Timestamp:$ts\r\n'
      'Content-Type:application/json; charset=utf-8\r\n'
      'Path:speech.config\r\n\r\n'
      '{"context":{"synthesis":{"audio":{"metadataoptions":{'
      '"sentenceBoundaryEnabled":"false","wordBoundaryEnabled":"true"},'
      '"outputFormat":"audio-24khz-48kbitrate-mono-mp3"}}}}\r\n',
    );
    final ssml =
        "<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xml:lang='${escapeEdgeSsml(lang)}'>"
        "<voice name='${escapeEdgeSsml(safeVoice)}'>"
        "<prosody pitch='+0Hz' rate='${escapeEdgeSsml(rate)}' volume='+0%'>"
        '${escapeEdgeSsml(trimmed)}'
        '</prosody></voice></speak>';
    socket.send(
      'X-RequestId:$reqId\r\n'
      'Content-Type:application/ssml+xml\r\n'
      'X-Timestamp:${ts}Z\r\n'
      'Path:ssml\r\n\r\n'
      '$ssml',
    );

    final done = Completer<void>();
    unawaited(done.future.catchError((Object _) {}));
    late final StreamSubscription<Object?> sub;
    sub = socket.stream.listen(
      (event) {
        if (event is List<int>) {
          final chunk = extractEdgeAudioFrame(event);
          if (chunk != null && chunk.isNotEmpty) audio.add(chunk);
        } else if (event is String) {
          if (_edgeTurnEndPathRe.hasMatch(event)) {
            sawTurnEnd = true;
            if (!done.isCompleted) done.complete();
          } else {
            final parsed = parseEdgeWordBoundaryFrame(event);
            if (parsed.isNotEmpty) boundaries.addAll(parsed);
          }
        }
      },
      onError: (Object err) {
        if (!done.isCompleted) done.completeError(err);
      },
      onDone: () {
        if (!done.isCompleted) {
          if (sawTurnEnd) {
            done.complete();
          } else {
            done.completeError(const CompanionVoiceError('edge-tts premature close'));
          }
        }
      },
      cancelOnError: true,
    );

    try {
      final left = remaining();
      if (left <= Duration.zero) throw TimeoutException('edge-tts timeout');
      final streamRacers = <Future<void>>[
        done.future,
        if (abortSignal != null) abort.future,
      ];
      await Future.any(streamRacers).timeout(left);
      if (aborted) throw const CompanionVoiceError('cancelled');
    } finally {
      await sub.cancel();
    }
  } on TimeoutException {
    final wasAborted = aborted;
    triggerAbort();
    if (wasAborted) throw const CompanionVoiceError('cancelled');
    if (!connected) {
      _recordEdgeTtsNetworkFailure(
        failedAt: effectiveClock().toUtc(),
        circuitEpochAtStart: circuitEpochAtStart,
        successEpochAtStart: successEpochAtStart,
      );
    }
    throw const CompanionVoiceError('edge-tts timeout');
  } on CompanionVoiceError {
    aborted = true;
    rethrow;
  } on Object catch (err) {
    final wasAborted = aborted;
    aborted = true;
    if (wasAborted) throw const CompanionVoiceError('cancelled');
    if (_isEdgeTtsAuthRejection(err)) {
      _tripEdgeTtsCircuitBreaker(
        effectiveClock().toUtc(),
        circuitEpochAtStart: circuitEpochAtStart,
        successEpochAtStart: successEpochAtStart,
      );
    } else if (err is SocketException) {
      _recordEdgeTtsNetworkFailure(
        failedAt: effectiveClock().toUtc(),
        circuitEpochAtStart: circuitEpochAtStart,
        successEpochAtStart: successEpochAtStart,
      );
    }
    throw CompanionVoiceError('edge-tts ${err.toString().split('\n').first}');
  } finally {
    aborted = true;
    unawaited(socket?.close().catchError((Object _) {}));
  }

  final bytes = audio.takeBytes();
  if (bytes.isEmpty) throw const CompanionVoiceError('edge-tts empty reply');
  _recordEdgeTtsSuccess(circuitEpochAtStart: circuitEpochAtStart);
  var boundaryEndMs = 0;
  for (final b in boundaries) {
    if (b.endMs > boundaryEndMs) boundaryEndMs = b.endMs;
  }
  final mp3DurationMs = boundaryEndMs > 0 ? boundaryEndMs : estimateMp3DurationMs(bytes);
  return EdgeTtsSynthesisResult(
    audio: CompanionVoiceAudio(
      bytes,
      'mp3',
      durationMs: mp3DurationMs > 0 ? mp3DurationMs : null,
    ),
    boundaries: List<EdgeWordBoundary>.unmodifiable(boundaries),
  );
}

/// Synthesizes one sentence of [text] into MP3 bytes using Edge TTS.
///
/// Delegates to [fetchEdgeTtsWithTimings] (sharing timeout, cancellation,
/// truncation validation, and LRU caching) and returns only the audio payload.
Future<CompanionVoiceAudio> fetchEdgeTts(
  String text, {
  String voice = edgeTtsDefaultVoice,
  String? rate,
  Duration timeout = const Duration(seconds: 20),
  Duration connectTimeout = edgeTtsDefaultConnectTimeout,
  Future<void>? cancel,
  EdgeTtsConnector? connect,
  DateTime Function()? clock,
  String Function()? idGenerator,
  EdgeTtsCache? cache,
  bool useCache = true,
  bool bypassCircuitBreaker = false,
}) async {
  final result = await fetchEdgeTtsWithTimings(
    text,
    voice: voice,
    rate: rate,
    timeout: timeout,
    connectTimeout: connectTimeout,
    cancel: cancel,
    connect: connect,
    clock: clock,
    idGenerator: idGenerator,
    cache: cache,
    useCache: useCache,
    bypassCircuitBreaker: bypassCircuitBreaker,
  );
  return result.audio;
}

/// Silently warms [cache] (defaults to [edgeTtsCache]) with synthesized audio
/// and [EdgeWordBoundary] timings for [text].
///
/// Deduplicates concurrent in-flight requests for the same `(voice, rate, text)`
/// and swallows all synthesis/network errors, returning `null` on failure.
Future<EdgeTtsSynthesisResult?> prefetchEdgeTts(
  String text, {
  String voice = edgeTtsDefaultVoice,
  String? rate,
  Duration timeout = const Duration(seconds: 20),
  Duration connectTimeout = edgeTtsDefaultConnectTimeout,
  EdgeTtsConnector? connect,
  DateTime Function()? clock,
  String Function()? idGenerator,
  EdgeTtsCache? cache,
}) async {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return null;
  try {
    return await fetchEdgeTtsWithTimings(
      trimmed,
      voice: voice,
      rate: rate,
      timeout: timeout,
      connectTimeout: connectTimeout,
      connect: connect,
      clock: clock,
      idGenerator: idGenerator,
      cache: cache ?? edgeTtsCache,
      useCache: true,
    );
  } on Object {
    return null;
  }
}

/// Whether an Edge TTS preview failure [reason] came from the network
/// (offline, DNS failure, timeout, dropped connection) rather than the service
/// refusing the request. DSH-EDU shows a plain-language message for these.
bool isEdgeTtsNetworkFailure(String reason) {
  if (!reason.startsWith('edge-tts ')) return false;
  const markers = [
    'SocketException',
    'Failed host lookup',
    'timeout',
    'OS Error',
    'HandshakeException',
    'WebSocketException',
    'Connection',
    'premature close',
    '403 cooldown',
    'network cooldown',
  ];
  return markers.any(reason.contains);
}
