// Desktop Push-to-Talk & quick-ask voice lecturing session, playback speed
// pill, and interactive top-chrome capsule for [EduBoardVoiceDock].
//
// Desktop platforms (macOS / Windows / Linux) lack mobile hardware AEC
// full-duplex call audio, so [EduDesktopVoiceSession] pairs
// [EduBoardCallConversation] (live whiteboard context injection + streaming
// ```dsh-board-cue directives) with Push-to-Talk dictation (or an inline
// quick-ask composer fallback when no recognizer is configured), instant
// barge-in (`interrupt()`), and speed-controlled narration.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../feel/feel.dart';
import '../../speech/call/edu_board_call.dart';
import '../../speech/call/voice_call.dart';
import '../../speech/read_aloud.dart';
import '../../speech/speech_out.dart';
import '../chat/voice/voice_controller.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// Lifecycle states for a desktop whiteboard voice lecturing session.
enum EduDesktopVoicePhase {
  idle,
  listening,
  thinking,
  speaking,
  ended,
}

/// Supported narration speed presets cycled by [EduPlaybackSpeedPill].
const List<double> eduPlaybackSpeedPresets = <double>[0.8, 1.0, 1.25, 1.5];

/// Formats a playback speed multiplier as a concise pill label (`0.8×`..`1.5×`).
String formatEduPlaybackSpeed(double speed) {
  for (final preset in eduPlaybackSpeedPresets) {
    if ((speed - preset).abs() < 0.005) {
      return preset == 1.25 ? '1.25×' : '${preset.toStringAsFixed(1)}×';
    }
  }
  final tenths = (speed * 10).roundToDouble() / 10;
  if ((speed - tenths).abs() < 0.005) {
    return '${speed.toStringAsFixed(1)}×';
  }
  return '${speed.toStringAsFixed(2)}×';
}

/// Advances [current] through `0.8× → 1.0× → 1.25× → 1.5× → 0.8×`.
double nextEduPlaybackSpeed(double current) {
  for (var i = 0; i < eduPlaybackSpeedPresets.length; i++) {
    if ((current - eduPlaybackSpeedPresets[i]).abs() < 0.01) {
      return eduPlaybackSpeedPresets[(i + 1) % eduPlaybackSpeedPresets.length];
    }
  }
  for (final preset in eduPlaybackSpeedPresets) {
    if (preset > current + 0.005) return preset;
  }
  return eduPlaybackSpeedPresets.first;
}

/// Optional TTS hook invoked with cleaned spoken text when a teacher reply ends.
typedef EduDesktopSpeakHandler = FutureOr<void> Function(String turnId, String spokenText);

/// Lightweight desktop voice lecturing session wrapping [EduBoardCallConversation].
///
/// Supports:
/// - Push-to-Talk via an optional [VoiceInputController], automatically falling
///   back to an inline spoken-question composer when no recognizer is available.
/// - Real-time `dsh-board-cue` streaming through [EduBoardCallConversation] and
///   cleaned TTS narration via [speechOutFactory], [onSpeak], or [readAloud].
/// - Instant barge-in via [interrupt], immediately stopping active TTS playback
///   and aborting any in-flight LLM turn.
class EduDesktopVoiceSession extends ChangeNotifier {
  EduDesktopVoiceSession({
    required this.conversation,
    this.voiceInput,
    this.readAloud,
    this.onSpeak,
    this.onStopSpeak,
    this.speechOutFactory,
    double playbackSpeed = 1.0,
    this.turnIdPrefix = 'edu_board_desktop_voice',
    this.ownsConversation = true,
  }) : _speed = playbackSpeed {
    _replySub = conversation.replies.listen(
      _onReply,
      onError: _onReplyError,
      onDone: _onRepliesClosed,
    );
    final vi = voiceInput;
    if (vi != null) {
      vi.addListener(_onVoiceInputChanged);
      vi.input.addListener(_onVoiceDraftChanged);
      vi.level.addListener(_onVoiceLevelChanged);
      _previousVoiceOnMessage = vi.onMessage;
      vi.onMessage = _onVoiceMessage;
    }
  }

  final EduBoardCallConversation conversation;
  final VoiceInputController? voiceInput;
  final ReadAloudController? readAloud;
  final EduDesktopSpeakHandler? onSpeak;
  final VoidCallback? onStopSpeak;
  final SpeechOut Function()? speechOutFactory;
  final String turnIdPrefix;
  final bool ownsConversation;

  StreamSubscription<CallReply>? _replySub;
  SpeechOut? _speechOut;
  StreamSubscription<SpeechOutEvent>? _speechOutSub;
  void Function(VoiceMessage message)? _previousVoiceOnMessage;

