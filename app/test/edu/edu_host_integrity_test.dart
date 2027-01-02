import 'dart:io';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_intent.dart';
import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_exam_splitter.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/pets/pet_overlay_bridge.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/composer_insert.dart';
import 'package:dsh_app/state/composer_quote.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/draft_store.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/state/edu_exam_plan_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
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
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../support/edu_exam_plan_store.dart';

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
          eduExamPlanStoreProvider.overrideWithValue(TestExamPlanStore()),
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

    await tap('白板讲解');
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

  testWidgets('narrow archive route drops late grading attachment after active session switches', (tester) async {
    final container = await pump(tester);
    final body = tester.widget<EduBookshelfDrawerBody>(find.byType(EduBookshelfDrawerBody));
    body.onOpenBoard!(body.subjects.first.boards.single);
    await pumpFrames(tester);
    final page = tester.widget<EduBoardPage>(find.byType(EduBoardPage));
    container.read(currentSessionProvider.notifier).select('other-session');
    await pumpFrames(tester);
    final image = DraftAttachment.sniff('late_ink.png', tinyPng);
    page.onSubmitInkVision!(image, '请批改手写答案');
    expect(container.read(composerInsertProvider), isNull);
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

  Future<void> openSetup(WidgetTester tester) async {
    tester.widget<EduStudyDesk>(find.byType(EduStudyDesk)).onStartSprint!();
    await pumpFrames(tester);
    expect(find.byKey(const ValueKey('edu-sprint-duration-30')), findsOneWidget);
  }

  Future<void> confirmSetup(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('edu-sprint-duration-30')));
    await pumpFrames(tester);
  }

  testWidgets('sprint ledger read expires on a fresh selection even when the session stays null', (tester) async {
    final container = await pump(tester, chat: true);
    tester.widget<EduStudyDesk>(find.byType(EduStudyDesk)).onStartSprint!();
    container.read(currentSessionProvider.notifier).select(null);
    await pumpFrames(tester);
    expect(find.byKey(const ValueKey('edu-sprint-duration-30')), findsNothing);
    expect(container.read(eduSprintControllerProvider), isNull);
  });

  testWidgets('a host round trip on the same client retires both the active sprint and its open picker', (
    tester,
  ) async {
    final container = await pump(tester, chat: true);
    await openSetup(tester);
    await confirmSetup(tester);
    expect(container.read(eduSprintControllerProvider), isNotNull);
    await openSetup(tester);
    container.read(activeHostProvider.notifier)
      ..select(const HostRef.relay('B'))
      ..select(HostRef.local);
    expect(container.read(eduSprintControllerProvider), isNull);
    await confirmSetup(tester);
    expect(container.read(eduSprintControllerProvider), isNull);
  });

  testWidgets('sprint picker expires after the same connection disappears and returns', (tester) async {
    final container = await pump(tester, chat: true);
    await openSetup(tester);
    final overrides = tester.widget<ProviderScope>(find.byType(ProviderScope).first).overrides;
    void connection(HostConnection? value) => container.updateOverrides([
      for (final override in overrides)
        if (override.origin != activeConnectionProvider) override,
      activeConnectionProvider.overrideWithValue(AsyncData(value)),
    ]);
    connection(null);
    await tester.pump();
    connection(fakeConnection);
    await tester.pump();
    await confirmSetup(tester);
    expect(container.read(eduSprintControllerProvider), isNull);
    expect(container.read(draftStoreProvider).drafts['new']?.text ?? '', isEmpty);
  });

  testWidgets('sprint picker respects newer text in the same draft', (tester) async {
    final container = await pump(tester, chat: true);
    await openSetup(tester);
    container.read(composerInsertProvider.notifier).request(const ComposerInsert(sessionId: null, token: '新草稿'));
    await pumpFrames(tester);
    await confirmSetup(tester);
    expect(container.read(eduSprintControllerProvider), isNull);
    expect(container.read(draftStoreProvider).drafts['new']?.text.trim(), '新草稿');
  });

  testWidgets('leaving chat cannot carry the old sprint into another session or host', (tester) async {
    final showChat = ValueNotifier(true);
    addTearDown(showChat.dispose);
    final harness = ChatHarness(connected: true, session: null);
    await tester.pumpWidget(
      testApp(
        ValueListenableBuilder<bool>(
          valueListenable: showChat,
          builder: (_, show, _) => show ? const ChatScreen() : const SizedBox.shrink(),
        ),
        overrides: [
          ...harness.overrides,
          studyLedgerFileProvider.overrideWith((_) => file),
          eduBookshelfProvider.overrideWith(() => _Shelf(null)),
          workspacesProvider.overrideWith(_Workspaces.new),
        ],
      ),
    );
    await pumpFrames(tester, 8);
    final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
    // As in the app root, keep the overlay subscribed while ChatScreen is absent.
    final overlay = container.listen(petOverlayBridgeProvider, (_, _) {});
    addTearDown(overlay.close);
    await openSetup(tester);
    await confirmSetup(tester);
    final queue = container.read(eduSprintControllerProvider)!.queue;
    showChat.value = false;
    await pumpFrames(tester);
    expect(find.byType(ChatScreen), findsNothing);
    container.read(currentSessionProvider.notifier).select('other');
    expect(container.read(eduSprintControllerProvider), isNull);
    container.read(eduSprintControllerProvider.notifier).start(
      subject: '数学',
      allQuestions: queue,
      minutes: 15,
      sessionId: 'other',
    );
    expect(container.read(eduSprintControllerProvider), isNotNull);
    container.read(activeHostProvider.notifier).select(const HostRef.relay('B'));
    expect(container.read(eduSprintControllerProvider), isNull);
    // Reopen another existing conversation, as the desktop bookshelf does.
    container.read(currentSessionProvider.notifier).select('other-host-session');
    await pumpFrames(tester);
    showChat.value = true;
    await pumpFrames(tester);
    expect(container.read(eduSprintControllerProvider), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('sprint survives first send, binds the created session and retires on a real switch', (tester) async {
    final container = await pump(tester, chat: true);
    await openSetup(tester);
    await confirmSetup(tester);
    final sprint = container.read(eduSprintControllerProvider)!;
    final key = eduLedgerKeyForQuestion(subject: sprint.subject, question: sprint.currentQuestion!);
    await tester.tap(find.byIcon(AppIcons.send));
    await pumpFrames(tester);
    expect(container.read(currentSessionProvider), 'new-session');
    expect(container.read(eduSprintControllerProvider)?.queue, same(sprint.queue));
    expect(container.read(eduSprintControllerProvider.notifier).bindQuestion(key, 'new-session'), isNotNull);
    container.read(currentSessionProvider.notifier).select('other');
    await pumpFrames(tester);
    expect(container.read(eduSprintControllerProvider), isNull);
  });

  testWidgets('sprint switch to a subject without questions only ends the old queue on confirmation', (tester) async {
    file.writeAsStringSync('{"v":1,"items":[{"key":"物理/力学","status":"needs_review"}]}');
    final container = await pump(
      tester,
      chat: true,
      paper: const EduMaterialRecord(
        id: 'empty',
        fileName: '空白.txt',
        format: 'txt',
        importedAt: '2026-12-31',
        pages: [],
      ),
    );
    await openSetup(tester);
    await confirmSetup(tester);
    final queue = container.read(eduSprintControllerProvider)!.queue;
    final draft = container.read(draftStoreProvider).drafts['new']?.text;
    final empty = find.byKey(const ValueKey('edu-sprint-subject-book'));
    await openSetup(tester);
    await tester.tap(empty);
    await tester.pump();
    await tester.tap(find.byTooltip('关闭').last);
    await pumpFrames(tester);
    expect(container.read(eduSprintControllerProvider)?.queue, same(queue));
    expect(container.read(draftStoreProvider).drafts['new']?.text, draft);
    await openSetup(tester);
    await tester.tap(empty);
    await tester.pump();
    await confirmSetup(tester);
    expect(container.read(eduSprintControllerProvider), isNull);
    final fallback = container.read(draftStoreProvider).drafts['new']!.text;
    expect(fallback, contains('科目：数学'));
    expect(detectEduLearningIntent(fallback).isLearning, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('ledger sprint keeps notes out of the draft, preview and summary and asks for a fresh problem', (
    tester,
  ) async {
    file.writeAsStringSync(
      '{"v":1,"items":[{"key":"物理/力学","status":"needs_review","note":"秘密答案 42","sourceRef":"秘密解析"},'
      '{"key":"物理/热学","status":"needs_review","note":"秘密提示","source":"秘密来源"}]}',
    );
    final container = await pump(tester, chat: true);
    await openSetup(tester);
    await tester.tap(find.byKey(const ValueKey('edu-sprint-subject-ledger:物理')));
    await tester.pump();
    await confirmSetup(tester);
    final sprint = container.read(eduSprintControllerProvider)!;
    final prompt = container.read(draftStoreProvider).drafts['new']!.text;
    expect(prompt, contains('换结构新题'));
    expect(prompt, contains('ledgerKey 请原样填写「物理/力学」'));
    expect(prompt, isNot(contains('请先等我作答')));
    expect(sprint.nextQuestionPreview, contains('换结构新题'));
    expect(sprint.nextQuestionPreview, contains('物理/热学'));
    expect(sprint.summaryMarkdown(), contains('物理/力学'));
    expect(sprint.summaryMarkdown(), contains('物理/热学'));
    expect(detectEduLearningIntent(prompt.replaceAll('力学', '求导')).isLearning, isFalse);
    expect([prompt, sprint.nextQuestionPreview, sprint.summaryMarkdown()].join(), isNot(contains('秘密')));
    container.read(eduSprintControllerProvider.notifier).nextQuestion();
    await pumpFrames(tester);
    await tester.tap(find.text('看复习单'));
    await pumpFrames(tester);
    await tester.tap(find.text('带入输入框继续复盘'));
    await pumpFrames(tester);
    final review = container.read(draftStoreProvider).drafts['new']!.text;
    expect(review, contains('优先针对「未及作答」'));
    expect(review, isNot(contains('优先针对「受助或有漏」')));
    expect(review, isNot(contains('秘密')));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('sprint summary cannot overwrite another session draft', (tester) async {
    final container = await pump(tester, chat: true);
    container
        .read(eduSprintControllerProvider.notifier)
        .start(
          subject: '数学',
          minutes: 30,
          allQuestions: eduSprintQuestionsForBook(container.read(eduBookshelfProvider).books.first).take(1).toList(),
        );
    await pumpFrames(tester);
    await tester.tap(find.text('看复习单'));
    await pumpFrames(tester);
    container.read(composerInsertProvider.notifier).request(const ComposerInsert(sessionId: 'other', token: '另一个会话'));
    await pumpFrames(tester);
    await tester.tap(find.text('带入输入框继续复盘'));
    await pumpFrames(tester);
    expect(container.read(draftStoreProvider).drafts['other']?.text.trim(), '另一个会话');
  });

  testWidgets('desk launches the selected route without ledger retriage or the ordinary two-thirds cap', (tester) async {
    file.writeAsStringSync(
      '{"v":1,"items":[{"key":"数学/试卷.csv·第1题","status":"independent_pass"},'
      '{"key":"数学/试卷.csv·第12题","assisted":true,"status":"assisted_or_gap"}]}',
    );
    // 12 two-minute questions = 24m total, exceeding the ordinary 20m (2/3 of 30m) cap
    // while fitting inside the 24m (80% of 30m) route review budget.
    final twelveQuestionPaper = EduMaterialRecord(
      id: 'test-12',
      fileName: '试卷.csv',
      format: 'csv',
      importedAt: '2026-12-31',
      pages: [
        EduSourcePageRecord(
          pageNumber: 1,
          text: ['题目,答案,解析', for (int i = 1; i <= 12; i++) '计算 $i 加上十的结果是多少？,${10 + i},秘密解析$i'].join('\n'),
        ),
      ],
    );
    final container = await pump(tester, chat: true, paper: twelveQuestionPaper);
    await openSetup(tester);
    for (final key in [
      'edu-sprint-gauge-entry-strip',
      'edu-gauge-to-step-2',
      'edu-gauge-to-step-3',
      'edu-route-start-sprint-cta',
      'edu-sprint-duration-30',
    ]) {
      final button = find.byKey(ValueKey(key));
      expect(button, findsOneWidget);
      await tester.ensureVisible(button);
      await pumpFrames(tester);
      await tester.tap(button);
      await pumpFrames(tester);
    }
    final route = container.read(eduExamPlanProvider).planFor('book')!.route!;
    final sprint = container.read(eduSprintControllerProvider)!;
    expect(route.reviewBudgetMinutes, 24);
    expect(sprint.selfTestReserveMinutes, 6);
    expect(sprint.queue, hasLength(12));
    expect(sprint.queue.fold<int>(0, (sum, q) => sum + estimateQuestionMinutes(q)), 24);
    expect(sprint.queue.map((q) => q.id), route.prioritizedQuestionIds);
    expect(sprint.currentQuestion!.numberLabel, '1');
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
