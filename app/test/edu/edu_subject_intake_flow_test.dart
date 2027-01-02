// End-to-end verification that "新建科目" and "导入试卷讲义" share the exact same
// EduMaterialIntakeSheet Studio UI and hand off uploaded materials via the
// space-delimited `/dsh-edu ` skill badge + attachment rather than raw prompt text.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/composer_insert.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/draft_store.dart';
import 'package:dsh_app/state/compose_inbox.dart';
import 'package:dsh_app/state/edu_desk_theme.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/mention/mention_chip.dart';
import 'package:dsh_app/ui/chat/mention/mention_syntax.dart';
import 'package:dsh_app/ui/edu/edu_material_intake_sheet.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:dsh_app/ui/edu/edu_study_desk.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

class _InMemoryBookshelfRepo extends EduBookshelfRepository {
  _InMemoryBookshelfRepo({this.holdSave});

  final Completer<void>? holdSave;
  bool saving = false;
  EduBookshelfState _state = EduBookshelfState.empty;

  @override
  Future<EduBookshelfState> load() async => _state;

  @override
  Future<void> save(EduBookshelfState state) async {
    saving = true;
    await holdSave?.future;
    _state = state;
  }

  @override
  Future<void> clear() async {
    _state = EduBookshelfState.empty;
  }
}

class _UnreadableBookshelfRepo extends _InMemoryBookshelfRepo {
  @override
  Future<EduBookshelfState> load() async => throw StateError('read failed');
}

class _FakeAttachmentPicker implements AttachmentPicker {
  _FakeAttachmentPicker({this.fileAttachment});

  final DraftAttachment? fileAttachment;

  @override
  Future<List<DraftAttachment>> pickImages({required int limit}) async => const [];

  @override
  Future<DraftAttachment?> takePhoto() async => null;

  @override
  Future<PickedAttachments> pickFiles({int limit = maxAttachments, int heldBytes = 0}) async =>
      PickedAttachments([?fileAttachment]);

  @override
  Future<String?> pickTextFile({int maxBytes = 64 * 1024}) async => null;
}

class _BudgetRefusal extends FakePicker {
  @override
  Future<PickedAttachments> pickFiles({int limit = maxAttachments, int heldBytes = 0}) async =>
      PickedAttachments(const [], problem: appL10n.stateAttachmentTotalLimit);
}

class _ImagesOnly extends DshClient {
  _ImagesOnly() : super(DshConnection(Uri.parse('http://127.0.0.1:9')));

  @override
  bool get supportsFileUpload => false;

  @override
  Stream<WorkspaceUpdate> watchWorkspaces() => const Stream.empty();
}

// Exercise the tray budget without allocating hundreds of megabytes.
class _LargeFile extends DraftAttachment {
  _LargeFile(String name) : super(name: name, bytes: Uint8List(1));