  EduDesktopVoicePhase _phase = EduDesktopVoicePhase.idle;
  double _speed;
  double _micLevel = 0;
  double _voiceLevel = 0;
  String _heard = '';
  String _reply = '';
  String? _activeReadId;
  String? _notice;
  bool _composerOpen = false;
  bool _awaitingReply = false;
  bool _waitingForVoiceTranscript = false;
  bool _startingVoiceInput = false;
  int _turn = 0;
  bool _disposed = false;

  EduDesktopVoicePhase get phase => _phase;
  bool get active => !_disposed && _phase != EduDesktopVoicePhase.ended;
  bool get hasMicrophone => voiceInput?.available ?? false;
  bool get isRecording => voiceInput?.active ?? false;
  bool get composerOpen => _composerOpen;
  double get playbackSpeed => _speed;
  double get micLevel => _micLevel;
  double get voiceLevel => _voiceLevel;
  double get level => _phase == EduDesktopVoicePhase.speaking ? _voiceLevel : _micLevel;
  String get heard => _heard;
  String get reply => _reply;
  String? get activeReadId => _activeReadId;
  String? get notice => _notice;
  bool get canInterrupt =>
      _phase == EduDesktopVoicePhase.thinking || _phase == EduDesktopVoicePhase.speaking;

  /// Updates the active narration playback speed.
  void setPlaybackSpeed(double speed) {
    if (_disposed || (speed - _speed).abs() < 0.001) return;
    _speed = speed;
    notifyListeners();
  }

  /// Cycles narration playback speed to the next preset and returns it.
  double cyclePlaybackSpeed() {
    final next = nextEduPlaybackSpeed(_speed);
    setPlaybackSpeed(next);
    return next;
  }

  /// Opens the inline spoken-question composer fallback.
  void openComposer() {
    if (!active) return;
    _composerOpen = true;
    _notice = null;
    if (_phase == EduDesktopVoicePhase.idle) {
      _phase = EduDesktopVoicePhase.listening;
    }
    notifyListeners();
  }

  /// Closes the inline spoken-question composer.
  void closeComposer() {
    if (!active || !_composerOpen) return;
    _composerOpen = false;
    if (_phase == EduDesktopVoicePhase.listening && !isRecording) {
      _phase = EduDesktopVoicePhase.idle;
    }
    notifyListeners();
  }

  /// Toggles the inline spoken-question composer open or closed.
  void toggleComposer() {
    if (_composerOpen) {
      closeComposer();
    } else {
      openComposer();
    }
  }

  /// Starts Push-to-Talk dictation when a recognizer is available, or opens the
  /// inline spoken-question composer gracefully when no recognizer is set up.
  ///
  /// Calling this while the teacher is thinking or speaking immediately triggers
  /// barge-in ([interrupt]) first.
  Future<void> startPushToTalk({bool hold = false}) async {
    if (!active) return;
    if (canInterrupt) {
      await interrupt();
      if (!active) return;
    }
    _notice = null;
    final vi = voiceInput;
    if (vi != null && vi.available) {
      vi.input.clear();
      _composerOpen = false;
      _waitingForVoiceTranscript = true;
      _startingVoiceInput = true;
      _setPhase(EduDesktopVoicePhase.listening);
      try {
        await vi.start(hold: hold);
      } finally {
        _startingVoiceInput = false;
      }
      if (!active) return;
      if (!vi.active && _waitingForVoiceTranscript) {
        final draft = vi.input.text.trim();
        _waitingForVoiceTranscript = false;
        if (draft.isNotEmpty) {
          vi.input.clear();
          unawaited(sendQuery(draft));
        } else {
          // Recognizer could not start; fall back gracefully to inline ask box.
          _composerOpen = true;
          _phase = EduDesktopVoicePhase.listening;
          notifyListeners();
        }
      }
      return;
    }
    _composerOpen = true;
    _setPhase(EduDesktopVoicePhase.listening);
  }

  /// Finishes an active Push-to-Talk recording so its transcript is sent.
  Future<void> stopPushToTalk() async {
    if (!active) return;
    final vi = voiceInput;
    if (vi != null && vi.active) {
      if (vi.holding) {
        await vi.releaseHold();
      } else {
        await vi.stop();
      }
      return;
    }
    if (_phase == EduDesktopVoicePhase.listening && !_composerOpen) {
      _setPhase(EduDesktopVoicePhase.idle);
    }
  }

  /// Cancels any active voice capture or composer listening state.
  Future<void> cancelListening() async {
    if (!active) return;
    _waitingForVoiceTranscript = false;
    _micLevel = 0;
    final vi = voiceInput;
    if (vi != null && vi.active) {
      await vi.cancel();
    }
    _composerOpen = false;
    if (_phase == EduDesktopVoicePhase.listening) {
      _setPhase(EduDesktopVoicePhase.idle);
    } else {
      notifyListeners();
    }
  }

