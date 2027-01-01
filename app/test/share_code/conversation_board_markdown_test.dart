import 'package:dsh_app/share_code/conversation_export.dart';
import 'package:dsh_app/share_code/conversation_share.dart';
import 'package:dsh_app/ui/replay/continue_chat.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpt_markdown/plusparse/plusparse.dart';

ConversationShare _export(String reply) {
  final now = DateTime.utc(2027);
  return ConversationExport(
    ConversationSource(
      title: 'Class',
      items: [
        UserChatItem(seq: 1, time: now, text: 'Explain', images: const [], files: const []),
        AssistantChatItem(id: 'a2', seq: 2, time: now, text: reply, reasoning: ''),
      ],
    ),
  ).build(now: now);
}

Iterable<MdCodeBlock> _renderedBlocks(List<MdNode> nodes) sync* {
  for (final node in nodes) {
    switch (node) {
      case MdCodeBlock():
        yield node;
      case MdBlockQuote(:final children):
        yield* _renderedBlocks(children);
      case MdUnorderedList(:final items) || MdOrderedList(:final items):
        for (final item in items) {
          yield* _renderedBlocks(item.children);
        }
      default:
        break;
    }
  }
}

void _checkBoardAfter(String ordinary, String indent, String kind) {
  final reply = [
    ordinary,
    '$indent~~~$kind',
    '$indent{"expectedAnswer":"private-solution"}',
    '$indent~~~',
    'After',
  ].join('\n');
  // The renderer must see a real board here, not an example inside code.
  final block = _renderedBlocks(Plusparse.parse(reply).children).last;
  expect(block.language, kind, reason: reply);
  expect(block.code, contains('private-solution'), reason: reply);
  final markdown = conversationMarkdown(_export(reply));
  expect(markdown, contains(ordinary), reason: reply);
  expect(markdown, isNot(contains('expectedAnswer')), reason: reply);
  expect(markdown, isNot(contains('private-solution')), reason: reply);
  expect(markdown, contains('After'), reason: reply);
}

