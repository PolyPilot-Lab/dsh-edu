import 'dart:io';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/composer_insert.dart';
import 'package:dsh_app/state/composer_quote.dart';
import 'package:dsh_app/state/draft_store.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/edu/edu_bookshelf_drawer.dart';
import 'package:dsh_app/ui/edu/edu_source_viewer_sheet.dart';
import 'package:dsh_app/ui/edu/edu_study_desk.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:dsh_client/dsh_client.dart';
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
  _Shelf([this.paper]);
  final EduMaterialRecord? paper;

  @override
  EduBookshelfState build() => EduBookshelfState(
    books: [
      EduSubjectBook(
        id: 'book',
        name: '数学',
        updatedAt: '2026-12-31',
        materials: [
          paper ?? EduMaterialRecord(
            id: 'test',
            fileName: '试卷.csv',
            format: 'csv',
            importedAt: '2026-12-31',
            pages: [
              EduSourcePageRecord(
                pageNumber: 1,
                text: ['题目,答案,解析', for (int i = 1; i <= 6; i++) '计算 $i 加上十的结果是多少？,${10 + i},秘密解析$i'].join('\n'),
              ),
            ],
          ),
        ],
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
  Future<EduBoardSnapshot?> loadSnapshot(String id, {String? sessionId}) async =>
      id == snapshot.id && sessionId == snapshot.sessionId ? snapshot : null;

  @override
  Future<EduBoardSnapshot?> saveDocument(EduBoardSnapshot doc, {bool liveUpdate = false}) async => null;
}

void main() {
  late Directory temp;
  late File file;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    temp = Directory.systemTemp.createTempSync('edu-host-');
    file = File('${temp.path}/ledger.json');
  });
  tearDown(() => temp.deleteSync(recursive: true));

  Future<ProviderContainer> pump(WidgetTester tester, {bool chat = false, EduMaterialRecord? paper}) async {
    usePhoneView(tester);
    mockClipboard(tester);
    final archive = _Archive();
    final harness = ChatHarness(connected: chat, session: chat ? null : 'current');
    await tester.pumpWidget(
      testApp(
        chat ? const ChatScreen() : Scaffold(body: EduBookshelfDrawerHost(onClose: () {})),
        overrides: [
          ...harness.overrides,
          studyLedgerFileProvider.overrideWith((_) => file),
          eduBookshelfProvider.overrideWith(() => _Shelf(paper)),
          workspacesProvider.overrideWith(_Workspaces.new),
          eduBoardArchiveProvider.overrideWithValue(archive),
          eduBoardSnapshotsProvider.overrideWith((_) async => [archive.snapshot]),
        ],
      ),
    );
    await pumpFrames(tester, 8);
    return ProviderScope.containerOf(tester.element(find.byType(chat ? ChatScreen : EduBookshelfDrawerBody)));
  }

  testWidgets('drawer reveals only the requested CSV answer and never includes answers in a board prompt', (
    tester,
  ) async {
    final container = await pump(tester);
    final body = tester.widget<EduBookshelfDrawerBody>(find.byType(EduBookshelfDrawerBody));
    body.onOpenMaterial!(body.subjects.first.materials.single);
    await pumpFrames(tester);
    final viewer = tester.widget<EduSourceViewerSheet>(find.byType(EduSourceViewerSheet));
    expect(viewer.snippet.pageText, contains('加上十'));
    expect(viewer.snippet.pageText, isNot(contains('秘密解析')));
    expect(viewer.snippet.maskedAnswer, isNull);
    expect(find.textContaining('秘密解析'), findsNothing);
    expect(file.existsSync(), isFalse);

    Future<void> tap(String label) async {
      final button = find.text(label);
      await Scrollable.ensureVisible(tester.element(button), alignment: 0.5);
      await pumpFrames(tester);
      await tester.tap(button);
      await pumpFrames(tester);
    }

    final revision = container.read(studyLedgerRevisionProvider);
    await tap('查看第 2 题答案');
    expect(find.textContaining('秘密解析2'), findsOneWidget);
    expect(find.textContaining(RegExp('秘密解析[13456]')), findsNothing);
    expect(find.bySemanticsLabel(RegExp('秘密解析[13456]')), findsNothing);
    final items = StudyLedger.parse(file.readAsStringSync()).items;
    expect(items.single.key, '数学/试卷.csv·第2题');
    expect(items.single.seenAnswer, isTrue);
    await tap('重新遮挡');
    expect(find.textContaining('秘密解析'), findsNothing);
    await tap('查看第 2 题答案');
    expect(container.read(studyLedgerRevisionProvider), revision + 1);
    await tap('查看第 1 题答案');
    expect(find.textContaining('秘密解析2'), findsNothing);
    expect(find.textContaining('秘密解析1'), findsOneWidget);
    expect(
      StudyLedger.parse(file.readAsStringSync()).items.map((item) => item.key),
      unorderedEquals(['数学/试卷.csv·第2题', '数学/试卷.csv·第1题']),
    );

    await tap('送上白板细讲');
    final prompt = container.read(composerInsertProvider)!.token;
    expect(prompt, contains('加上十'));
    expect(prompt, isNot(contains('秘密解析')));
  });

  testWidgets('answer-only legacy material keeps its file ledger key after deletion, restart and reimport', (
    tester,
  ) async {
    const key = '数学/答案.txt';
    const original = EduMaterialRecord(
      id: 'legacy-answers',
      fileName: '答案.txt',
      format: 'txt',
      importedAt: '2026-12-31',
      pages: [EduSourcePageRecord(pageNumber: 1, text: '参考答案\n1. A')],
    );
    expect(eduQuestionsFromRecord(original), isEmpty);
    final writer = StudyLedgerLocalWriter.forFile(resolveFile: () async => file);
    expect((await writer.recordView(key: key)).ok, isTrue);
    final repeated = await tester.runAsync(() async {
      final repo = EduBookshelfRepository(rootDir: () async => temp);
      ProviderContainer openShelf() => ProviderContainer(overrides: [eduBookshelfRepoProvider.overrideWithValue(repo)]);
      final first = openShelf();
      final shelf = first.read(eduBookshelfProvider.notifier);
      final book = await shelf.ensureSubject('数学');
      await shelf.addMaterial(book.id, original);
      await shelf.removeMaterial(book.id, original.id);
      first.dispose();

      final raw = await (await repo.storageFile()).readAsString();
      expect(EduBookshelfState.parse(raw).bookById(book.id)!.removedLegacyNumbers, {original.paperTag: <String>[]});
      for (final text in [original.id, original.fileName, '参考答案', '1. A']) {
        expect(raw, isNot(contains(text)));
      }

      final reopened = openShelf();
      try {
        final notifier = reopened.read(eduBookshelfProvider.notifier);
        Future<EduMaterialRecord> importAnswers(String text) => EduMaterialIntakePipeline.persistToBookshelf(
          bookshelf: notifier,
          subjectName: '数学',
          analyzed: EduMaterialIntakePipeline.analyze(fileName: original.fileName, rawText: text),
        );
        final namesake = await importAnswers('参考答案\n1. B');
        expect(namesake.scopedKeys, isTrue);
        final restored = await importAnswers(original.pages.single.text);
        expect((await repo.load()).bookById(book.id)!.removedLegacyNumbers, isEmpty);
        return restored;
      } finally {
        reopened.dispose();
      }
    });
    expect(repeated, isNotNull);
    await pump(tester, paper: repeated);
    final drawer = tester.widget<EduBookshelfDrawerBody>(find.byType(EduBookshelfDrawerBody));
    drawer.onOpenMaterial!(drawer.subjects.first.materials.single);
    await pumpFrames(tester);
    final viewer = tester.widget<EduSourceViewerSheet>(find.byType(EduSourceViewerSheet));
    expect(viewer.material!.questions, isEmpty);
    expect(await viewer.material!.recordView(null), isTrue);
    expect(StudyLedger.parse(file.readAsStringSync()).items.map((item) => item.key), [key]);
  });

  testWidgets('viewing question 1 in one section does not mark question 1 in another section', (tester) async {
    const paper = EduMaterialRecord(
      id: 'sections',
      fileName: '试卷.txt',
      format: 'txt',
      importedAt: '2026-12-31',
      pages: [
        EduSourcePageRecord(
          pageNumber: 1,
          text: '一、选择题\n1. 请计算 1+2 的结果？\n答案：3\n二、填空题\n1. 请计算 4+5 的结果？\n答案：9\n2. 请计算 5+6 的结果？\n答案：11',
        ),
      ],
    );
    final container = await pump(tester, paper: paper);
    final body = tester.widget<EduBookshelfDrawerBody>(find.byType(EduBookshelfDrawerBody));
    body.onOpenMaterial!(body.subjects.first.materials.single);
    await pumpFrames(tester);
    final viewer = tester.widget<EduSourceViewerSheet>(find.byType(EduSourceViewerSheet));
    final questions = viewer.material!.questions;
    expect(questions.map((q) => q.numberLabel), ['1', '1', '2']);
    final keys = questions.map((q) => eduLedgerKeyForQuestion(subject: '数学', question: q)).toList();
    expect(keys.last, '数学/试卷.txt·第2题');
    expect(keys, isNot(contains('数学/试卷.txt·第1题')));
    final imported = EduMaterialIntakePipeline.analyze(fileName: paper.fileName, rawText: paper.pages.single.text);
    expect(
      imported.questions.take(2).map((q) => eduLedgerKeyForQuestion(subject: '数学', question: q)),
      keys.take(2),
    );
    final first = find.text('查看第 1 题答案').first;
    await Scrollable.ensureVisible(tester.element(first), alignment: 0.5);
    await pumpFrames(tester);
    await tester.tap(first);
    await pumpFrames(tester);
    expect(StudyLedger.parse(file.readAsStringSync()).items.single.key, keys.first);
    final writer = container.read(studyLedgerWriterProvider);
    expect((await writer.recordIndependentPass(key: keys.first)).blocked, 'assisted_attempt');
    expect((await writer.recordIndependentPass(key: keys[1])).ok, isTrue);
  });

  testWidgets('narrow archive route passes the actual grading attachment to the current draft', (tester) async {
    final container = await pump(tester);
    final body = tester.widget<EduBookshelfDrawerBody>(find.byType(EduBookshelfDrawerBody));
    body.onOpenBoard!(body.subjects.first.boards.single);
    await pumpFrames(tester);
    final page = tester.widget<EduBoardPage>(find.byType(EduBoardPage));
    expect(page.study!.sessionId, 'archived-session');
    final image = DraftAttachment.sniff('ink.png', tinyPng);
    page.onSubmitInkVision!(image, '请批改手写答案');
    final insert = container.read(composerInsertProvider)!;
    expect(insert.attachment, same(image));
    expect(insert.token, '请批改手写答案');
    expect(insert.sessionId, 'current');
  });

  testWidgets('1280x800 shelf pins the selected archive even when the active chat has the same board ID', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);
    mockClipboard(tester);
    final archive = _Archive();
    final harness = ChatHarness(
      session: 'current',
      states: {
        'current': ChatState(
          loading: false,
          items: [
            AssistantChatItem(
              id: 'reply',
              text: '```dsh-board\n{"id":"archived","title":"当前对话","steps":[{"id":"one","body":"另一题"}]}\n```',
              reasoning: '',
              streaming: false,
              seq: 1,
            ),
          ],
        ),
      },
    );
    await tester.pumpWidget(
      testApp(
        const HomeShell(),
        overrides: [
          ...harness.overrides,
          studyLedgerFileProvider.overrideWith((_) => file),
          eduBookshelfProvider.overrideWith(_Shelf.new),
          workspacesProvider.overrideWith(_Workspaces.new),
          eduBoardArchiveProvider.overrideWithValue(archive),
          eduBoardSnapshotsProvider.overrideWith((_) async => [archive.snapshot]),
        ],
      ),
    );
    await pumpFrames(tester, 8);
    final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
    final body = tester.widget<EduBookshelfDrawerBody>(find.byType(EduBookshelfDrawerBody));
    body.onOpenBoard!(body.subjects.first.boards.single);
    await pumpFrames(tester, 10);

    final page = tester.widget<EduBoardPage>(find.byType(EduBoardPage));
    expect(page.embedded, isTrue);
    expect(page.doc.title, '归档');
    expect(page.doc.steps.single.body, '一道题');
    expect(page.rawBoardJson, archive.snapshot.rawBoardJson);
    expect(page.study!.sessionId, 'archived-session');
    expect(container.read(currentSessionProvider), 'current');
    page.onQuote!('引用归档');
    expect(container.read(composerQuoteProvider)['current'], '引用归档');
    final call = page.callConversationFactory!()!;
    try {
      expect(await call.send('继续讲解'), isTrue);
      expect(harness.controllers['archived-session']!.sent, ['继续讲解']);
      expect(harness.controllers['current']!.sent, isEmpty);
    } finally {
      call.dispose();
    }

    container.read(currentSessionProvider.notifier).select('other');
    await pumpFrames(tester);
    expect(container.read(eduBoardSplitRequestProvider), isNull);
    expect(tester.widget<EduBoardPage>(find.byType(EduBoardPage)).study!.sessionId, 'other');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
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

  testWidgets('quick sprint on the desk joins the imported paper with ledger history', (tester) async {
    file.writeAsStringSync(
      '{"v":1,"items":[{"key":"数学/试卷.csv·第1题","status":"independent_pass"},'
      '{"key":"数学/试卷.csv·第6题","assisted":true,"status":"assisted_or_gap"}]}',
    );
    final container = await pump(tester, chat: true);
    tester.widget<EduStudyDesk>(find.byType(EduStudyDesk)).onStartSprint!();
    await pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('edu-sprint-duration-30')));
    await pumpFrames(tester);
    final sprint = container.read(eduSprintControllerProvider)!;
    expect(sprint.queue.map((q) => q.numberLabel), ['6', '2', '3', '4', '5', '1']);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