  /// Sends a spoken or quick-typed student question through
  /// [EduBoardCallConversation] (which automatically prepends whiteboard context
  /// and streams `dsh-board-cue` updates in real time).
  Future<bool> sendQuery(String text) async {
    if (!active) return false;
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;

    if (canInterrupt) {
      await interrupt();
      if (!active) return false;
    }
    final vi = voiceInput;
    if (vi != null && vi.active) {
      _waitingForVoiceTranscript = false;
      await vi.cancel();
      if (!active) return false;
    }

    final turn = ++_turn;
    _composerOpen = false;
    _notice = null;
    _heard = trimmed;
    _reply = '';
    _activeReadId = null;
    _voiceLevel = 0;
    _micLevel = 0;
    _awaitingReply = true;
    _setPhase(EduDesktopVoicePhase.thinking);

    bool ok;
    try {
      ok = await conversation.send(trimmed);
    } on Object {
      ok = false;
    }
    if (!active || turn != _turn) return false;
    if (!ok) {
      _awaitingReply = false;
      _notice = '提问发送失败，请稍后重试';
      _setPhase(EduDesktopVoicePhase.idle);
      return false;
    }
    return true;
  }

  /// Instant barge-in: stops current TTS playback, aborts any in-flight LLM
  /// reply immediately, and switches back to ready ([EduDesktopVoicePhase.idle])
  /// or [EduDesktopVoicePhase.listening] when [resumeListening] is true.
  Future<void> interrupt({bool resumeListening = false}) async {
    if (!active) return;
    _turn++;
    _awaitingReply = false;
    _stopTts();
    _voiceLevel = 0;
    _setPhase(EduDesktopVoicePhase.idle);
    try {
      await conversation.interrupt();
    } on Object {
      // Conversation transport may already be idle or disconnected.
    }
    if (!active) return;
    if (resumeListening) {
      await startPushToTalk();
    }
  }

  /// Notifies the session that external TTS playback (e.g. [ReadAloudController])
  /// completed for [turnId].
  void notifySpeechFinished([String? turnId]) {
    if (_disposed || _phase != EduDesktopVoicePhase.speaking) return;
    if (turnId != null && _activeReadId != null && turnId != _activeReadId) return;
    _activeReadId = null;
    _voiceLevel = 0;
    _setPhase(EduDesktopVoicePhase.idle);
  }

  /// Ends the desktop voice session, stopping audio and aborting active turns.
  Future<void> end() async {
    if (_phase == EduDesktopVoicePhase.ended) return;
    _turn++;
    _awaitingReply = false;
    _waitingForVoiceTranscript = false;
    _composerOpen = false;
    _stopTts();
    _voiceLevel = 0;
    _micLevel = 0;
    final vi = voiceInput;
    if (vi != null && vi.active) {
      unawaited(vi.cancel().catchError((_) {}));
    }
    unawaited(conversation.interrupt().catchError((_) {}));
    _setPhase(EduDesktopVoicePhase.ended);
  }

  void _onReply(CallReply reply) {
    if (!active || !_awaitingReply) return;
    final cleaned = reply.text.trim();
    if (cleaned.isNotEmpty) {
      _reply = cleaned;
    }
    if (!reply.done) {
      notifyListeners();
      return;
    }
    _awaitingReply = false;
    if (_reply.isEmpty) {
      _setPhase(EduDesktopVoicePhase.idle);
      return;
    }
    _startTts(_turn, _reply);
  }

  void _onReplyError(Object _) {
    if (!active || !_awaitingReply) return;
    _awaitingReply = false;
    _notice = '语音讲解中断，可重新提问';
    _setPhase(EduDesktopVoicePhase.idle);
  }

  void _onRepliesClosed() {
    if (!active || !_awaitingReply) return;
    _awaitingReply = false;
    _setPhase(EduDesktopVoicePhase.idle);
  }