  @override
  int get size => maxFileBytes;
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<({ProviderContainer container, bool Function() closed})> tapNewSubject(
    WidgetTester tester,
    EduBookshelfRepository repo,
  ) async {
    final container = ProviderContainer(
      overrides: [
        eduEditionProvider.overrideWithValue(true),
        eduBookshelfRepoProvider.overrideWithValue(repo),
        studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
        attachmentPickerProvider.overrideWithValue(_FakeAttachmentPicker()),
      ],
    );
    addTearDown(container.dispose);

    tester.view.physicalSize = const Size(1024, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    var closed = false;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: SizedBox(width: 320, child: EduBookshelfDrawerHost(onClose: () => closed = true)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Tap "新建科目" inside the bookshelf drawer `⋯` overflow menu.
    await tester.tap(find.byKey(const ValueKey('edu-drawer-more-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-drawer-add-subject')));
    await tester.pumpAndSettle();
    return (container: container, closed: () => closed);
  }

  testWidgets('新科目 reports a persistent bookshelf read failure without opening intake', (tester) async {
    final repo = _UnreadableBookshelfRepo();
    final (:container, :closed) = await tapNewSubject(tester, repo);

    expect(find.text('书架暂时无法读取，请稍后重试'), findsOneWidget);
    expect(find.byType(EduMaterialIntakeSheet), findsNothing);
    expect(repo.saving, isFalse);
    expect(container.read(composeInboxProvider), isEmpty);
    expect(closed(), isFalse);
  });

  testWidgets('tapping 新科目 in EduBookshelfDrawerHost opens unified intake sheet and creates empty subject', (
    tester,
  ) async {
    final (:container, :closed) = await tapNewSubject(tester, _InMemoryBookshelfRepo());

    // Opens the compact EduMaterialIntakeSheet with optional upload toggle collapsed by default.
    expect(find.byType(EduMaterialIntakeSheet), findsOneWidget);
    expect(find.byKey(const ValueKey('edu_intake_toggle_optional_upload')), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('edu_intake_custom_subject_field')), '离散数学');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu_intake_create_subject_only')));
    await tester.pumpAndSettle();

    // Subject is persisted on the bookshelf; composer inbox stays empty (no raw prompt sent).
    expect(container.read(eduBookshelfProvider).bookByName('离散数学'), isNotNull);
    expect(container.read(composeInboxProvider), isEmpty);
    expect(closed(), isFalse);
  });

  Future<({ProviderContainer container, bool Function() closed, VoidCallback showChat})> uploadSubject(
    WidgetTester tester,
    _InMemoryBookshelfRepo repo,
  ) async {
    final sampleTxt = Uint8List.fromList(utf8.encode('1. 求极限 lim(x->0) sin(x)/x。\n参考答案：1'));
    final fakeFile = DraftAttachment.sniff('高数真题.txt', sampleTxt);
    final harness = ChatHarness(connected: false);
    tester.view.physicalSize = const Size(1024, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    mockClipboard(tester);
    final showChat = ValueNotifier(false);
    addTearDown(showChat.dispose);
    var closed = false;
    await tester.pumpWidget(
      testApp(
        ValueListenableBuilder<bool>(
          valueListenable: showChat,
          builder: (context, chat, _) => chat
              ? const ChatScreen()
              : Scaffold(
                  body: SizedBox(width: 320, child: EduBookshelfDrawerHost(onClose: () => closed = true)),
                ),
        ),
        overrides: [
          for (final override in harness.overrides)
            if (override.origin != attachmentPickerProvider) override,
          attachmentPickerProvider.overrideWithValue(_FakeAttachmentPicker(fileAttachment: fakeFile)),
          eduEditionProvider.overrideWithValue(true),
          eduBookshelfRepoProvider.overrideWithValue(repo),
          studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
        ],
      ),
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(EduBookshelfDrawerHost)));
    await tester.tap(find.byKey(const ValueKey('edu-drawer-more-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-drawer-add-subject')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('edu_intake_custom_subject_field')), '高等数学');
    await tester.pumpAndSettle();

    // Pick file directly from the unified Create Subject sheet.
    await tester.tap(find.byKey(const ValueKey('edu_intake_toggle_optional_upload')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('选择文件'));
    await tester.pumpAndSettle();
    expect(find.text('高数真题.txt'), findsOneWidget);

    await tester.tap(find.text('开始试做'));
    await tester.pumpAndSettle();
    return (container: container, closed: () => closed, showChat: () => showChat.value = true);
  }

  testWidgets('uploading a file inside 新科目 queues /dsh-edu skill badge + attachment without raw prompt text', (
    tester,
  ) async {
    final (:container, :closed, :showChat) = await uploadSubject(tester, _InMemoryBookshelfRepo());

    // Subject & material persisted on bookshelf.
    final book = container.read(eduBookshelfProvider).bookByName('高等数学');
    expect(book, isNotNull);
    expect(book!.materials, hasLength(1));
    expect(book.materials.single.fileName, '高数真题.txt');

    // Compose inbox carries clean space-delimited concrete skill badge + uploaded attachment (ZERO raw prompt wall).
    final queued = container.read(composeInboxProvider);
    expect(queued, hasLength(1));
    expect(queued.single.skill, kEduPracticeSkillName);
    expect(queued.single.text, isEmpty);
    expect(queued.single.attachments, hasLength(1));
    expect(queued.single.attachments.single.name, '高数真题.txt');
    expect(book.materials.single.pages.single.text, contains('参考答案：1'));
    final staged = utf8.decode(queued.single.attachments.single.bytes);
    expect(staged, isNot(contains('参考答案：1')));
    expect(staged, contains('sin(x)/x'));
    expect(staged, contains('高等数学'));
    expect(staged, contains('高数真题.txt'));
    expect(closed(), isTrue);
    showChat();
    await pumpFrames(tester, 8);
    final draft = container.read(draftStoreProvider).drafts['new']!;
    expect(draft.text, '/edu-practice ');
    expect(draft.attachments, queued.single.attachments);
    expect(container.read(composeInboxProvider), isEmpty);
  });

  for (final back in [false, true]) {
    testWidgets('a host change during bookshelf save retires the intake (return to origin: $back)', (tester) async {
      final hold = Completer<void>();
      final repo = _InMemoryBookshelfRepo(holdSave: hold);
      final (:container, :closed, showChat: _) = await uploadSubject(tester, repo);
      expect(repo.saving, isTrue);
      final origin = container.read(activeHostProvider);
      final hosts = container.read(activeHostProvider.notifier);
      hosts.select(const HostRef.ssh('other'));
      if (back) {
        hosts.select(origin);
      } else {
        container.read(currentSessionProvider.notifier).select('other-chat');
      }
      hold.complete();
      await tester.pumpAndSettle();
      expect(container.read(currentSessionProvider), back ? isNull : 'other-chat');
      expect(container.read(composeInboxProvider), isEmpty);
      expect(closed(), isFalse);
    });

    testWidgets('queued intake cannot change a later selection or its drafts (return to origin: $back)', (
      tester,
    ) async {
      final (:container, :closed, :showChat) = await uploadSubject(tester, _InMemoryBookshelfRepo());
      expect(closed(), isTrue);
      expect(container.read(composeInboxProvider), hasLength(1));
      final origin = container.read(activeHostProvider);
      final hosts = container.read(activeHostProvider.notifier);
      hosts.select(const HostRef.ssh('other'));
      if (back) {
        hosts.select(origin);
      } else {
        container.read(currentSessionProvider.notifier).select('other-chat');
      }
      final original = DraftAttachment.sniff('unsent.png', tinyPng);
      final store = container.read(draftStoreProvider.notifier);
      store.save('new', '原草稿', [original]);
      store.save('other-chat', '原会话', const []);
      showChat();
      await pumpFrames(tester, 8);
      expect(container.read(composeInboxProvider), isEmpty);
      expect(container.read(currentSessionProvider), back ? isNull : 'other-chat');
      final drafts = container.read(draftStoreProvider).drafts;
      expect(drafts['new']!.text, '原草稿');
      expect(drafts['new']!.attachments, [original]);
      expect(drafts['other-chat']!.text, '原会话');
      expect(drafts['other-chat']!.attachments, isEmpty);
    });
  }

  testWidgets('ChatScreen consumes concrete ComposeRequest(skill: edu-practice/edu-board/edu-source) badges cleanly', (
    tester,
  ) async {
    usePhoneView(tester);
    mockClipboard(tester);
    final harness = ChatHarness();
    await tester.pumpWidget(
      testApp(
        const ChatScreen(),
        brightness: Brightness.dark,
        overrides: [
          ...harness.overrides,
          eduBookshelfRepoProvider.overrideWithValue(_InMemoryBookshelfRepo()),
          studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
        ],
      ),
    );
    await pumpFrames(tester, 8);

    final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
    final file = DraftAttachment.sniff('线性代数真题.txt', Uint8List.fromList(utf8.encode('1. 求矩阵特征值')));
    container
        .read(composeInboxProvider.notifier)
        .push(ComposeRequest(skill: kEduPracticeSkillName, attachments: [file], note: '已载入「线性代数真题.txt」'));
    await pumpFrames(tester, 10);

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, '/edu-practice ');
    expect(field.controller!.selection, const TextSelection.collapsed(offset: '/edu-practice '.length));

    // Inline concrete skill badge renders in the composer, with attachment card present and zero raw prompt dump.
    expect(
      find.byWidgetPredicate(
        (w) => w is MentionChip && w.kind == MentionKind.skill && w.label == kEduPracticeSkillName,
      ),
      findsOneWidget,
    );
    expect(find.text('线性代数真题.txt'), findsOneWidget);

    // Switching mode via another intake push replaces the empty mode badge cleanly instead of stacking two badges.
    container.read(composeInboxProvider.notifier).push(const ComposeRequest(skill: kEduBoardSkillName));
    await pumpFrames(tester, 10);
    expect(field.controller!.text, '/edu-board ');
    expect(
      find.byWidgetPredicate((w) => w is MentionChip && w.kind == MentionKind.skill && w.label == kEduBoardSkillName),
      findsOneWidget,
    );
  });

  test('eduIntakeSkillForMode maps each study mode to its concrete managed skill and distinct icon', () {
    expect(eduIntakeSkillForMode(EduIntakeMode.practiceMasked), 'edu-practice');
    expect(eduIntakeSkillForMode(EduIntakeMode.whiteboardLecture), 'edu-board');
    expect(eduIntakeSkillForMode(EduIntakeMode.quickReference), 'edu-source');
    expect(MentionChip.iconFor(MentionKind.skill, label: 'edu-practice'), AppIcons.lock);
    expect(MentionChip.iconFor(MentionKind.skill, label: 'edu-board'), AppIcons.write);
    expect(MentionChip.iconFor(MentionKind.skill, label: 'edu-source'), AppIcons.document);
  });

  test('buildEduIntakeUploadPayload masks pasted answers into a clean UTF-8 .txt attachment', () {
    const pasted = '1. 设 f(x) = x^2，求导数。\n参考答案：2x';
    final analyzed = EduMaterialIntakePipeline.analyze(fileName: '粘贴题目', rawText: pasted);
    const result = EduIntakeResult(
      subject: '高数',
      sourceName: '粘贴题目',
      rawText: pasted,
      mode: EduIntakeMode.practiceMasked,
    );
    final payload = buildEduIntakeUploadPayload(result: result, analyzed: analyzed);
    expect(payload, isNotNull);
    expect(payload!.name, '高数-粘贴题目.txt');
    final body = utf8.decode(payload.bytes);
    expect(body, contains('f(x) = x^2'));
    expect(body, isNot(contains('参考答案：2x')));
  });

  Future<ProviderContainer> mountChat(
    WidgetTester tester,
    ChatHarness harness, {
    bool imagesOnly = false,
    _InMemoryBookshelfRepo? repo,
  }) async {
    usePhoneView(tester);
    mockClipboard(tester);
    await tester.pumpWidget(
      testApp(
        const ChatScreen(),
        overrides: [
          for (final override in harness.overrides)
            if (!imagesOnly || override.origin != activeConnectionProvider) override,
          if (imagesOnly)
            activeConnectionProvider.overrideWithValue(
              AsyncData(HostConnection(client: _ImagesOnly(), isLocal: false)),
            ),
          eduBookshelfRepoProvider.overrideWithValue(repo ?? _InMemoryBookshelfRepo()),
          studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
        ],
      ),
    );
    await pumpFrames(tester, 8);
    return ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
  }

  Future<void> importFile(WidgetTester tester, ChatHarness harness, DraftAttachment file) async {
    harness.picker.files = [file];
    tester.widget<EduStudyDesk>(find.byType(EduStudyDesk)).onImportMaterial!();
    await pumpFrames(tester);
    await tester.tap(find.text('选择文件'));
    await pumpFrames(tester);
    await tester.tap(find.text('开始试做'));
    await pumpFrames(tester, 8);
  }

  testWidgets('desk refuses to open intake or send when the bookshelf is unreadable', (tester) async {
    final repo = _UnreadableBookshelfRepo();
    final harness = ChatHarness();
    final container = await mountChat(tester, harness, repo: repo);
    tester.widget<EduStudyDesk>(find.byType(EduStudyDesk)).onImportMaterial!();
    await pumpFrames(tester, 8);
    expect(find.text('书架暂时无法读取，请稍后重试'), findsOneWidget);
    expect(find.byType(EduMaterialIntakeSheet), findsNothing);
    expect(repo.saving, isFalse);
    expect(container.read(composeInboxProvider), isEmpty);
    expect(harness.sessions.creates, 0);
  });

  testWidgets('desk intake cannot revive after a host round trip on the same connection', (tester) async {
    final hold = Completer<void>();
    final repo = _InMemoryBookshelfRepo(holdSave: hold);
    final harness = ChatHarness();
    final container = await mountChat(tester, harness, repo: repo);
    final original = DraftAttachment.sniff('unsent.png', tinyPng);
    container.read(composeInboxProvider.notifier).push(ComposeRequest(text: '原草稿', attachments: [original]));
    await pumpFrames(tester);
    await importFile(tester, harness, DraftAttachment.sniff('question.png', tinyPng));
    expect(repo.saving, isTrue);
    final origin = container.read(activeHostProvider);
    final hosts = container.read(activeHostProvider.notifier);
    hosts.select(const HostRef.ssh('other'));
    hosts.select(origin);
    hold.complete();
    await pumpFrames(tester, 8);
    final draft = container.read(draftStoreProvider).drafts['new']!;
    expect(draft.text, '原草稿');
    expect(draft.attachments, [original]);
    expect(harness.sessions.creates, 0);
  });

  testWidgets('file picker refusal reports its reason instead of treating it as cancellation', (tester) async {
    final container = await mountChat(tester, ChatHarness(picker: _BudgetRefusal()));
    tester.widget<EduStudyDesk>(find.byType(EduStudyDesk)).onImportMaterial!();
    await pumpFrames(tester);
    await tester.tap(find.text('选择文件'));
    await pumpFrames(tester);
    expect(find.text(appL10n.stateAttachmentTotalLimit), findsOneWidget);
    expect(container.read(draftStoreProvider).drafts['new'], isNull);
    expect(container.read(composeInboxProvider), isEmpty);
  });

  const source = '1. 最大行星？\n参考答案：木星\n解析：气态巨行星\n2. 地球的卫星是？\n参考答案：月球';
  const csv = '"题目","答案","解析"\r\n"最大行星？","木星","气态,巨行星"\r\n"地球,又称""蓝星"",卫星是？",月球,太阴';
  for (final (name, material) in [('练习.csv', csv), ('练习.txt', source), ('粘贴题目', source)]) {
    testWidgets('desk sends only the first prompt from $name and keeps the source on the shelf', (tester) async {
      final harness = ChatHarness(created: 'sent');
      final container = await mountChat(tester, harness);
      if (name == '粘贴题目') {
        tester.widget<EduStudyDesk>(find.byType(EduStudyDesk)).onImportMaterial!();
        await pumpFrames(tester);
        await tester.tap(find.text('粘贴题目'));
        await pumpFrames(tester);
        await tester.enterText(find.byKey(const ValueKey('edu_intake_paste_field')), material);
        await pumpFrames(tester);
        await tester.tap(find.text('开始试做'));
        await pumpFrames(tester, 8);
      } else {
        await importFile(tester, harness, DraftAttachment.sniff(name, Uint8List.fromList(utf8.encode(material))));
      }
      final saved = container.read(eduBookshelfProvider).bookByName('高数')!.materials.single;
      expect(saved.pages.single.text, contains('木星'));
      final draft = container.read(draftStoreProvider).drafts['new']!;
      expect(draft.text, '/edu-practice ');
      final staged = draft.attachments.single;
      expect(staged.name, endsWith('.txt'));
      final text = utf8.decode(staged.bytes);
      expect(text, contains('最大行星？'));
      expect(text, contains('高数'));
      expect(text, contains(name));
      expect(text, isNot(matches(RegExp('木星|气态|巨行星|地球|蓝星|月球|太阴'))));
      await tester.tap(find.byIcon(AppIcons.send));
      await pumpFrames(tester);
      final sent = harness.controllers['sent']!;
      expect(sent.sent, ['/edu-practice']);
      expect(utf8.decode(sent.sentAttachments.single.single.bytes), text);
    });
  }

  testWidgets('an images-only host still admits an actual practice image with its skill', (tester) async {
    final harness = ChatHarness();
    final container = await mountChat(tester, harness, imagesOnly: true);
    await importFile(tester, harness, DraftAttachment.sniff('题图.png', tinyPng));
    final draft = container.read(draftStoreProvider).drafts['new']!;
    expect(draft.text, '/edu-practice ');
    expect(draft.attachments.single.bytes, same(tinyPng));
  });

  for (final entry in ['desk', 'inbox']) {
    for (final reason in ['full', 'budget', 'images only']) {
      testWidgets('$entry rejects skill and material together when $reason', (tester) async {
        final harness = ChatHarness();
        final container = await mountChat(tester, harness, imagesOnly: reason == 'images only');
        final previous = switch (reason) {
          'full' => [for (var i = 0; i < maxAttachments; i++) DraftAttachment.sniff('$i.png', tinyPng)],
          'budget' => [_LargeFile('a.pdf'), _LargeFile('b.pdf')],
          _ => [DraftAttachment.sniff('previous.png', tinyPng)],
        };
        final inbox = container.read(composeInboxProvider.notifier);
        inbox.push(ComposeRequest(text: '原有草稿', attachments: previous));
        await pumpFrames(tester);
        final original = container.read(draftStoreProvider).drafts['new']!;
        expect(original.attachments, previous);
        final file = DraftAttachment.sniff('新资料.txt', Uint8List.fromList(utf8.encode('1. 求极限？')));
        if (entry == 'desk') {
          await importFile(tester, harness, file);
        } else {
          inbox.push(ComposeRequest(skill: kEduPracticeSkillName, attachments: [file], note: '已载入新资料'));
          await pumpFrames(tester);
        }
        expect(container.read(draftStoreProvider).drafts['new'], same(original));
        expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '原有草稿');
        expect(find.textContaining('已载入'), findsNothing);
        expect(
          find.text(switch (reason) {
            'full' => appL10n.stateShareAttachmentLimit(maxAttachments),
            'budget' => appL10n.stateAttachmentTotalLimit,
            _ => appL10n.stateShareImagesOnly,
          }),
          findsOneWidget,
        );
        expect(harness.sessions.creates, 0);
      });
    }
  }

