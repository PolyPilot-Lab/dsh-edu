import 'package:dsh_client/dsh_client.dart';

import '../../state/chat_state.dart';

/// A queued request belongs to the reply after its own durable user message.
/// The host can append an older live draft even after writing that message.
final class EduBoardTurn {
  EduBoardTurn(this.message, ChatState before)
    : _needsEcho = before.running || before.pending.isNotEmpty,
      _lastUserSeq = before.items.reversed.whereType<UserChatItem>().firstOrNull?.seq,
      _previousRows = {
        for (final item in before.items.whereType<AssistantChatItem>())
          if (item.streaming) item.key,
      };

  final String message;
  final bool _needsEcho;
  final int? _lastUserSeq;
  final Set<String> _previousRows;
  String? requestId;

  bool owns(PendingPrompt prompt) => requestId != null ? prompt.requestId == requestId : prompt.text == message;

  bool hasEcho(UserChatItem? user) {
    if (user == null) return false;
    if (requestId != null) return user.requestId == requestId;
    // Looking back across a queued reply must not match an earlier reuse of this text.
    return (_lastUserSeq == null || user.seq > _lastUserSeq) && user.text == message;
  }

  // A queue receipt can precede the previous answer's final delta. Remember
  // the rows of the declined reply even if a new user echo overtakes them.
  final _inlineRows = <String>{};

  List<AssistantChatItem> inlineReply(List<ChatItem> items) {
    final start = items.lastIndexWhere((item) => item is UserChatItem && hasEcho(item));
    final own = start < 0 ? reply(items) : items.skip(start + 1).takeWhile((item) => item is! UserChatItem);
    for (final item in own?.whereType<AssistantChatItem>() ?? const <AssistantChatItem>[]) {
      if (!_previousRows.contains(item.key)) _inlineRows.add(item.key);
    }
    return [
      for (final item in items)
        if (item is AssistantChatItem && _inlineRows.contains(item.key)) item,
    ];
  }

  /// Null while the request is still waiting. A transcript without request IDs
  /// may supply only an assistant row when the conversation was idle.
  List<ChatItem>? reply(List<ChatItem> items) {
    final start = items.lastIndexWhere((item) => item is UserChatItem);
    final user = start < 0 ? null : items[start] as UserChatItem;
    final idleWithoutEcho = requestId == null && !_needsEcho && user?.seq == _lastUserSeq;
    if (!idleWithoutEcho && !hasEcho(user)) return null;
    return [
      for (var i = start + 1; i < items.length; i++)
        if (!_previousRows.contains(items[i].key)) items[i],
    ];
  }
}