  void _startTts(int turn, String spoken) {
    final turnId = '${turnIdPrefix}_$turn';
    _activeReadId = turnId;
    _voiceLevel = 0.55;
    _setPhase(EduDesktopVoicePhase.speaking);

    if (speechOutFactory case final factory?) {
      final out = factory();
      _speechOut = out;
      _speechOutSub = out.events.listen(
        (event) {
          if (_disposed || turn != _turn || !identical(_speechOut, out)) return;
          switch (event) {
            case SpeechOutStarted():
              _voiceLevel = 0.65;
              notifyListeners();
            case SpeechOutChunkStarted() || SpeechOutChunkFallback():
              break;
            case SpeechOutLevel(:final value):
              _voiceLevel = value.clamp(0.08, 1.0);
              notifyListeners();
            case SpeechOutDone():
              _clearSpeechOut(out);
              notifySpeechFinished(turnId);
            case SpeechOutFailed():
              _clearSpeechOut(out);
              notifySpeechFinished(turnId);
          }
        },
        onError: (Object _) {
          if (_disposed || turn != _turn || !identical(_speechOut, out)) return;
          _clearSpeechOut(out);
          notifySpeechFinished(turnId);
        },
        onDone: () {
          if (_disposed || turn != _turn || !identical(_speechOut, out)) return;
          _clearSpeechOut(out);
          notifySpeechFinished(turnId);
        },
      );
      out
        ..add(spoken)
        ..finish();
      return;
    }

    if (onSpeak case final speakCb?) {
      final result = speakCb(turnId, spoken);
      if (result is Future<void>) {
        unawaited(
          result.then(
            (_) {
              if (!_disposed && turn == _turn && _phase == EduDesktopVoicePhase.speaking) {
                notifySpeechFinished(turnId);
              }
            },
            onError: (_) {
              if (!_disposed && turn == _turn && _phase == EduDesktopVoicePhase.speaking) {
                notifySpeechFinished(turnId);
              }
            },
          ),
        );
      }
      return;
    }

    if (readAloud case final ra?) {
      unawaited(
        ra.toggle(
          turnId,
          spoken,
          onError: (_) {
            if (!_disposed && turn == _turn && _phase == EduDesktopVoicePhase.speaking) {
              notifySpeechFinished(turnId);
            }
          },
        ),
      );
      return;
    }

    // No TTS engine wired: keep the cleaned reply visible and return to ready.
    _activeReadId = null;
    _voiceLevel = 0;
    _setPhase(EduDesktopVoicePhase.idle);
  }

  void _clearSpeechOut(SpeechOut out) {
    if (!identical(_speechOut, out)) return;
    _speechOut = null;
    unawaited(_speechOutSub?.cancel());
    _speechOutSub = null;
  }

  void _stopTts() {
    final id = _activeReadId;
    _activeReadId = null;
    final out = _speechOut;
    _speechOut = null;
    unawaited(_speechOutSub?.cancel());
    _speechOutSub = null;
    out?.stop();
    onStopSpeak?.call();
    if (readAloud case final ra?) {
      try {
        ra.stopWhere((activeId) => activeId == id || activeId.startsWith(turnIdPrefix));
      } on StateError {
        // ProviderContainer already disposed during app/test teardown.
      }
    }
  }

  void _onVoiceInputChanged() {
    if (!active) return;
    final vi = voiceInput;
    if (vi == null) return;
    if (_startingVoiceInput) return;
    if (_waitingForVoiceTranscript) {
      final draft = vi.input.text.trim();
      if (vi.active) {
        if (draft.isNotEmpty) _heard = draft;
        if (_phase != EduDesktopVoicePhase.listening) {
          _phase = EduDesktopVoicePhase.listening;
        }
        notifyListeners();
      } else {
        _waitingForVoiceTranscript = false;
        _micLevel = 0;
        if (draft.isNotEmpty) {
          vi.input.clear();
          unawaited(sendQuery(draft));
        } else if (_phase == EduDesktopVoicePhase.listening && !_composerOpen) {
          _setPhase(EduDesktopVoicePhase.idle);
        } else {
          notifyListeners();
        }
      }
    } else {
      notifyListeners();
    }
  }

  void _onVoiceDraftChanged() {
    if (!active || !_waitingForVoiceTranscript) return;
    final vi = voiceInput;
    if (vi == null || !vi.active) return;
    final draft = vi.input.text.trim();
    if (draft.isNotEmpty && draft != _heard) {
      _heard = draft;
      notifyListeners();
    }
  }

  void _onVoiceLevelChanged() {
    if (!active) return;
    final next = voiceInput?.level.value.clamp(0.0, 1.0) ?? 0.0;
    if ((next - _micLevel).abs() < 0.01) return;
    _micLevel = next;
    notifyListeners();
  }

  void _onVoiceMessage(VoiceMessage message) {
    _previousVoiceOnMessage?.call(message);
    if (!active) return;
    _notice = message.text;
    final vi = voiceInput;
    if (!_startingVoiceInput && _waitingForVoiceTranscript && (vi == null || !vi.active)) {
      _waitingForVoiceTranscript = false;
      _composerOpen = true;
      _phase = EduDesktopVoicePhase.listening;
    }
    notifyListeners();
  }

