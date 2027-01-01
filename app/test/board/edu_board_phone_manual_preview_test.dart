import 'dart:io';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/edu/edu_session_record.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/edu_host_scope.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/chat/chat_list.dart';
import 'package:dsh_app/ui/chat/render/markdown_body.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

const _start = '```dsh-board\n{"title":"原题","steps":[{"id":"s1","body":"第一步"},';
const _second = '$_start{"id":"s2","body":"第二步"}';
const _final = '$_second],"id":"final-id"}\n```';
const _other = '```dsh-board\n{"title":"其他白板","steps":[{"body":"其他答案"}]}\n```';

AssistantChatItem _row(String text, {bool done = false, String key = 'm1.0', int seq = 2}) => AssistantChatItem(
  id: done ? 'a$seq' : 'd1',
  rowKey: key,
  seq: done ? seq : null,
  text: text,
  reasoning: '',
  streaming: !done,
);

ChatState _state(List<AssistantChatItem> rows) => ChatState(
  loading: false,
  running: rows.any((row) => row.streaming),
  items: [
    UserChatItem(seq: 1, time: DateTime(2027), text: '例题', images: const [], files: const []),
    ...rows,
  ],
);

Future<FakeChatController> _open(WidgetTester tester, {String text = _start, String Function()? host}) async {
  usePhoneView(tester);
  mockClipboard(tester);
  final harness = ChatHarness(
    session: 's1',
    states: {
      's1': _state([_row(text)]),
    },
    extra: [eduHostScopeProvider.overrideWith((_) => host?.call() ?? 'host-a')],
  );
  await tester.pumpWidget(
    testApp(
      const Scaffold(body: ChatList(sessionId: 's1', topInset: 24, bottomInset: 0)),
      overrides: harness.overrides,
    ),
  );
  await pumpFrames(tester, 12);
  final enter = find.byKey(const ValueKey('edu-board-streaming-open'));
  expect(enter, findsOneWidget);
  await tester.ensureVisible(enter);
  await tester.pump();
  await tester.tap(enter);
  await pumpFrames(tester);
  expect(_board(tester).isStreaming, isTrue);
  expect(_board(tester).doc.steps.single.body, '第一步');
  return harness.controllers['s1']!;
}

