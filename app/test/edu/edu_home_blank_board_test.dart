// Tests for the first-visit tutorial -> subsequent blank whiteboard home flow,
// desktop/Flutter file drag-and-drop, preloaded material intake, and topic launch.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_intent.dart';
import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/desktop/desktop_file_drop.dart';
import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/launch/launch_state.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/compose_inbox.dart';
import 'package:dsh_app/state/composer_quote.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/draft_store.dart';
import 'package:dsh_app/state/drawer_view_state.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/media_generation.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/board/edu_board_hero_tile.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_home_blank_board_card.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/chat/empty_state.dart' show eduDefaultSuggestions;
import 'package:dsh_app/ui/common/desktop_file_drop_zone.dart';
import 'package:dsh_app/ui/edu/edu_bookshelf_drawer.dart';
import 'package:dsh_app/ui/edu/edu_material_intake_sheet.dart';
import 'package:dsh_app/ui/edu/edu_study_desk.dart';
import 'package:dsh_app/ui/launch/launch_overlay.dart';
import 'package:dsh_app/ui/onboarding/edu_onboarding_launch.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../launch/support.dart' show snapshotFor;

class _PendingFile extends Fake implements File {
  final bytes = Completer<List<int>>();
  bool started = false;

  @override
  Stream<List<int>> openRead([int? start, int? end]) {
    started = true;
    return bytes.future.asStream();
  }
}

class _InMemoryBookshelfRepo extends EduBookshelfRepository {
  _InMemoryBookshelfRepo({this.holdLoad});

  final Completer<void>? holdLoad;
  EduBookshelfState _state = EduBookshelfState.empty;

  @override
  Future<EduBookshelfState> load() async {
    await holdLoad?.future;
    return _state;
  }

  @override
  Future<void> save(EduBookshelfState state) async {
    _state = state;
  }

  @override
  Future<void> clear() async {
    _state = EduBookshelfState.empty;
  }

  @override
  Future<EduBookshelfState> update(
    EduBookshelfState Function(EduBookshelfState current) transform, {
    bool clearIfEmpty = false,
  }) async {
    final next = transform(_state);
    _state = (clearIfEmpty && next.books.isEmpty && next.activeSubjectId == null) ? EduBookshelfState.empty : next;
    return _state;
  }
}

final Uint8List _tinyPng = Uint8List.fromList(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2c0AAAAASUVORK5CYII=',
  ),
);