void main() {
  test('conversation Markdown summarizes a board even when the reply has no dsh-ui block', () {
    const reply = '''
Before
```dsh-board
{"title":"Algebra","steps":[{"body":"Practice","closedBook":{"stem":"2x = 8","expectedAnswer":"x = 4"}}]}
```
After''';
    final share = _export(reply);
    final markdown = conversationMarkdown(share);
    expect(markdown, contains('Before\n【无限白板】Algebra'));
    expect(markdown, contains('After'));
    expect(markdown, isNot(contains('expectedAnswer')));
    expect(markdown, isNot(contains('x = 4')));
    expect(share.entries.whereType<ReplyEntry>().single.text, reply);
  });

  for (final kind in ['dsh-board', 'dsh-board-stream', 'dsh-board-patch', 'dsh-board-cue']) {
    test('inline backticks in a nested list do not hide a rendered $kind', () {
      for (final inline in ['```example```', '```dart `example`']) {
        _checkBoardAfter('- Outer\n  - Inner\n\n    $inline', '    ', kind);
      }
    });

    test('over-indented code lines do not close ordinary fences before a rendered $kind', () {
      for (final (items, indent) in [('', ''), ('- Outer\n  - Inner\n\n', '    '), ('> - Outer\n', '>   ')]) {
        for (final deep in ['    ', '\t']) {
          final ordinary = ['$items$indent~~~dart', '$indent$deep~~~', '$indent~~~'].join('\n');
          _checkBoardAfter(ordinary, indent, kind);
        }
      }
    });

    test('deep ordinary fences allow a shallower real closer before a rendered $kind', () {
      _checkBoardAfter('Intro\n\n    ~~~dart\n     ~~~\n    ~~~', '', kind);
      _checkBoardAfter('Intro\n\n    ~~~dart\n  print(1);\n~~~', '', kind);
    });

    test('thematic breaks do not add list levels before a rendered $kind', () {
      for (final rule in ['- - -', '* * *', '- --', '** *', '*   *   *  ', '- - - -', '_ _ _']) {
        for (final (container, indent) in [
          ('', '  '),
          ('> ', '>   '),
          ('Intro\n  ', '  '),
          ('- Outer\n  ', '    '),
          ('1. ', '     '),
          ('+ ', '    '),
          ('> 1. ', '>      '),
          ('- > ', '  >   '),
        ]) {
          final ordinary = ['$container$rule', '$indent~~~dart', '$indent  ~~~', '$indent~~~'].join('\n');
          _checkBoardAfter(ordinary, indent, kind);
        }
      }
      // Mixed bullets and plus signs remain actual nested list markers.
      for (final items in ['+ + +', '- + *']) {
        _checkBoardAfter('$items\n      ~~~dart\n         ~~~', '      ', kind);
      }
    });

    test('empty list markers set the content column before a rendered $kind', () {
      for (final (items, indent) in [
        ('-', '  '),
        ('+  ', '  '),
        ('1.', '   '),
        ('> *', '>   '),
        ('- Outer\n\n  -', '    '),
      ]) {
        final ordinary = [items, '$indent  ~~~dart', '${indent}print(1);', '$indent~~~'].join('\n');
        _checkBoardAfter(ordinary, indent, kind);
        _checkBoardAfter('$items\n$indent~~~dart\n$indent   ~~~', indent, kind);
      }
      _checkBoardAfter('- Outer\n  -\n    ~~~dart\n      ~~~\n    ~~~', '    ', kind);
      _checkBoardAfter('Title\n-\n  ~~~dart\n    ~~~\n  ~~~', '  ', kind);
      _checkBoardAfter('-\n\n  ~~~dart\n    ~~~\n  ~~~', '  ', kind);
      _checkBoardAfter('> -\n>\n>   ~~~dart\n>     ~~~\n>   ~~~', '>   ', kind);
    });

    test('Markdown restores the parent list for ordinary examples before $kind', () {
      for (final (quote, items, indent) in [
        ('', ['- Outer', '  - Inner', '    - Deep'], '    '),
        ('', ['- Outer', '  - Inner', '    - Deep'], '\t'),
        ('', ['- - - Deep'], '    '),
        ('> ', ['- Outer', '  - Inner', '    - Deep'], '    '),
        ('> > ', ['1. Outer', '   2. Inner', '      - Deep', '        + Leaf'], '      '),
        ('', ['- Outer', '  1. Inner', '     - Deep', '       - Leaf'], '  '),
      ]) {
        final parent = '$quote$indent';
        final prefix = [
          for (final item in items) '$quote$item',
          quote.trimRight(),
          '${parent}Back to inner',
          quote.trimRight(),
        ];
        for (final example in [
          ['$parent  ~~~dart', '${parent}print(1);', '$parent~~~'],
          ['$parent  ~~~~markdown', '$parent~~~$kind', '${parent}example', '$parent~~~', '$parent~~~~'],
        ]) {
          final ordinary = [...prefix, ...example].join('\n');
          final reply = [
            ordinary,
            '$parent~~~$kind',
            '$parent{"expectedAnswer":"private-solution"}',
            '$parent~~~',
            'After',
          ].join('\n');
          final markdown = conversationMarkdown(_export(reply));
          expect(markdown, contains(ordinary), reason: reply);
          expect(markdown, isNot(contains('private-solution')), reason: reply);
          expect(markdown, isNot(contains('expectedAnswer')), reason: reply);
          expect(markdown, contains('After'), reason: reply);
        }
      }
    });

    test('a wide sibling discards obsolete list levels before $kind', () {
      final reply = '''
- Outer
  - Inner
    - Deep
  123. Sibling

    Back to outer

      ~~~dart
      print(1);
    ~~~$kind
    {"expectedAnswer":"private-solution"}
    ~~~
After''';
      final markdown = conversationMarkdown(_export(reply));
      expect(markdown, contains('      ~~~dart\n      print(1);'));
      expect(markdown, isNot(contains('private-solution')));
      expect(markdown, contains('After'));
    });

    for (final blank in [false, true]) {
      test('Markdown hides $kind after dedenting from code in a nested list (blank=$blank)', () {
        for (final (items, codeIndent, boardIndent, emptyLine) in [
          ('- Outer\n  - Inner', '        ', '    ', ''),
          ('- Outer\n  - Inner', '        ', '       ', ''),
          ('- Outer\n  - Inner', '\t\t', '\t', ''),
          ('- Outer\n  - Inner\n    - Deep', '          ', '      ', ''),
          ('> - Outer\n>   1. Inner', '>          ', '>      ', '>'),
        ]) {
          final code = '$items\n$emptyLine\n$codeIndent~~~dart\n${codeIndent}print(1);';
          final reply = [
            code,
            if (blank) emptyLine,
            '$boardIndent~~~$kind',
            '$boardIndent{"expectedAnswer":"private-solution"}',
            '$boardIndent~~~',
            'After',
          ].join('\n');
          final markdown = conversationMarkdown(_export(reply));
          expect(markdown, contains(code), reason: reply);
          expect(markdown, isNot(contains('private-solution')), reason: reply);
          expect(markdown, isNot(contains('expectedAnswer')), reason: reply);
          expect(markdown, contains('After'), reason: reply);
        }
      });
    }

    for (final closed in [false, true]) {
      for (final (prefix, gap, body, after) in [
        ('', '', '', ''),
        ('    ', '', '    ', ''),
        ('\t', '', '\t', ''),
        ('', '\u3000', '', ''),
        ('\u3000', '\u00a0', '\u3000', ''),
        ('> ', '', '> ', 'Done'),
        ('  > > ', '', '  > > ', '> Done'),
        ('- ', '', '  ', '- Done'),
        ('* ', '\u3000', '  ', 'Done'),
        ('+ ', '', '\t', 'Done'),
        ('12. ', '', '    ', '13. Done'),
        ('> - ', '', '>   ', '> Done'),
        ('> 1) ', '\u3000', '>    ', '> 2) Done'),
        ('- > + ', '', '  >   ', '  > Done'),
      ]) {
        test('Markdown hides $kind with prefix "$prefix", gap "$gap" and closed=$closed', () {
          final fence = '~' * 3;
          final tail = after.isNotEmpty ? after : (closed ? 'Done' : '');
          final reply = [
            'Intro',
            '$prefix$fence$gap$kind',
            '$body{"expectedAnswer":"private-solution"}',
            if (closed) '$body$fence',
            if (tail.isNotEmpty) ...[tail, '```dart', 'print("ordinary");', '```'],
          ].join('\n');
          final markdown = conversationMarkdown(_export(reply));
          expect(markdown, contains('Intro'));
          expect(markdown, isNot(contains('private-solution')), reason: reply);
          expect(markdown, isNot(contains('expectedAnswer')), reason: reply);
          if (tail.isNotEmpty) expect(markdown, contains('$tail\n```dart\nprint("ordinary");\n```'), reason: reply);
        });
      }
    }
  }

  test('a quoted list keeps surrounding text and normal fenced examples verbatim', () {
    const examples = '''
> - ````markdown
>   ~~~dsh-board
>   example
>   ~~~
>   ````
- ~~~dsh-board-example
  sample
  ~~~''';
    const reply = '''
$examples
> - ```　dsh-board demo
>   {"title":"Geometry","steps":[{"body":"Question"}]}
>   ```
>   More on geometry
After''';
    final markdown = conversationMarkdown(_export(reply));
    expect(markdown, contains('$examples\n> - 【无限白板】Geometry'));
    expect(markdown, contains('>   More on geometry\nAfter'));
  });

  test('a nested list keeps a board example inside an ordinary fence verbatim', () {
    for (final padding in ['', '  ']) {
      final example = '''
- Outer
  - Inner

    $padding````markdown
    ~~~dsh-board
    example
    ~~~
    ````''';
      final reply = '''
$example
    ~~~dsh-board
    {"expectedAnswer":"private-solution"}
    ~~~''';
      final markdown = conversationMarkdown(_export(reply));
      expect(markdown, isNot(contains('private-solution')), reason: reply);
      expect(markdown, contains(example), reason: reply);
    }
  });

  test('a literal fence in indented code cannot conceal a subsequent board', () {
    const code = '    ~~~dart\n    print("ordinary");';
    const reply = '''
$code

~~~dsh-board-stream
{"expectedAnswer":"private-solution"}
~~~
After''';
    final markdown = conversationMarkdown(_export('Intro\n$reply'));
    expect(markdown, contains(code));
    expect(markdown, isNot(contains('private-solution')));
    expect(markdown, contains('After'));
  });
}
