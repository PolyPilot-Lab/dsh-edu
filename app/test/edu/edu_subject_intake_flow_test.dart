// End-to-end verification that "新建科目" and "导入卷子/课件" share the exact same
// EduMaterialIntakeSheet Studio UI and hand off uploaded materials via the
// space-delimited `/dsh-edu ` skill badge + attachment rather than raw prompt text.

import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/compose_inbox.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/mention/mention_chip.dart';
import 'package:dsh_app/ui/chat/mention/mention_syntax.dart';
import 'package:dsh_app/ui/edu/edu_material_intake_sheet.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

class _InMemoryBookshelfRepo extends EduBookshelfRepository {
  EduBookshelfState _state = EduBookshelfState.empty;

  @override
  Future<EduBookshelfState> load() async => _state;

  @override
  Future<void> save(EduBookshelfState state) async {
    _state = state;
  }

  @override
  Future<void> clear() async {
    _state = EduBookshelfState.empty;
  }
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

void main() {
  setUpAll(loadTestFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('tapping 新科目 in EduBookshelfDrawerHost opens unified intake sheet and creates empty subject', (
    tester,
  ) async {
    final repo = _InMemoryBookshelfRepo();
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
            body: SizedBox(
              width: 320,
              child: EduBookshelfDrawerHost(
                onClose: () => closed = true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Tap the "新科目" button on the bookshelf drawer action bar.
    await tester.tap(find.byKey(const ValueKey('edu-drawer-add-subject')));
    await tester.pumpAndSettle();

    // Opens the unified EduMaterialIntakeSheet with upload entry (NOT plain text alert dialog).
    expect(find.byType(EduMaterialIntakeSheet), findsOneWidget);
    expect(find.text('选卷/课件 (PDF·PPTX·DOCX)'), findsOneWidget);
    expect(find.text('拍照/选图'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('edu_intake_custom_subject_field')), '离散数学');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu_intake_create_subject_only')));
    await tester.pumpAndSettle();

    // Subject is persisted on the bookshelf; composer inbox stays empty (no raw prompt sent).
    expect(container.read(eduBookshelfProvider).bookByName('离散数学'), isNotNull);
    expect(container.read(composeInboxProvider), isEmpty);
    expect(closed, isFalse);
  });

  testWidgets('uploading a file inside 新科目 queues /dsh-edu skill badge + attachment without raw prompt text', (
    tester,
  ) async {
    final repo = _InMemoryBookshelfRepo();
    final sampleTxt = Uint8List.fromList(utf8.encode('1. 求极限 lim(x->0) sin(x)/x。\n参考答案：1'));
    final fakeFile = DraftAttachment.sniff('高数真题.txt', sampleTxt);
    final container = ProviderContainer(
      overrides: [
        eduEditionProvider.overrideWithValue(true),
        eduBookshelfRepoProvider.overrideWithValue(repo),
        studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
        attachmentPickerProvider.overrideWithValue(_FakeAttachmentPicker(fileAttachment: fakeFile)),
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
            body: SizedBox(
              width: 320,
              child: EduBookshelfDrawerHost(
                onClose: () => closed = true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('edu-drawer-add-subject')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('edu_intake_custom_subject_field')), '高等数学');
    await tester.pumpAndSettle();

    // Pick file directly from the unified Create Subject sheet.
    await tester.tap(find.text('点击选择试卷或课件文件'));
    await tester.pumpAndSettle();
    expect(find.text('高数真题.txt'), findsOneWidget);

    await tester.tap(find.text('遮答案先试做'));
    await tester.pumpAndSettle();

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
    expect(closed, isTrue);
  });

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
    container.read(composeInboxProvider.notifier).push(
      ComposeRequest(
        skill: kEduPracticeSkillName,
        attachments: [file],
        note: '已载入「线性代数真题.txt」',
      ),
    );
    await pumpFrames(tester, 10);

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, '/edu-practice ');
    expect(field.controller!.selection, const TextSelection.collapsed(offset: '/edu-practice '.length));

    // Inline concrete skill badge renders in the composer, with attachment card present and zero raw prompt dump.
    expect(
      find.byWidgetPredicate((w) => w is MentionChip && w.kind == MentionKind.skill && w.label == kEduPracticeSkillName),
      findsOneWidget,
    );
    expect(find.text('线性代数真题.txt'), findsOneWidget);

    // Switching mode via another intake push replaces the empty mode badge cleanly instead of stacking two badges.
    container.read(composeInboxProvider.notifier).push(
      const ComposeRequest(skill: kEduBoardSkillName),
    );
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
}