void _setViewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding.zero;
  tester.view.viewPadding = FakeViewPadding.zero;
  addTearDown(tester.view.reset);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    DesktopFileDropService.instance.resetForTesting();
  });

  tearDown(() {
    DesktopFileDropService.instance.resetForTesting();
  });

  group('EduHomeBoardTutorialController persistence & race guards', () {
    test('first launch shows tutorial, persists on display, and next launch enters blank whiteboard', () async {
      final first = ProviderContainer();
      addTearDown(first.dispose);
      final ctrl = first.read(eduHomeBoardTutorialProvider.notifier);
      await ctrl.ready;

      expect(first.read(eduHomeBoardTutorialProvider), const EduHomeBoardTutorialState(showTutorial: true, loaded: true));

      ctrl.markFirstVisitDisplayed();
      // Stays on tutorial during this initial visit.
      expect(first.read(eduHomeBoardTutorialProvider).showTutorial, isTrue);
      // Persisted for the next visit.
      expect(await EduBoardStore.loadHomeTutorialSeen(), isTrue);

      // Next app launch (new container reading SharedPreferences).
      final second = ProviderContainer();
      addTearDown(second.dispose);
      await second.read(eduHomeBoardTutorialProvider.notifier).ready;
      expect(
        second.read(eduHomeBoardTutorialProvider),
        const EduHomeBoardTutorialState(showTutorial: false, loaded: true),
      );
    });

    test('markCompleted before hydration finishes is not clobbered by stale disk read', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final ctrl = container.read(eduHomeBoardTutorialProvider.notifier);
      // Mutate before awaiting hydration.
      ctrl.markCompleted();
      expect(
        container.read(eduHomeBoardTutorialProvider),
        const EduHomeBoardTutorialState(showTutorial: false, loaded: true),
      );

      await ctrl.ready;
      expect(
        container.read(eduHomeBoardTutorialProvider),
        const EduHomeBoardTutorialState(showTutorial: false, loaded: true),
      );
      expect(await EduBoardStore.loadHomeTutorialSeen(), isTrue);
    });
  });

  group('readDroppedDesktopFile validation', () {
    test('reads valid files and rejects directories, empty files, and missing paths', () async {
      final tmp = await Directory.systemTemp.createTemp('dsh_drop_test_');
      addTearDown(() => tmp.delete(recursive: true));

      final valid = File('${tmp.path}/高数期末卷.txt')..writeAsStringSync('1. 求 f(x)=x^2 的导数');
      final empty = File('${tmp.path}/empty.txt')..writeAsBytesSync(const []);
      final subdir = await Directory('${tmp.path}/notes').create();

      final okRes = await readDroppedDesktopFile(valid.path);
      expect(okRes.isOk, isTrue);
      expect(okRes.name, '高数期末卷.txt');
      expect(utf8.decode(okRes.bytes!), contains('求 f(x)=x^2'));

      final emptyRes = await readDroppedDesktopFile(empty.path);
      expect(emptyRes.isOk, isFalse);
      expect(emptyRes.error, contains('为空'));

      final dirRes = await readDroppedDesktopFile(subdir.path);
      expect(dirRes.isOk, isFalse);
      expect(dirRes.error, contains('文件夹'));

      final missingRes = await readDroppedDesktopFile('${tmp.path}/does_not_exist.pdf');
      expect(missingRes.isOk, isFalse);
      expect(missingRes.error, contains('找不到'));
    });
  });

  group('EduHomeBlankBoardCard interactions & layouts', () {
    testWidgets('renders cleanly across surfaces, themes, viewports, and 1.5x text scale with zero overflow', (
      tester,
    ) async {
      for (final surface in EduBoardSurface.values) {
        for (final compact in [false, true]) {
          _setViewport(tester, compact ? const Size(390, 844) : const Size(1024, 768));
          await tester.pumpWidget(
            testApp(
              Builder(
                builder: (context) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    disableAnimations: true,
                    textScaler: const TextScaler.linear(1.5),
                  ),
                  child: Scaffold(
                    body: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: EduHomeBlankBoardCard(
                        surface: surface,
                        compact: compact,
                        onImportMaterial: () {},
                        onDropFile: (_) {},
                        onSubmitTopic: (_) => true,
                        onOpenBoard: () {},
                        onReplayTutorial: () {},
                      ),
                    ),
                  ),
                ),
              ),
              brightness: surface.isDarkBoard ? Brightness.dark : Brightness.light,
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.text('今天想学点什么？'), findsOneWidget);
          expect(find.byKey(EduHomeBlankBoardCard.uploadButtonKey), findsOneWidget);
          expect(find.byKey(EduHomeBlankBoardCard.topicFieldKey), findsOneWidget);
          expect(find.byKey(EduHomeBlankBoardCard.submitTopicKey), findsOneWidget);
          expect(find.byKey(EduHomeBlankBoardCard.replayTutorialKey), findsOneWidget);
          expect(find.byKey(EduHomeBlankBoardCard.expandBoardKey), findsOneWidget);
        }
      }
    });

    testWidgets('handles click upload, OS drag-hover & drop, topic submit, expand & replay', (
      tester,
    ) async {
      _setViewport(tester, const Size(1024, 768));
      var imports = 0;
      var expands = 0;
      var replays = 0;
      final submittedTopics = <String>[];
      final droppedFiles = <({String name, Uint8List bytes})>[];
      final dropErrors = <String>[];

      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(24),
              child: EduHomeBlankBoardCard(
                onImportMaterial: () => imports++,
                onOpenBoard: () => expands++,
                onReplayTutorial: () => replays++,
                onSubmitTopic: (topic) {
                  submittedTopics.add(topic);
                  return true;
                },
                onDropFile: droppedFiles.add,
                onDropError: dropErrors.add,
                fileReader: (path, {heldBytes = 0}) async {
                  if (path.endsWith('bad.bin')) {
                    return const DesktopDroppedFileResult.error('文件「bad.bin」为空，无法导入');
                  }
                  return DesktopDroppedFileResult.ok('线性代数讲义.pdf', Uint8List.fromList([1, 2, 3, 4]));
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Click upload area.
      await tester.tap(find.byKey(EduHomeBlankBoardCard.uploadButtonKey));
      await tester.pump();
      expect(imports, 1);

      // 2. Native OS drag hover -> visual feedback -> drop file.
      final dropCenter = tester.getCenter(find.byKey(EduHomeBlankBoardCard.dropZoneKey));
      DesktopFileDropService.instance.dispatchForTesting(
        DesktopDropEvent(phase: DesktopDropPhase.entered, position: dropCenter),
      );
      await tester.pump();
      expect(find.text('松开上传'), findsOneWidget);

      DesktopFileDropService.instance.dispatchForTesting(
        DesktopDropEvent(
          phase: DesktopDropPhase.dropped,
          position: dropCenter,
          paths: const ['/tmp/线性代数讲义.pdf'],
        ),
      );
      await tester.pump();
      expect(find.text('松开上传'), findsNothing);
      expect(droppedFiles.length, 1);
      expect(droppedFiles.single.name, '线性代数讲义.pdf');

      // 3. Invalid dropped file surfaces error without invoking onDropFile.
      DesktopFileDropService.instance.dispatchForTesting(
        DesktopDropEvent(
          phase: DesktopDropPhase.dropped,
          position: dropCenter,
          paths: const ['/tmp/bad.bin'],
        ),
      );
      await tester.pump();
      expect(dropErrors, ['文件「bad.bin」为空，无法导入']);

      // 4. Enter topic & submit via button, then via Enter key.
      await tester.enterText(find.byKey(EduHomeBlankBoardCard.topicFieldKey), '  傅里叶级数  ');
      await tester.pump();
      await tester.tap(find.byKey(EduHomeBlankBoardCard.submitTopicKey));
      await tester.pump();
      expect(submittedTopics, ['傅里叶级数']);
      expect(
        tester.widget<TextField>(find.byKey(EduHomeBlankBoardCard.topicFieldKey)).controller!.text,
        isEmpty,
      );

      await tester.enterText(find.byKey(EduHomeBlankBoardCard.topicFieldKey), '特征值几何意义');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pump();
      expect(submittedTopics, ['傅里叶级数', '特征值几何意义']);

      // 5. Expand whiteboard & replay tutorial actions.
      await tester.tap(find.byKey(EduHomeBlankBoardCard.expandBoardKey));
      await tester.pump();
      expect(expands, 1);

      await tester.tap(find.byKey(EduHomeBlankBoardCard.replayTutorialKey));
      await tester.pump();
      expect(replays, 1);
    });

    testWidgets('ignores stale async dropped-file read when superseded by a newer drop', (tester) async {
      _setViewport(tester, const Size(1024, 768));
      final firstRead = Completer<DesktopDroppedFileResult>();
      final secondRead = Completer<DesktopDroppedFileResult>();
      final droppedNames = <String>[];

      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: EduHomeBlankBoardCard(
              onDropFile: (f) => droppedNames.add(f.name),
              fileReader: (path, {heldBytes = 0}) => path.contains('first') ? firstRead.future : secondRead.future,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final center = tester.getCenter(find.byKey(EduHomeBlankBoardCard.dropZoneKey));
      DesktopFileDropService.instance.dispatchForTesting(
        DesktopDropEvent(phase: DesktopDropPhase.dropped, position: center, paths: const ['/tmp/first.pdf']),
      );
      DesktopFileDropService.instance.dispatchForTesting(
        DesktopDropEvent(phase: DesktopDropPhase.dropped, position: center, paths: const ['/tmp/second.pdf']),
      );

      secondRead.complete(DesktopDroppedFileResult.ok('second.pdf', Uint8List.fromList([2])));
      await tester.pump();
      firstRead.complete(DesktopDroppedFileResult.ok('first.pdf', Uint8List.fromList([1])));
      await tester.pump();

      expect(droppedNames, ['second.pdf']);
    });

    testWidgets('only a foreground target can read and forward files under nested navigation', (tester) async {
      final read = Completer<DesktopDroppedFileResult>();
      final budgets = <int>[];
      final delivered = <String>[];
      await tester.pumpWidget(
        testApp(
          Navigator(
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (_) => Stack(
                fit: StackFit.expand,
                children: [
                  DesktopFileDropZone(
                    captureDropScope: () => (heldBytes: 123, isCurrent: () => true),
                    fileReader: (path, {heldBytes = 0}) {
                      budgets.add(heldBytes);
                      return read.future;
                    },
                    onFileDropped: (file) => delivered.add(file.name),
                    builder: (_, _) => const SizedBox.expand(),
                  ),
                  const Positioned(left: 0, top: 0, width: 100, height: 100, child: AbsorbPointer()),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      void drop(Offset at) => DesktopFileDropService.instance.dispatchForTesting(
        DesktopDropEvent(phase: DesktopDropPhase.dropped, position: at, paths: const ['/tmp/test.png']),
      );

      drop(const Offset(20, 20));
      expect(budgets, isEmpty);
      final center = tester.getCenter(find.byType(DesktopFileDropZone));
      drop(center);
      expect(budgets, [123]);
      unawaited(
        showDialog<void>(
          context: tester.element(find.byType(DesktopFileDropZone)),
          builder: (_) => const AlertDialog(title: Text('暂停')),
        ),
      );
      // Before the root barrier even paints, the nested route still reports isCurrent.
      drop(center);
      read.complete(DesktopDroppedFileResult.ok('test.png', _tinyPng));
      await tester.pumpAndSettle();
      expect(budgets, [123]);
      expect(delivered, isEmpty);
    });
  });

  group('EduStudyDesk tutorial vs blank whiteboard centerpiece', () {
    testWidgets('showBoardTutorial=false replaces duplicate upload card with single unified blank whiteboard', (
      tester,
    ) async {
      for (final vp in [const Size(390, 844), const Size(640, 818), const Size(1024, 768), const Size(1280, 818)]) {
        _setViewport(tester, vp);
        var opens = 0;
        var replays = 0;
        await tester.pumpWidget(
          testApp(
            Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: Scaffold(
                  body: EduStudyDesk(
                    showBoardTutorial: false,
                    now: DateTime(2026, 4, 12, 15, 0),
                    onOpenBoard: () => opens++,
                    onImportMaterial: () {},
                    onDropFile: (_) {},
                    onSubmitBoardTopic: (_) => true,
                    onReplayBoardTutorial: () => replays++,
                    onToggleStepHint: () {},
                    onSearchSource: () {},
                    onStartSprint: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byKey(EduStudyDesk.blankBoardCardKey), findsOneWidget);
        expect(find.text('今天想学点什么？'), findsOneWidget);
        // No duplicate external upload cards when the blank whiteboard holds the unified component.
        expect(find.byKey(EduStudyDesk.importCardKey), findsNothing);
        expect(find.byKey(EduStudyDesk.importPrimaryKey), findsNothing);
        expect(find.byType(EduBoardHeroTile), findsNothing);
        // Both expand and tutorial replay actions are wired on the blank whiteboard.
        expect(find.byKey(EduHomeBlankBoardCard.expandBoardKey), findsOneWidget);
        await tester.tap(find.byKey(EduHomeBlankBoardCard.expandBoardKey));
        await tester.pump();
        expect(opens, 1);
        await tester.tap(find.byKey(EduHomeBlankBoardCard.replayTutorialKey));
        await tester.pump();
        expect(replays, 1);
        // Outer Study Desk frame stays preserved with concise copy.
        expect(find.text('下午好'), findsOneWidget);
        expect(find.text('解题提示'), findsOneWidget);
        expect(find.text('查找讲义原文'), findsOneWidget);
        expect(find.text('考前复习'), findsOneWidget);
      }
    });

    test('rewritten quick starter prompts preserve hint-only / source-lookup intent and study milestone matching', () {
      final deskHint = eduDeskQuickStarters.firstWhere((s) => s.id == 'hint').prompt;
      final deskSource = eduDeskQuickStarters.firstWhere((s) => s.id == 'source').prompt;
      final emptyHint = eduDefaultSuggestions.firstWhere((s) => s.label == '解题提示').prompt;
      final emptySource = eduDefaultSuggestions.firstWhere((s) => s.label == '查找讲义原文').prompt;

      expect(emptyHint, deskHint);
      expect(emptySource, deskSource);

      final hintPrompt = '$deskHint求 f(x) = x^2 * sin(x) 的导数';
      final sourcePrompt = '$deskSource拉格朗日中值定理';

      expect(detectEduLearningIntent(hintPrompt), EduLearningIntent.none);
      expect(detectEduLearningIntent(sourcePrompt), EduLearningIntent.none);
      expect(eduCountsAsStudySubmission(hintPrompt), isTrue);
      expect(eduCountsAsStudySubmission(sourcePrompt), isTrue);
    });

    testWidgets('tutorial hero state identity is preserved when onBoardTutorialDisplayed activates', (tester) async {
      _setViewport(tester, const Size(1280, 818));
      var displays = 0;

      Widget buildDesk(VoidCallback? onDisplayed) => testApp(
        Scaffold(
          body: EduStudyDesk(
            showBoardTutorial: true,
            onBoardTutorialDisplayed: onDisplayed,
            onOpenBoard: () {},
            onStartBoardLecture: () {},
          ),
        ),
      );

      await tester.pumpWidget(buildDesk(null));
      await tester.pump();
      final before = tester.state(find.byType(EduBoardHeroTile));
      expect(displays, 0);

      await tester.pumpWidget(buildDesk(() => displays++));
      await pumpFrames(tester, 4);
      final after = tester.state(find.byType(EduBoardHeroTile));
      expect(identical(before, after), isTrue);
      expect(displays, 1);
    });
  });

  group('showEduMaterialIntakeSheet preloaded initialFile', () {
    testWidgets('preloads dropped text file on File tab and image file on Photo tab', (tester) async {
      _setViewport(tester, const Size(1024, 768));
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  ElevatedButton(
                    key: const ValueKey('open-txt'),
                    onPressed: () => showEduMaterialIntakeSheet(
                      context,
                      initialFile: (
                        name: '高数习题.txt',
                        bytes: Uint8List.fromList(utf8.encode('1. 求极限 lim(x->0) sin(x)/x')),
                      ),
                    ),
                    child: const Text('txt'),
                  ),
                  ElevatedButton(
                    key: const ValueKey('open-img'),
                    onPressed: () => showEduMaterialIntakeSheet(
                      context,
                      initialFile: (name: '错题拍照.png', bytes: _tinyPng),
                    ),
                    child: const Text('img'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('open-txt')));
      await tester.pumpAndSettle();
      expect(find.text('高数习题.txt'), findsOneWidget);
      expect(find.text('白板讲解'), findsOneWidget);

      // A keyboard resize must preserve the dropped file and keep the dialog above the keyboard.
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(EduMaterialIntakeSheet)).bottom, lessThanOrEqualTo(768 - 300));
      expect(find.text('高数习题.txt'), findsOneWidget);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('open-img')));
      await tester.pumpAndSettle();
      expect(find.text('错题拍照.png'), findsOneWidget);
      expect(find.text('白板讲解'), findsOneWidget);
    });
  });

  group('ChatScreen end-to-end first-visit tutorial -> subsequent blank whiteboard', () {
    Future<ChatHarness> pumpChat(
      WidgetTester tester, {
      String? session,
      double width = 1280,
      Widget Function(Widget chat)? wrap,
      EduBookshelfRepository? bookshelf,
    }) async {
      _setViewport(tester, Size(width, 820));
      mockClipboard(tester);
      final harness = ChatHarness(session: session);
      await tester.pumpWidget(
        testApp(
          Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: wrap?.call(const ChatScreen()) ?? const ChatScreen(),
            ),
          ),
          overrides: [
            ...harness.overrides,
            drawerScopeProvider.overrideWithValue(null),
            eduEditionProvider.overrideWithValue(true),
            eduBookshelfRepoProvider.overrideWithValue(bookshelf ?? _InMemoryBookshelfRepo()),
            studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
          ],
        ),
      );
      await pumpFrames(tester, 8);
      return harness;
    }

    testWidgets('topic launch preserves both inputs and never sends a pending draft, quote, mode or attachment', (
      tester,
    ) async {
      await EduBoardStore.saveHomeTutorialSeen();
      final harness = await pumpChat(tester);
      final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
      final composer = tester.widget<Composer>(find.byType(Composer)).controller;
      final topic = find.byKey(EduHomeBlankBoardCard.topicFieldKey);
      await tester.enterText(topic, '微积分');

      Future<void> tryTopic([String notice = '请先发送或清空底部草稿']) async {
        await tester.pump();
        await tester.tap(find.byKey(EduHomeBlankBoardCard.submitTopicKey));
        await pumpFrames(tester, 4);
        expect(harness.sessions.creates, 0);
        expect(tester.widget<TextField>(topic).controller!.text, '微积分');
        expect(find.textContaining(notice), findsOneWidget);
      }

      final hint = find.byKey(EduStudyDesk.starterHintKey);
      await tester.tap(hint);
      await tryTopic('请先退出解题提示模式');
      expect(composer.text, isEmpty);
      await tester.tap(hint);
      await tester.pump();
      composer.text = '尚未发送的内容';
      await tryTopic();
      expect(composer.text, '尚未发送的内容');
      composer.clear();
      final quotes = container.read(composerQuoteProvider.notifier);
      quotes.set('new', '保留的引用');
      await tryTopic();
      expect(container.read(composerQuoteProvider)['new'], '保留的引用');
      quotes.clear('new');
      final modes = container.read(generateModeProvider.notifier);
      modes.set('new', const GenerateParams());
      await tryTopic('请先退出底部输入框的生成模式');
      expect(container.read(generateModeProvider).byKey['new'], isNotNull);
      modes.set('new', null);
      final file = DraftAttachment.sniff('未发送.png', _tinyPng);
      container.read(composeInboxProvider.notifier).push(ComposeRequest(attachments: [file]));
      await tryTopic();
      expect(container.read(draftStoreProvider).drafts['new']!.attachments, [file]);
      final zone = tester.widget<DesktopFileDropZone>(find.byType(DesktopFileDropZone));
      expect(zone.captureDropScope!().heldBytes, file.size);
    });

    testWidgets('reselecting new chat retires a pending topic creation before draft migration', (tester) async {
      await EduBoardStore.saveHomeTutorialSeen();
      final harness = await pumpChat(tester);
      final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
      final gate = harness.sessions.gate = Completer<void>();
      await tester.enterText(find.byKey(EduHomeBlankBoardCard.topicFieldKey), '旧课题');
      await tester.pump();
      await tester.tap(find.byKey(EduHomeBlankBoardCard.submitTopicKey));
      await tester.pump();
      expect(harness.sessions.creates, 1);

      container.read(currentSessionProvider.notifier).select(null);
      final composer = tester.widget<Composer>(find.byType(Composer)).controller;
      composer.text = '新课题的草稿';
      container.read(composerQuoteProvider.notifier).set('new', '新引用');
      gate.complete();
      await pumpFrames(tester);
      expect(container.read(currentSessionProvider), isNull);
      expect(container.read(draftStoreProvider).drafts['new']?.text, '新课题的草稿');
      expect(container.read(draftStoreProvider).drafts[harness.sessions.created], isNull);
      expect(container.read(composerQuoteProvider)['new'], '新引用');
      expect(harness.controllers, isEmpty);

      tester.widget<Composer>(find.byType(Composer)).onSend();
      await pumpFrames(tester);
      expect(harness.sessions.creates, 2);
      expect(container.read(currentSessionProvider), harness.sessions.created);
      expect(harness.controllers[harness.sessions.created]!.sent.single, contains('新课题的草稿'));
    });

    testWidgets('the launch cover keeps the tutorial unseen even with tickers enabled', (tester) async {
      final launch = LaunchController(snapshot: snapshotFor(), native: false);
      LaunchController.active.value = launch;
      addTearDown(launch.gone);
      await pumpChat(tester, wrap: (chat) => LaunchUnder(child: chat));
      expect(find.byType(EduBoardHeroTile, skipOffstage: false), findsOneWidget);
      expect(await EduBoardStore.loadHomeTutorialSeen(), isFalse);
      launch.gone();
      await pumpFrames(tester);
      expect(await EduBoardStore.loadHomeTutorialSeen(), isTrue);
      expect(find.byType(EduBoardHeroTile), findsOneWidget);
    });

    testWidgets('the phone tutorial must scroll into the desk viewport to count as displayed', (tester) async {
      var displays = 0;
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: SizedBox(width: 390, height: 100, child: EduStudyDesk(onBoardTutorialDisplayed: () => displays++)),
          ),
        ),
      );
      await pumpFrames(tester);
      final card = find.byKey(EduStudyDesk.compactBoardCardKey);
      final viewport = tester.getRect(find.byType(EduStudyDesk));
      expect(tester.getRect(card).overlaps(viewport), isFalse);
      expect(displays, 0);
      await tester.ensureVisible(card);
      await pumpFrames(tester);
      expect(tester.getRect(card).overlaps(viewport), isTrue);
      expect(displays, 1);
    });

    testWidgets('narrow rail does not record a first visit until the tutorial actually appears', (tester) async {
      await pumpChat(tester, width: 320);
      expect(find.byType(EduStudyDesk), findsOneWidget);
      expect(find.byKey(EduStudyDesk.compactBoardCardKey), findsNothing);
      expect(await EduBoardStore.loadHomeTutorialSeen(), isFalse);
      tester.view.physicalSize = const Size(390, 820);
      await pumpFrames(tester);
      expect(find.byKey(EduStudyDesk.compactBoardCardKey), findsOneWidget);
      expect(await EduBoardStore.loadHomeTutorialSeen(), isTrue);
    });

    testWidgets('existing chat and a late success after disposal never consume the home tutorial', (tester) async {
      final harness = await pumpChat(tester, session: 's1');
      final chat = harness.controllers['s1']!;
      final composer = tester.widget<Composer>(find.byType(Composer));
      composer.controller.text = '你好';
      composer.onSend();
      await pumpFrames(tester);
      expect(chat.sent, ['你好']);
      expect(await EduBoardStore.loadHomeTutorialSeen(), isFalse);
      final pending = Completer<bool>();
      chat.sendResult = pending.future;
      composer.controller.text = '谢谢';
      composer.onSend();
      await pumpFrames(tester);
      expect(chat.sent, ['你好', '谢谢']);
      await tester.pumpWidget(const SizedBox.shrink());
      pending.complete(true);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(await EduBoardStore.loadHomeTutorialSeen(), isFalse);
    });

    for (final drawerFirst in [true, false]) {
      testWidgets('drawer and desk share one intake during bookshelf load (drawer first: $drawerFirst)', (
        tester,
      ) async {
        await EduBoardStore.saveHomeTutorialSeen();
        final gate = Completer<void>();
        await pumpChat(
          tester,
          bookshelf: _InMemoryBookshelfRepo(holdLoad: gate),
          wrap: (chat) => Scaffold(
            body: Row(
              children: [
                SizedBox(width: 320, child: EduBookshelfDrawerHost(onClose: () {})),
                Expanded(child: chat),
              ],
            ),
          ),
        );
        final desk = tester.widget<EduStudyDesk>(find.byType(EduStudyDesk));
        final drawer = tester.widget<EduBookshelfDrawerBody>(find.byType(EduBookshelfDrawerBody));
        final oldDrop = desk.captureDropScope!();
        final first = drawerFirst ? drawer.onAddSubject! : desk.onImportMaterial!;
        final second = drawerFirst ? desk.onImportMaterial! : drawer.onAddSubject!;
        first();
        second();
        drawer.onImportMaterial!();
        await tester.pump();
        final sheet = find.byType(EduMaterialIntakeSheet, skipOffstage: false);
        expect(sheet, findsNothing);
        expect(oldDrop.isCurrent(), isFalse);
        gate.complete();
        await pumpFrames(tester);
        expect(sheet, findsOneWidget);
        expect(desk.captureDropScope!().isCurrent(), isFalse);
        expect(
          tester.widget<EduMaterialIntakeSheet>(sheet).intent,
          drawerFirst ? EduIntakeIntent.createSubject : EduIntakeIntent.importMaterial,
        );
        second();
        await pumpFrames(tester);
        expect(sheet, findsOneWidget);
        await tester.tap(find.byTooltip('关闭'));
        await pumpFrames(tester);
        expect(sheet, findsNothing);
        expect(oldDrop.isCurrent(), isFalse);
        expect(desk.captureDropScope!().isCurrent(), isTrue);
        second();
        await pumpFrames(tester);
        expect(sheet, findsOneWidget);
        expect(
          tester.widget<EduMaterialIntakeSheet>(sheet).intent,
          drawerFirst ? EduIntakeIntent.importMaterial : EduIntakeIntent.createSubject,
        );
      });
    }

    testWidgets('two intake requests open only one sheet and supersede an earlier drop', (tester) async {
      await EduBoardStore.saveHomeTutorialSeen();
      await pumpChat(tester);
      final desk = tester.widget<EduStudyDesk>(find.byType(EduStudyDesk));
      final drop = desk.captureDropScope!();
      expect(drop.isCurrent(), isTrue);
      desk.onImportMaterial!();
      desk.onImportMaterial!();
      await pumpFrames(tester);
      expect(find.byType(EduMaterialIntakeSheet, skipOffstage: false), findsOneWidget);
      await tester.tap(find.byTooltip('关闭'));
      await pumpFrames(tester);
      expect(find.byType(EduMaterialIntakeSheet), findsNothing);
      expect(drop.isCurrent(), isFalse);
    });

    testWidgets('first visit shows tutorial and skipping enters blank whiteboard; next launch starts on blank board', (
      tester,
    ) async {
      // 1. First visit shows the interactive whiteboard tutorial.
      await pumpChat(tester);
      expect(find.byType(EduBoardHeroTile), findsOneWidget);
      expect(find.text('交互白板教程'), findsOneWidget);
      expect(find.byKey(EduStudyDesk.blankBoardCardKey), findsNothing);
      expect(await EduBoardStore.loadHomeTutorialSeen(), isTrue);

      // Tapping 跳过 switches immediately to the blank whiteboard.
      await tester.tap(find.byKey(const ValueKey('edu-board-hero-skip-tutorial')));
      await pumpFrames(tester, 4);
      expect(find.byKey(EduStudyDesk.blankBoardCardKey), findsOneWidget);
      expect(find.text('今天想学点什么？'), findsOneWidget);
      expect(find.byType(EduBoardHeroTile), findsNothing);

      // 2. Subsequent visit (fresh ChatScreen + ProviderScope) starts directly on the blank whiteboard.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      final secondHarness = await pumpChat(tester);
      expect(find.byKey(EduStudyDesk.blankBoardCardKey), findsOneWidget);
      expect(find.text('今天想学点什么？'), findsOneWidget);
      expect(find.byType(EduBoardHeroTile), findsNothing);

      // 3. Expanding from the blank whiteboard opens the whiteboard cleanly and closes back to blank board.
      await tester.tap(find.byKey(EduHomeBlankBoardCard.expandBoardKey));
      await pumpFrames(tester, 12);
      expect(find.byType(EduBoardPage), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('edu-board-close')));
      await pumpFrames(tester, 8);
      expect(find.byKey(EduStudyDesk.blankBoardCardKey), findsOneWidget);
      expect(find.text('今天想学点什么？'), findsOneWidget);

      // 4. Replaying tutorial opens the interactive tutorial board without reverting home back to tutorial mode.
      await tester.tap(find.byKey(EduHomeBlankBoardCard.replayTutorialKey));
      await pumpFrames(tester, 12);
      expect(find.byType(EduBoardPage), findsOneWidget);
      expect(find.textContaining('教程示例'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('edu-board-close')));
      await pumpFrames(tester, 8);
      expect(find.byKey(EduStudyDesk.blankBoardCardKey), findsOneWidget);
      expect(find.text('今天想学点什么？'), findsOneWidget);

      // 5. Submitting a topic from the blank whiteboard creates a session and sends a whiteboard lecture prompt.
      await tester.enterText(find.byKey(EduHomeBlankBoardCard.topicFieldKey), '傅里叶级数');
      await tester.pump();
      await tester.tap(find.byKey(EduHomeBlankBoardCard.submitTopicKey));
      await pumpFrames(tester, 8);

      final created = secondHarness.controllers.values.firstOrNull;
      expect(created, isNotNull);
      expect(created!.sent, isNotEmpty);
      expect(created.sent.first, contains('【白板分步精讲】傅里叶级数'));
    });

    testWidgets('dropping a file onto the blank whiteboard opens material intake sheet preloaded with that file', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({'edu_board.home_tutorial_seen.v1': true});
      final tmp = Directory.systemTemp.createTempSync('dsh_chat_drop_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final sampleFile = File('${tmp.path}/概率论期中卷.txt')..writeAsStringSync('1. 已知 P(A)=0.4, 求 P(A|B)');

      await pumpChat(tester);
      expect(find.byKey(EduStudyDesk.blankBoardCardKey), findsOneWidget);
      final dropCenter = tester.getCenter(find.byKey(EduHomeBlankBoardCard.dropZoneKey));
      void drop() => DesktopFileDropService.instance.dispatchForTesting(
        DesktopDropEvent(phase: DesktopDropPhase.dropped, position: dropCenter, paths: [sampleFile.path]),
      );

      // Re-selecting the already-null chat does not rebuild or dispose the zone.
      final pending = _PendingFile();
      IOOverrides.runZoned(drop, stat: (_) async => sampleFile.statSync(), createFile: (_) => pending);
      await tester.pump();
      expect(pending.started, isTrue);
      final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
      container.read(currentSessionProvider.notifier).select(null);
      pending.bytes.complete(sampleFile.readAsBytesSync());
      await pumpFrames(tester);
      expect(find.byType(EduMaterialIntakeSheet), findsNothing);

      final fresh = _PendingFile()..bytes.complete(sampleFile.readAsBytesSync());
      IOOverrides.runZoned(drop, stat: (_) async => sampleFile.statSync(), createFile: (_) => fresh);
      await pumpFrames(tester, 8);

      expect(find.byType(EduMaterialIntakeSheet), findsOneWidget);
      expect(find.text('概率论期中卷.txt'), findsOneWidget);
      expect(find.text('白板讲解'), findsOneWidget);

      // While the intake dialog is covering the home route, a second OS drop
      // must not open a duplicate sheet underneath it.
      drop();
      await pumpFrames(tester, 4);
      expect(find.byType(EduMaterialIntakeSheet), findsOneWidget);
    });

    testWidgets('returning visit never flashes EduBoardHeroTile on frame 1 while preferences hydrate', (tester) async {
      SharedPreferences.setMockInitialValues({'edu_board.home_tutorial_seen.v1': true});
      _setViewport(tester, const Size(1280, 820));
      mockClipboard(tester);
      final harness = ChatHarness();
      await tester.pumpWidget(
        testApp(
          const ChatScreen(),
          overrides: [
            ...harness.overrides,
            drawerScopeProvider.overrideWithValue(null),
            eduEditionProvider.overrideWithValue(true),
            eduBookshelfRepoProvider.overrideWithValue(_InMemoryBookshelfRepo()),
            studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
          ],
        ),
      );
      // Assert immediately on frame 1 before async SharedPreferences completes.
      expect(find.byType(EduBoardHeroTile), findsNothing);
      expect(find.byKey(EduStudyDesk.blankBoardCardKey), findsOneWidget);

      await pumpFrames(tester, 8);
      expect(find.byType(EduBoardHeroTile), findsNothing);
      expect(find.byKey(EduStudyDesk.blankBoardCardKey), findsOneWidget);
    });

    testWidgets('first-visit tutorial stays unseen while disconnected and persists once connected', (tester) async {
      _setViewport(tester, const Size(1280, 820));
      mockClipboard(tester);
      final harness = ChatHarness(connected: false);
      final bookshelf = _InMemoryBookshelfRepo();

      Widget buildApp(AsyncValue<HostConnection?> connection) => testApp(
        Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: const ChatScreen(),
          ),
        ),
        overrides: [
          activeConnectionProvider.overrideWithValue(connection),
          ...harness.overrides.sublist(1),
          drawerScopeProvider.overrideWithValue(null),
          eduEditionProvider.overrideWithValue(true),
          eduBookshelfRepoProvider.overrideWithValue(bookshelf),
          studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
        ],
      );

      await tester.pumpWidget(buildApp(const AsyncLoading<HostConnection?>()));
      await pumpFrames(tester, 8);
      expect(find.byType(EduBoardHeroTile), findsOneWidget);
      expect(await EduBoardStore.loadHomeTutorialSeen(), isFalse);

      // Once connected, the already-mounted tutorial records first-visit exposure.
      await tester.pumpWidget(buildApp(AsyncData<HostConnection?>(fakeConnection)));
      await pumpFrames(tester, 8);
      expect(await EduBoardStore.loadHomeTutorialSeen(), isTrue);
    });

    testWidgets('blank board topic submit refuses to mutate composer when connection drops', (tester) async {
      await EduBoardStore.saveHomeTutorialSeen();
      _setViewport(tester, const Size(1280, 820));
      mockClipboard(tester);
      final harness = ChatHarness();
      final bookshelf = _InMemoryBookshelfRepo();

      Widget buildApp(AsyncValue<HostConnection?> connection) => testApp(
        Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: const ChatScreen(),
          ),
        ),
        overrides: [
          activeConnectionProvider.overrideWithValue(connection),
          ...harness.overrides.sublist(1),
          drawerScopeProvider.overrideWithValue(null),
          eduEditionProvider.overrideWithValue(true),
          eduBookshelfRepoProvider.overrideWithValue(bookshelf),
          studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
        ],
      );

      await tester.pumpWidget(buildApp(AsyncData<HostConnection?>(fakeConnection)));
      await pumpFrames(tester, 8);

      final topic = find.byKey(EduHomeBlankBoardCard.topicFieldKey);
      await tester.enterText(topic, '拉格朗日中值定理');
      await tester.pump();

      final desk = tester.widget<EduStudyDesk>(find.byType(EduStudyDesk));
      // Simulate connection drop right before submit callback fires.
      await tester.pumpWidget(buildApp(const AsyncData<HostConnection?>(null)));
      await tester.pump();

      expect(desk.onSubmitBoardTopic!('拉格朗日中值定理'), isFalse);
      expect(tester.widget<Composer>(find.byType(Composer)).controller.text, isEmpty);
      expect(harness.sessions.creates, 0);
    });
  });
}
