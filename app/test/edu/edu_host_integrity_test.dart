import 'dart:io';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/composer_insert.dart';
import 'package:dsh_app/state/draft_store.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/edu/edu_bookshelf_drawer.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

class _Workspaces extends WorkspacesController {
  @override
  WorkspacesState build() => const WorkspacesState();
}

class _Shelf extends EduBookshelfNotifier {
  @override
  EduBookshelfState build() => EduBookshelfState(
    books: [
      EduSubjectBook(
        id: 'book',
        name: '数学',
        updatedAt: '2026-12-31',
        materials: const [],
      ),
    ],
  );
}

class _Archive extends EduBoardArchive {
  final snapshot = EduBoardSnapshot.fromDoc(
    parseEduBoard('{"id":"archived","title":"归档","subject":"数学","steps":[{"id":"one","body":"一道题"}]}')!,
    sessionId: 'archived-session',
  );

  @override
  Future<EduBoardSnapshot?> loadSnapshot(String id) async => snapshot;

  @override
  Future<EduBoardSnapshot?> saveDocument(EduBoardSnapshot doc) async => null;
}

void main() {
  late Directory temp;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    temp = Directory.systemTemp.createTempSync('edu-host-');
  });
  tearDown(() => temp.deleteSync(recursive: true));

  Future<ProviderContainer> pump(WidgetTester tester, {bool chat = false}) async {
    usePhoneView(tester);
    mockClipboard(tester);
    final archive = _Archive();
    final harness = ChatHarness(connected: chat, session: chat ? null : 'current');
    await tester.pumpWidget(
      testApp(
        chat ? const ChatScreen() : Scaffold(body: EduBookshelfDrawerHost(onClose: () {})),
        overrides: [
          ...harness.overrides,
          eduBookshelfProvider.overrideWith(_Shelf.new),
          workspacesProvider.overrideWith(_Workspaces.new),
          eduBoardArchiveProvider.overrideWithValue(archive),
          eduBoardSnapshotsProvider.overrideWith((_) async => [archive.snapshot]),
        ],
      ),
    );
    await pumpFrames(tester, 8);
    return ProviderScope.containerOf(tester.element(find.byType(chat ? ChatScreen : EduBookshelfDrawerBody)));
  }

  testWidgets('narrow archive route passes the actual grading attachment to the current draft', (tester) async {
    final container = await pump(tester);
    final body = tester.widget<EduBookshelfDrawerBody>(find.byType(EduBookshelfDrawerBody));
    body.onOpenBoard!(body.subjects.first.boards.single);
    await pumpFrames(tester);
    final page = tester.widget<EduBoardPage>(find.byType(EduBoardPage));
    final image = DraftAttachment.sniff('ink.png', tinyPng);
    page.onSubmitInkVision!(image, '请批改手写答案');
    final insert = container.read(composerInsertProvider)!;
    expect(insert.attachment, same(image));
    expect(insert.token, '请批改手写答案');
    expect(insert.sessionId, 'current');
  });

  testWidgets('chat consumes the grading image and prompt together without sending', (tester) async {
    final container = await pump(tester, chat: true);
    final image = DraftAttachment.sniff('ink.png', tinyPng);
    container
        .read(composerInsertProvider.notifier)
        .request(ComposerInsert(sessionId: null, token: '检查手写步骤', attachment: image));
    await pumpFrames(tester);
    final draft = container.read(draftStoreProvider).drafts['new']!;
    expect(draft.text, contains('检查手写步骤'));
    expect(draft.attachments.single, same(image));
    expect(container.read(composerInsertProvider), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
