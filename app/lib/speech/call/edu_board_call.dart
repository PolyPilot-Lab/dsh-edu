// Board-aware CallConversation decorator for full-duplex voice lecturing on the
// infinite whiteboard. Wraps any [CallConversation] (such as [ChatCallConversation])
// without modifying core [VoiceCallController]:
// 1. Prepends live whiteboard context (active step + student's latest ink/lasso
//    location) to each spoken question.
// 2. Streams ```dsh-board-cue directives from the teacher's live reply to the
//    whiteboard canvas in real time while stripping raw JSON fences before TTS.

import 'dart:async';

import '../../board/edu_board_cue.dart';
import 'voice_call.dart';

/// Decorator connecting full-duplex [VoiceCallController] to the live whiteboard.
class EduBoardCallConversation implements CallConversation {
  EduBoardCallConversation({
    required this.inner,
    required this.contextBuilder,
    required this.onCues,
    this.onBoardUpdated,
  }) {
    _sub = inner.replies.listen(_onInnerReply, onError: _replies.addError, onDone: _replies.close);
  }

  final CallConversation inner;

  /// Returns current concise whiteboard context (active step, ink/lasso region).
  final String Function() contextBuilder;

  /// Called as soon as newly completed ```dsh-board-cue commands arrive in a reply.
  final void Function(List<EduBoardCue> cues) onCues;

  /// Optional callback when the teacher emits a fresh ```dsh-board fence mid-call.
  final void Function(String rawReply)? onBoardUpdated;

  final _replies = StreamController<CallReply>.broadcast();
  late final StreamSubscription<CallReply> _sub;
  final Set<String> _emittedCueIds = {};
  int _turnCounter = 0;

  @override
  Stream<CallReply> get replies => _replies.stream;

  @override
  bool get waiting => inner.waiting;

  @override
  Future<bool> send(String text) {
    _turnCounter++;
    _emittedCueIds.clear();
    final ctx = contextBuilder().trim();
    final payload = ctx.isEmpty ? text : '$ctx\n\n$text';
    return inner.send(payload);
  }

  @override
  Future<void> interrupt() => inner.interrupt();

  void _onInnerReply(CallReply reply) {
    final cues = extractEduBoardCues(reply.text, idPrefix: 'call_t$_turnCounter');
    if (cues.isNotEmpty) {
      final fresh = <EduBoardCue>[];
      for (final c in cues) {
        if (_emittedCueIds.add(c.id)) fresh.add(c);
      }
      if (fresh.isNotEmpty) onCues(fresh);
    }
    if (reply.done && reply.text.contains('```dsh-board\n')) {
      onBoardUpdated?.call(reply.text);
    }
    final spoken = _stripBoardFencesForSpeech(reply.text);
    if (!_replies.isClosed) {
      _replies.add(CallReply(spoken, done: reply.done));
    }
  }

  static final _boardFenceRe = RegExp(
    r'(`{3,}|~{3,})[ \t]*(?:dsh-board|dsh-ui|dsh-app)\b[\s\S]*?(?:\r?\n[ \t]*\1[ \t]*|$)',
    multiLine: true,
  );

  static String _stripBoardFencesForSpeech(String text) {
    var out = stripEduBoardCueFences(text);
    if (out.contains('```dsh-board') || out.contains('```dsh-ui') || out.contains('```dsh-app')) {
      out = out.replaceAll(_boardFenceRe, '');
    }
    return cleanSpokenMathForTts(out);
  }

  @override
  void dispose() {
    unawaited(_sub.cancel());
    inner.dispose();
    if (!_replies.isClosed) unawaited(_replies.close());
  }
}