EduBoardPage _board(WidgetTester tester) => tester.widget<EduBoardPage>(find.byType(EduBoardPage));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('manual phone preview follows its row and fence until a late explicit ID is committed', (tester) async {
    final chat = await _open(tester);
    expect(_board(tester).doc.id, 's1_m1.0');
    expect(_board(tester).study?.sessionId, 's1');
    chat.emit(_state([_row(_second)]));
    await pumpFrames(tester);
    expect(_board(tester).doc.steps.last.body, '第二步');
    expect(_board(tester).isStreaming, isTrue);

    final unrelated = _row(_other, key: 'm1.1', seq: 3, done: true);
    chat.emit(_state([_row('$_final\n$_other', done: true), unrelated]));
    await pumpFrames(tester);
    final finalBoard = _board(tester);
    expect(finalBoard.doc.id, 'final-id');
    expect(finalBoard.doc.legacyId, isNull);
    expect(finalBoard.doc.steps, hasLength(2));
    expect(finalBoard.isStreaming, isFalse);
    expect(finalBoard.rawBoardJson, contains('final-id'));
    expect(finalBoard.rawBoardJson, isNot(contains('其他答案')));

    chat.emit(_state([_row(_final.replaceFirst('final-id', 'replacement'), done: true)]));
    await pumpFrames(tester);
    expect(_board(tester).doc.id, 'final-id');
  });

  testWidgets('manual phone preview binds the second fence and its numbered archive aliases', (tester) async {
    final chat = await _open(tester, text: '$_other\n$_start');
    expect(_board(tester).doc.id, 's1_m1.0_2');
    chat.emit(_state([_row('$_other\n$_second]}\n```', done: true)]));
    await pumpFrames(tester);
    final board = _board(tester);
    expect(board.isStreaming, isFalse);
    expect(board.doc.id, 's1_m1.0_2');
    expect(board.doc.legacyId, 's1_a2_2');
    expect(board.doc.steps.last.body, '第二步');
  });

  for (final committed in [false, true]) {
    testWidgets('closed second card and importer share ink (committed=$committed)', (tester) async {
      usePhoneView(tester);
      mockClipboard(tester);
      const first = '```dsh-board\n{"id":"other","steps":[{"body":"其他"}]}\n```';
      const text = '$first\n\n$_second]}\n```';
      final row = _row(text, done: committed);
      final harness = ChatHarness(
        session: 's1',
        states: {
          's1': _state([row]),
        },
        extra: [eduHostScopeProvider.overrideWith((_) => 'host-a')],
      );
      await tester.pumpWidget(
        testApp(
          const Scaffold(body: ChatList(sessionId: 's1', topInset: 24, bottomInset: 0)),
          overrides: harness.overrides,
        ),
      );
      await pumpFrames(tester, 12);
      final enter = find.text('原题');
      expect(enter, findsOneWidget);
      await tester.ensureVisible(enter);
      await tester.pump();
      await tester.tap(enter);
      await pumpFrames(tester);
      final doc = _board(tester).doc;
      final imported = EduSessionRecordExtractor.completedBoards('s1', _row(text, done: true)).last;
      expect(doc.id, 's1_m1.0_2');
      expect(doc.id, imported.id);
      expect(doc.legacyId, committed ? 's1_a2_2' : null);
      expect(doc.steps.last.body, '第二步');
      await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('board-second-card-');
        try {
          final archive = EduBoardArchive(rootDir: () async => dir);
          final ink =
              (EduInkController()
                    ..begin(const Offset(20, 8), EduBoardTool.bluePen, 1)
                    ..end())
                  .encodeJson();
          await archive.saveDocument(EduBoardSnapshot.fromDoc(doc, sessionId: 's1', inkJson: ink));
          await archive.saveDocument(EduBoardSnapshot.fromDoc(imported, sessionId: 's1'));
          final saved = (await archive.listSnapshots(includePayload: true)).single;
          expect(saved.id, imported.id);
          expect(saved.inkJson, ink);
        } finally {
          await dir.delete(recursive: true);
        }
      });
    });
  }

  testWidgets('identical closed boards still have separate card identities', (tester) async {
    usePhoneView(tester);
    const text = '$_other\n\n$_other';
    final harness = ChatHarness(
      session: 's1',
      states: {
        's1': _state([_row(text, done: true)]),
      },
    );
    await tester.pumpWidget(
      testApp(
        const Scaffold(body: ChatList(sessionId: 's1', topInset: 24, bottomInset: 0)),
        overrides: harness.overrides,
      ),
    );
    await pumpFrames(tester, 12);
    expect(find.byKey(const ValueKey('edu-board-card-s1_m1.0')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu-board-card-s1_m1.0_2')), findsOneWidget);
  });

  testWidgets('manual phone preview follows multiline JSON inside a list', (tester) async {
    String list(String markdown) => '- ${markdown.replaceAll('"steps":', '\n"steps":').replaceAll('\n', '\n  ')}';
    final chat = await _open(tester, text: list(_start));
    chat.emit(_state([_row(list(_final), done: true)]));
    await pumpFrames(tester);
    expect(_board(tester).doc.id, 'final-id');
    expect(_board(tester).doc.steps.last.body, '第二步');
    expect(_board(tester).isStreaming, isFalse);
  });

  test('prose math is prepared around untouched board JSON in multiple containers', () {
    const list = '- ```dsh-board\n  ' r'{"steps":[{"body":"$x$"}]}' '\n  ```';
    const quote = '> ~~~dsh-board\n> ' r'{"steps":[{"body":"$y$"}]}' '\n> ~~~';
    const text = r'$a$' '\n\n$list\n\n' r'$b$' '\n\n$quote\n\n' r'$c$';
    final prepared = MarkdownBody.prepareSource(text, repairBareViews: true);
    expect(prepared, r'\(a\)' '\n\n$list\n\n' r'\(b\)' '\n\n$quote\n\n' r'\(c\)');
  });

  testWidgets('manual list preview preserves dollar math while the second step is streaming', (tester) async {
    const formula = r'{"id":"s2","body":"求 $x$ 的值"';
    final first = '- ${_start.replaceAll('\n', '\n  ')}$formula';
    final finalText = '$first}],"id":"math-final"}\n  ```';
    final chat = await _open(tester, text: first);
    chat.emit(_state([_row(finalText, done: true)]));
    await pumpFrames(tester);
    final board = _board(tester);
    expect(board.doc.id, 'math-final');
    expect(board.doc.steps.last.body, r'求 $x$ 的值');
    expect(board.rawBoardJson, contains(r'$x$'));
    expect(board.isStreaming, isFalse);
  });

  testWidgets('a repeated payload is not enough to choose a different fence', (tester) async {
    final chat = await _open(tester, text: '$_final\n$_start');
    chat.emit(_state([_row('$_final\n$_final', done: true)]));
    await pumpFrames(tester);
    expect(_board(tester).doc.steps, hasLength(1));
    expect(_board(tester).rawBoardJson, isNot(contains('第二步')));
  });

  for (final changed in ['host', 'session', 'row']) {
    testWidgets('manual phone preview ignores the same payload from a different $changed', (tester) async {
      var host = 'host-a';
      final chat = await _open(tester, host: () => host);
      final container = ProviderScope.containerOf(tester.element(find.byType(EduBoardPage)), listen: false);
      if (changed == 'host') {
        host = 'host-b';
        container.invalidate(eduHostScopeProvider);
      } else if (changed == 'session') {
        container.read(currentSessionProvider.notifier).select('s2');
      }
      chat.emit(_state([_row(_final, key: changed == 'row' ? 'm1.1' : 'm1.0', done: true)]));
      await pumpFrames(tester);
      expect(_board(tester).doc.id, 's1_m1.0');
      expect(_board(tester).doc.steps, hasLength(1));
      expect(_board(tester).rawBoardJson, isNot(contains('第二步')));
    });
  }
}