  testWidgets('a rejected grading image cannot insert the prompt even if the same image is in the tray', (
    tester,
  ) async {
    final container = await mountChat(tester, ChatHarness());
    final image = DraftAttachment.sniff('ink.png', tinyPng);
    final images = [image, for (var i = 1; i < maxAttachments; i++) DraftAttachment.sniff('$i.png', tinyPng)];
    container.read(composeInboxProvider.notifier).push(ComposeRequest(text: '原草稿', attachments: images));
    await pumpFrames(tester);
    container
        .read(composerInsertProvider.notifier)
        .request(ComposerInsert(sessionId: null, token: '检查步骤', attachment: image));
    await pumpFrames(tester);
    final draft = container.read(draftStoreProvider).drafts['new']!;
    expect(draft.text, '原草稿');
    expect(draft.attachments, images);
    expect(find.text(composerInsertedText), findsNothing);
  });

  test('practice keeps images and unreadable files on the recognition path, other modes keep originals', () {
    for (final (name, bytes, mode) in [
      ('笔记.png', tinyPng, EduIntakeMode.practiceMasked),
      ('扫描件.pdf', Uint8List.fromList(utf8.encode('%PDF-1.7')), EduIntakeMode.practiceMasked),
      ('原页.txt', Uint8List.fromList(utf8.encode('1. 求值？\n答案：42')), EduIntakeMode.quickReference),
      ('讲义.txt', Uint8List.fromList(utf8.encode('1. 求值？\n答案：42')), EduIntakeMode.whiteboardLecture),
    ]) {
      final result = EduIntakeResult(subject: '数学', sourceName: name, rawText: '', imageBytes: bytes, mode: mode);
      final analyzed = EduMaterialIntakePipeline.analyze(fileName: name, bytes: bytes);
      final upload = buildEduIntakeUploadPayload(result: result, analyzed: analyzed)!;
      expect(upload.name, name);
      expect(upload.bytes, same(bytes));
    }
  });