  void _setPhase(EduDesktopVoicePhase next) {
    if (_phase == next || _disposed) return;
    _phase = next;
    notifyListeners();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _turn++;
    _awaitingReply = false;
    _waitingForVoiceTranscript = false;
    _stopTts();
    unawaited(_replySub?.cancel());
    _replySub = null;
    final vi = voiceInput;
    if (vi != null) {
      vi.removeListener(_onVoiceInputChanged);
      vi.input.removeListener(_onVoiceDraftChanged);
      vi.level.removeListener(_onVoiceLevelChanged);
      if (identical(vi.onMessage, _onVoiceMessage)) {
        vi.onMessage = _previousVoiceOnMessage;
      }
    }
    if (_phase != EduDesktopVoicePhase.ended) {
      _phase = EduDesktopVoicePhase.ended;
    }
    if (ownsConversation) {
      conversation.dispose();
    }
    super.dispose();
  }
}

/// Compact, tactile speed-cycle pill (`0.8×` → `1.0×` → `1.25×` → `1.5×`)
/// matching both warm whiteboard and dark chalkboard surfaces.
class EduPlaybackSpeedPill extends StatelessWidget {
  const EduPlaybackSpeedPill({
    super.key,
    required this.speed,
    required this.onChanged,
    this.chalk = false,
    this.compact = false,
    this.height,
  });

  final double speed;
  final ValueChanged<double> onChanged;
  final bool chalk;
  final bool compact;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final baseTheme = Theme.of(context);
    final theme = !chalk && baseTheme.brightness == Brightness.dark ? _lightDesktopVoiceTheme() : baseTheme;
    final scheme = theme.colorScheme;
    final accent = chalk ? const Color(0xFF7CC4FF) : scheme.primary;
    final isDefault = (speed - 1.0).abs() < 0.01;
    final bg = isDefault
        ? (chalk ? const Color(0xFF1F332B).withValues(alpha: 0.95) : scheme.surface.withValues(alpha: 0.95))
        : accent.withValues(alpha: chalk ? 0.20 : 0.12);
    final border = isDefault
        ? (chalk ? const Color(0xFF45665A) : scheme.outlineVariant)
        : accent.withValues(alpha: chalk ? 0.72 : 0.55);
    final fg = isDefault ? (chalk ? const Color(0xFFEEF5F0) : scheme.onSurface) : accent;
    final label = formatEduPlaybackSpeed(speed);
    final pillHeight = height ?? (compact ? 24.0 : 28.0);

