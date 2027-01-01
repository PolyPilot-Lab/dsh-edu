import 'package:dsh_app/share_code/conversation_export.dart';
import 'package:dsh_app/share_code/conversation_share.dart';
import 'package:dsh_app/ui/replay/continue_chat.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('conversation Markdown summarizes a board even when the reply has no dsh-ui block', () {
    const reply = '''
Before
```dsh-board
{"title":"Algebra","steps":[{"body":"Practice","closedBook":{"stem":"2x = 8","expectedAnswer":"x = 4"}}]}
```
After''';
    final now = DateTime.utc(2026, 12, 31);
    final source = ConversationSource(
      title: 'Class',
      items: [
        UserChatItem(seq: 1, time: now, text: 'Explain', images: const [], files: const []),
        AssistantChatItem(id: 'a2', seq: 2, time: now, text: reply, reasoning: ''),
      ],
    );
    final share = ConversationExport(source).build(now: now);
    final markdown = conversationMarkdown(share);
    expect(markdown, contains('Before\n【无限白板】Algebra'));
    expect(markdown, contains('After'));
    expect(markdown, isNot(contains('expectedAnswer')));
    expect(markdown, isNot(contains('x = 4')));
    expect(share.entries.whereType<ReplyEntry>().single.text, reply);
  });

  for (final kind in ['dsh-board-stream', 'dsh-board-patch']) {
    for (final prefix in ['', '    ', '\t', '> ', '  > > ']) {
      for (final closed in [false, true]) {
        test('Markdown hides $kind with prefix "$prefix" and closed=$closed', () {
          final fence = '~' * 3;
          final reply = [
            'Intro',
            '$prefix$fence$kind',
            '$prefix{"expectedAnswer":"private-solution"}',
            if (closed) '$prefix$fence',
            if (closed || prefix.contains('>')) 'Done',
          ].join('\n');
          final now = DateTime.utc(2027);
          final share = ConversationExport(
            ConversationSource(
              title: 'Class',
              items: [
                UserChatItem(seq: 1, time: now, text: 'Explain', images: const [], files: const []),
                AssistantChatItem(id: 'a2', seq: 2, time: now, text: reply, reasoning: ''),
              ],
            ),
          ).build(now: now);
          final markdown = conversationMarkdown(share);
          expect(markdown, contains('Intro'));
          expect(markdown, isNot(contains('private-solution')));
          expect(markdown, isNot(contains('expectedAnswer')));
          if (closed || prefix.contains('>')) expect(markdown, contains('Done'));
        });
      }
    }
  }
}