  testWidgets('createSubject fits above tablet keyboard with dark chalk-slate palette and status-bar clearance', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final theme = applyEduStudioTheme(buildDarkTheme(), variant: EduDeskTheme.classic);
    final classic = EduStudioPalette.resolve(Brightness.dark, EduDeskTheme.classic);
    expect(classic.card, isNot(theme.colorScheme.surfaceContainer));

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(1280, 800),
          padding: EdgeInsets.only(top: 28),
          viewPadding: EdgeInsets.only(top: 28, bottom: 20),
          viewInsets: EdgeInsets.only(bottom: 380),
        ),
        child: MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showEduMaterialIntakeSheet(
                  context,
                  intent: EduIntakeIntent.createSubject,
                  existingSubjects: const ['高数'],
                ),
                child: const Text('打开新建科目'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开新建科目'));
    await tester.pumpAndSettle();

    final sheetFinder = find.byType(EduMaterialIntakeSheet);
    expect(sheetFinder, findsOneWidget);
    final sheetRect = tester.getRect(sheetFinder);
    expect(sheetRect.top, greaterThanOrEqualTo(28));
    expect(sheetRect.bottom, lessThanOrEqualTo(800 - 380));

    final scrollRect = tester.getRect(find.descendant(of: sheetFinder, matching: find.byType(SingleChildScrollView)));
    expect(scrollRect.height, greaterThan(100));
    final fieldFinder = find.byKey(const ValueKey('edu_intake_custom_subject_field'));
    expect(fieldFinder.hitTestable(), findsOneWidget);
    expect(find.byKey(const ValueKey('edu_intake_create_subject_only')).hitTestable(), findsOneWidget);

    final sheetMaterial = tester.widget<Material>(
      find.descendant(of: sheetFinder, matching: find.byType(Material)).first,
    );
    expect(sheetMaterial.color, classic.canvas);
    // Input card uses EduStudioPalette.card rather than ColorScheme.surfaceContainer.
    expect(tester.widget<TextField>(fieldFinder).decoration!.fillColor, classic.card);
    expect(tester.takeException(), isNull);
  });

  testWidgets('importMaterial uses dark studio palette, showDragHandle: false, progressive disclosure, and no auto-popup on tab switch', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final theme = applyEduStudioTheme(buildDarkTheme());
    expect(EduStudioPalette.dark.surfaceContainer, isNot(theme.colorScheme.surfaceContainerHigh));

    var photoPickerCalls = 0;
    var filePickerCalls = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showEduMaterialIntakeSheet(
                context,
                onPickFile: () async {
                  filePickerCalls++;
                  return null;
                },
                onPickPhoto: () async {
                  photoPickerCalls++;
                  return null;
                },
              ),
              child: const Text('打开导入资料'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开导入资料'));
    await tester.pumpAndSettle();

    expect(tester.widget<BottomSheet>(find.byType(BottomSheet)).showDragHandle, isFalse);
    final sheetFinder = find.byType(EduMaterialIntakeSheet);
    final sheetMaterial = tester.widget<Material>(
      find.descendant(of: sheetFinder, matching: find.byType(Material)).first,
    );
    expect(sheetMaterial.color, EduStudioPalette.dark.canvas);
    // Input-mode well uses EduStudioPalette.surfaceContainer rather than ColorScheme.surfaceContainerHigh.
    final modeBarWell = tester
        .widgetList<Container>(find.ancestor(of: find.text('文件'), matching: find.byType(Container)))
        .firstWhere((c) => c.decoration is ShapeDecoration);
    expect((modeBarWell.decoration! as ShapeDecoration).color, EduStudioPalette.dark.surfaceContainer);

    // Progressive disclosure: preview, mastery tier, and launch buttons stay hidden before input.
    expect(find.byKey(const ValueKey('edu_mastery_tier_selector')), findsNothing);
    expect(find.byKey(const ValueKey('edu_intake_action_practice')), findsNothing);
    expect(find.byKey(const ValueKey('edu_intake_action_board')), findsNothing);
    expect(find.byKey(const ValueKey('edu_intake_action_source')), findsNothing);

    // Switching tabs must never auto-open a stacked picker modal.
    await tester.tap(find.text('图片'));
    await tester.pumpAndSettle();
    expect(photoPickerCalls, 0);
    expect(find.byKey(const ValueKey('edu_intake_pick_photo')), findsOneWidget);

    await tester.tap(find.text('文件'));
    await tester.pumpAndSettle();
    expect(filePickerCalls, 0);
    expect(find.byKey(const ValueKey('edu_intake_pick_file')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