    final pill = Semantics(
      button: true,
      label: '讲解语速 $label',
      child: Tooltip(
        message: '切换讲解语速（当前 $label）',
        child: InkWell(
          onTap: () {
            Feel.tick();
            onChanged(nextEduPlaybackSpeed(speed));
          },
          borderRadius: BorderRadius.circular(pillHeight / 2),
          child: Container(
            height: pillHeight,
            padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 8),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(pillHeight / 2),
              border: Border.all(color: border),
            ),
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: AppType.tabular(
                (theme.textTheme.labelSmall ?? const TextStyle(fontSize: 11)).copyWith(
                  color: fg,
                  fontSize: compact ? 10.5 : 11.5,
                  fontWeight: FontWeight.w700,
                  height: 1.0,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    return identical(theme, baseTheme) ? pill : Theme(data: theme, child: pill);
  }
}

/// Interactive desktop top-chrome capsule showing live voice state, Push-to-Talk
/// / quick-ask trigger, optional [EduPlaybackSpeedPill], instant barge-in stop
/// button, and hang-up control with zero RenderFlex overflow across widths.
class EduDesktopVoiceCapsule extends StatefulWidget {
  const EduDesktopVoiceCapsule({
    super.key,
    required this.session,
    this.chalk = false,
    this.compact = false,
    this.playbackSpeed = 1.0,
    this.onPlaybackSpeedChanged,
    this.onHangUp,
  });

  final EduDesktopVoiceSession session;
  final bool chalk;
  final bool compact;
  final double playbackSpeed;
  final ValueChanged<double>? onPlaybackSpeedChanged;
  final VoidCallback? onHangUp;

  @override
  State<EduDesktopVoiceCapsule> createState() => _EduDesktopVoiceCapsuleState();
}

class _EduDesktopVoiceCapsuleState extends State<EduDesktopVoiceCapsule> {
  final TextEditingController _askController = TextEditingController();
  final FocusNode _askFocus = FocusNode();
  bool _wasComposerOpen = false;

  @override
  void dispose() {
    _askController.dispose();
    _askFocus.dispose();
    super.dispose();
  }

  void _submitAsk([String? raw]) {
    final text = (raw ?? _askController.text).trim();
    if (text.isEmpty) return;
    Feel.tick();
    _askController.clear();
    unawaited(widget.session.sendQuery(text));
  }

  void _handlePttTap() {
    Feel.tick();
    final session = widget.session;
    if (session.hasMicrophone) {
      if (session.isRecording) {
        unawaited(session.stopPushToTalk());
      } else {
        unawaited(session.startPushToTalk(hold: false));
      }
      return;
    }
    if (session.composerOpen) {
      session.closeComposer();
    } else {
      unawaited(session.startPushToTalk());
    }
  }

  void _handleInterrupt() {
    Feel.tick();
    unawaited(widget.session.interrupt());
  }

  void _handleHangUp() {
    Feel.tick();
    if (widget.onHangUp case final custom?) {
      custom();
    } else {
      unawaited(widget.session.end());
    }
  }

  String _phaseLabel(EduDesktopVoiceSession s, {required bool tight}) => switch (s.phase) {
    EduDesktopVoicePhase.idle =>
      tight ? '桌面语音' : (s.hasMicrophone ? '桌面语音 · 按住说话' : '桌面语音 · 点击提问'),
    EduDesktopVoicePhase.listening =>
      s.isRecording ? (tight ? '聆听中…' : '正在聆听 · 松开发送') : (tight ? '等待提问' : '等待提问 · 回车即讲'),
    EduDesktopVoicePhase.thinking => tight ? '思考中…' : '老师思考中 · 可打断',
    EduDesktopVoicePhase.speaking => tight ? '讲解中' : '老师讲解中 · 可打断',
    EduDesktopVoicePhase.ended => '已结束',
  };

  String _liveCaption(EduDesktopVoiceSession s) {
    final teacher = s.reply.trim();
    final student = s.heard.trim();
    return switch (s.phase) {
      EduDesktopVoicePhase.speaking => teacher.isNotEmpty ? '师：$teacher' : '正在播报白板讲解…',
      EduDesktopVoicePhase.thinking => student.isNotEmpty ? '我：$student' : '老师正在结合白板思考…',
      EduDesktopVoicePhase.listening =>
        student.isNotEmpty ? '我：$student' : (s.isRecording ? '正在聆听你的提问…' : (s.notice ?? '')),
      EduDesktopVoicePhase.idle =>
        s.notice?.trim().isNotEmpty == true
            ? s.notice!.trim()
            : teacher.isNotEmpty
            ? '师：$teacher'
            : student.isNotEmpty
            ? '我：$student'
            : '',
      EduDesktopVoicePhase.ended => '',
    };
  }

  @override
  Widget build(BuildContext context) {
    final baseTheme = Theme.of(context);
    final theme = !widget.chalk && baseTheme.brightness == Brightness.dark ? _lightDesktopVoiceTheme() : baseTheme;
    final scheme = theme.colorScheme;
    final colors = theme.extension<DshColors>() ?? DshColors.of(context);
    final bg = widget.chalk
        ? const Color(0xFF1F332B).withValues(alpha: 0.96)
        : scheme.surface.withValues(alpha: 0.96);
    final border = widget.chalk ? const Color(0xFF45665A) : scheme.outlineVariant;
    final fg = widget.chalk ? const Color(0xFFEEF5F0) : scheme.onSurface;
    final subFg = widget.chalk ? const Color(0xFFAEC5BA) : colors.textTertiary;
    final accent = widget.chalk ? const Color(0xFF7CC4FF) : scheme.primary;
    final liveGreen = widget.chalk ? const Color(0xFF6EE7B7) : const Color(0xFF16A34A);
    final dangerFg = widget.chalk ? const Color(0xFFFF9080) : const Color(0xFFDB4B37);
    final inputBg = widget.chalk
        ? const Color(0xFF14231D).withValues(alpha: 0.9)
        : scheme.surfaceContainerHighest.withValues(alpha: 0.55);

    Widget wrapTheme(Widget child) => identical(theme, baseTheme) ? child : Theme(data: theme, child: child);

    return wrapTheme(
      ListenableBuilder(
        listenable: widget.session,
        builder: (context, _) {
          final s = widget.session;
          if (s.composerOpen && !_wasComposerOpen) {
            _wasComposerOpen = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && s.composerOpen) _askFocus.requestFocus();
            });
          } else if (!s.composerOpen && _wasComposerOpen) {
            _wasComposerOpen = false;
          }

          final caption = _liveCaption(s);
          final phaseColor = switch (s.phase) {
            EduDesktopVoicePhase.speaking || EduDesktopVoicePhase.thinking => accent,
            EduDesktopVoicePhase.listening => liveGreen,
            EduDesktopVoicePhase.idle => liveGreen,
            EduDesktopVoicePhase.ended => subFg,
          };

          return Container(
            constraints: BoxConstraints(maxWidth: widget.compact ? 360 : 420),
            padding: EdgeInsets.symmetric(horizontal: widget.compact ? 8 : 10, vertical: 4),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: liveGreen.withValues(alpha: 0.72), width: 1.3),
              boxShadow: [
                BoxShadow(
                  color: liveGreen.withValues(alpha: 0.14),
                  blurRadius: 12,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final innerWidth = constraints.maxWidth;
                final textScale = MediaQuery.textScalerOf(context).scale(1.0);
                final tight = widget.compact || innerWidth < 290;
                final ultraTight = innerWidth < 168;
                final moveSpeedBelow = innerWidth < 130;
                final showPttLabel = !tight && innerWidth >= 320;
                final showKeyboard = s.hasMicrophone && !ultraTight;
                final isListening = s.phase == EduDesktopVoicePhase.listening;
                final actionCount = 2 + (showKeyboard ? 1 : 0) + (s.canInterrupt ? 1 : 0);
                final buttonWidth = innerWidth < actionCount * 44
                    ? math.max(40.0, (innerWidth / actionCount).floorToDouble())
                    : 44.0;
                final pttEstimate = showPttLabel ? 72.0 * textScale : buttonWidth;
                final singleRowNeed =
                    (ultraTight ? 12.0 : 29.5) +
                    84.0 * textScale +
                    (widget.onPlaybackSpeedChanged != null && !moveSpeedBelow ? 48.0 * textScale + 18.0 : 0.0) +
                    pttEstimate +
                    (actionCount - 1) * buttonWidth +
                    8.0;
                final stackedActions = tight || innerWidth < singleRowNeed;

                final actionButtons = <Widget>[
                  Tooltip(
                    message: s.hasMicrophone
                        ? (s.isRecording ? '松开或点击发送语音' : '按住或点击语音提问')
                        : (s.composerOpen ? '收起快问输入框' : '向老师快速提问'),
                    child: GestureDetector(
                      onLongPressStart: s.hasMicrophone
                          ? (_) {
                              Feel.tick();
                              unawaited(s.startPushToTalk(hold: true));
                            }
                          : null,
                      onLongPressEnd: s.hasMicrophone ? (_) => unawaited(s.stopPushToTalk()) : null,
                      onLongPressCancel: s.hasMicrophone ? () => unawaited(s.cancelListening()) : null,
                      child: Material(
                        type: MaterialType.transparency,
                        child: InkWell(
                          key: const ValueKey('desktop-voice-ptt'),
                          onTap: _handlePttTap,
                          borderRadius: BorderRadius.circular(12),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(minWidth: buttonWidth, minHeight: 44),
                            child: Center(
                              widthFactor: 1,
                              heightFactor: 1,
                              child: Container(
                                constraints: const BoxConstraints(minHeight: 28),
                                padding: EdgeInsets.symmetric(horizontal: showPttLabel ? 8 : 6, vertical: 4),
                                decoration: BoxDecoration(
                                  color: isListening
                                      ? liveGreen.withValues(alpha: widget.chalk ? 0.24 : 0.16)
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: isListening
                                        ? liveGreen.withValues(alpha: 0.72)
                                        : border.withValues(alpha: 0.65),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      s.hasMicrophone ? AppIcons.voice : AppIcons.chat,
                                      size: 15,
                                      color: isListening ? liveGreen : fg,
                                    ),
                                    if (showPttLabel) ...[
                                      const SizedBox(width: 4),
                                      Text(
                                        s.hasMicrophone ? (s.isRecording ? '松开发送' : '按住说') : '提问',
                                        maxLines: 1,
                                        softWrap: false,
                                        style: theme.textTheme.labelSmall?.copyWith(
                                          color: isListening ? liveGreen : fg,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 11,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (showKeyboard)
                    _DesktopCapsuleIcon(
                      key: const ValueKey('desktop-voice-keyboard'),
                      icon: AppIcons.chat,
                      tooltip: s.composerOpen ? '收起文字提问' : '打字快问',
                      fg: s.composerOpen ? accent : subFg,
                      minWidth: buttonWidth,
                      onTap: () {
                        Feel.tick();
                        s.toggleComposer();
                      },
                    ),
                  if (s.canInterrupt)
                    _DesktopCapsuleIcon(
                      key: const ValueKey('desktop-voice-interrupt'),
                      icon: AppIcons.stop,
                      tooltip: '打断当前讲解',
                      fg: accent,
                      minWidth: buttonWidth,
                      onTap: _handleInterrupt,
                    ),
                  _DesktopCapsuleIcon(
                    key: const ValueKey('desktop-voice-hangup'),
                    icon: AppIcons.close,
                    tooltip: '结束桌面语音',
                    fg: dangerFg,
                    minWidth: buttonWidth,
                    onTap: _handleHangUp,
                  ),
                ];

                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        if (ultraTight)
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(color: phaseColor, shape: BoxShape.circle),
                          )
                        else
                          _DesktopWaveBars(
                            level: s.phase == EduDesktopVoicePhase.idle ? 0.16 : math.max(0.22, s.level),
                            color: phaseColor,
                          ),
                        SizedBox(width: ultraTight ? 5 : 7),
                        Expanded(
                          child: Text(
                            _phaseLabel(s, tight: tight),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: fg,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (widget.onPlaybackSpeedChanged case final onSpeed? when !moveSpeedBelow) ...[
                          const SizedBox(width: 4),
                          EduPlaybackSpeedPill(
                            key: const ValueKey('edu-board-playback-speed'),
                            speed: widget.playbackSpeed,
                            onChanged: onSpeed,
                            chalk: widget.chalk,
                            compact: true,
                          ),
                        ],
                        if (!stackedActions) ...[
                          const SizedBox(width: 2),
                          ...actionButtons,
                        ],
                      ],
                    ),
                    if (stackedActions)
                      Align(
                        alignment: Alignment.centerRight,
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: actionButtons,
                        ),
                      ),
                    if (moveSpeedBelow && widget.onPlaybackSpeedChanged != null) ...[
                      const SizedBox(height: 4),
                      Align(
                        alignment: Alignment.centerRight,
                        child: EduPlaybackSpeedPill(
                          key: const ValueKey('edu-board-playback-speed'),
                          speed: widget.playbackSpeed,
                          onChanged: widget.onPlaybackSpeedChanged!,
                          chalk: widget.chalk,
                          compact: true,
                        ),
                      ),
                    ],
                    if (caption.trim().isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        caption.trim(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(color: subFg),
                      ),
                    ],
                    if (s.composerOpen) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.only(left: 10, right: 4, top: 2, bottom: 2),
                        decoration: BoxDecoration(
                          color: inputBg,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: border.withValues(alpha: 0.85)),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                key: const ValueKey('desktop-voice-input'),
                                controller: _askController,
                                focusNode: _askFocus,
                                textInputAction: TextInputAction.send,
                                maxLines: 1,
                                style: theme.textTheme.bodySmall?.copyWith(color: fg, fontSize: 12.5),
                                decoration: InputDecoration(
                                  isDense: true,
                                  border: InputBorder.none,
                                  contentPadding: const EdgeInsets.symmetric(vertical: 6),
                                  hintText: '问老师这一步，回车即讲…',
                                  hintStyle: theme.textTheme.bodySmall?.copyWith(
                                    color: subFg,
                                    fontSize: 12,
                                  ),
                                ),
                                onSubmitted: _submitAsk,
                              ),
                            ),
                            _DesktopCapsuleIcon(
                              key: const ValueKey('desktop-voice-send'),
                              icon: AppIcons.send,
                              tooltip: '发送提问',
                              fg: accent,
                              minWidth: widget.compact ? 44 : 36,
                              minHeight: widget.compact ? 44 : 36,
                              onTap: _submitAsk,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }
}

ThemeData? _cachedLightDesktopVoiceTheme;
ThemeData _lightDesktopVoiceTheme() => _cachedLightDesktopVoiceTheme ??= buildLightTheme();

class _DesktopWaveBars extends StatelessWidget {
  const _DesktopWaveBars({required this.level, required this.color});

  final double level;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final amp = level.clamp(0.08, 1.0);
    const weights = [0.55, 0.92, 1.0, 0.80, 0.50];
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < weights.length; i++)
          Container(
            width: 2.5,
            height: 4.0 + math.max(2.0, 11.0 * amp * weights[i]),
            margin: const EdgeInsets.symmetric(horizontal: 1),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
      ],
    );
  }
}

class _DesktopCapsuleIcon extends StatelessWidget {
  const _DesktopCapsuleIcon({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.fg,
    required this.onTap,
    this.minWidth = 44,
    this.minHeight = 44,
  });

  final IconData icon;
  final String tooltip;
  final Color fg;
  final VoidCallback onTap;
  final double minWidth;
  final double minHeight;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: tooltip,
    child: Tooltip(
      excludeFromSemantics: true,
      message: tooltip,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: minWidth, minHeight: minHeight),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Icon(icon, size: 16, color: fg),
            ),
          ),
        ),
      ),
    ),
  );
}
