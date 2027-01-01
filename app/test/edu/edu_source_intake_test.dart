import 'dart:typed_data';

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/edu/edu_material_intake_sheet.dart';
import 'package:dsh_app/ui/edu/edu_source_viewer_sheet.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrapApp(Widget home, {ThemeData? theme}) => MaterialApp(
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  locale: const Locale('zh'),
  theme: theme ?? buildLightTheme(),
  home: home,
);

Future<void> _setViewport(WidgetTester tester, Size size) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sampleSnippet = EduSourceSnippet(
    fileName: '高等数学期末真题卷.pdf',
    pageLabel: 'P.14',
    pageText: '例 4.2 设函数 f(x) 在 [a, b] 上连续，在 (a, b) 内可导。\n'
        '拉格朗日中值定理指出，至少存在一点 ξ ∈ (a, b)，使得 f(b) - f(a) = f\'(ξ)(b - a)。\n'
        '思考：为何端点处只要求连续而不需要可导？请再复习拉格朗日中值定理的几何意义。',
    highlightQuery: '拉格朗日中值定理',
    maskedAnswer: '因为辅助函数构造只需在闭区间连续保证最值定理，在开区间可导保证费马引理成立。',
    subject: '高数',
  );

  group('EduSourceBadgeChip', () {
    testWidgets('renders P.14 讲义原页 and fires custom onTap', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Center(
              child: EduSourceBadgeChip(
                pageLabel: 'P.14',
                onTap: () => taps += 1,
              ),
            ),
          ),
        ),
      );

      expect(find.text('P.14 讲义原页'), findsOneWidget);
      await tester.tap(find.byType(EduSourceBadgeChip));
      await tester.pump();
      expect(taps, 1);
    });

    testWidgets('fromSnippet opens source viewer sheet and forwards callbacks', (tester) async {
      await _setViewport(tester, const Size(390, 844));
      var revealed = 0;
      EduSourceSnippet? sent;

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Center(
              child: EduSourceBadgeChip.fromSnippet(
                snippet: sampleSnippet,
                onRevealMaskedAnswer: () async {
                  revealed += 1;
                  return true;
                },
                onSendToBoard: (s) => sent = s,
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('P.14 讲义原页'));
      await tester.pumpAndSettle();

      expect(find.text('忠实原页 · 仅展示可读原文'), findsOneWidget);
      expect(find.text('高等数学期末真题卷.pdf · P.14'), findsOneWidget);

      await tester.tap(find.text('查看原卷参考答案（记为已看）'));
      await tester.pumpAndSettle();
      expect(revealed, 1);

      await tester.tap(find.text('送上白板细讲'));
      await tester.pumpAndSettle();
      expect(sent!.pageText, sampleSnippet.pageText);
      expect(sent!.maskedAnswer, isNull);
      expect(find.text('忠实原页 · 仅展示可读原文'), findsNothing);
    });
  });

  group('showEduSourceViewerSheet', () {
    testWidgets('highlights evidence spans, guards masked answer reveal, and sends to board', (tester) async {
      await _setViewport(tester, const Size(390, 844));
      var revealCount = 0;
      EduSourceSnippet? boardSnippet;

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showEduSourceViewerSheet(
                  context,
                  snippet: sampleSnippet,
                  onRevealMaskedAnswer: () async {
                    revealCount += 1;
                    return true;
                  },
                  onSendToBoard: (s) => boardSnippet = s,
                ),
                child: const Text('打开原页'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开原页'));
      await tester.pumpAndSettle();

      // Header badge, provenance, subject, and highlight count.
      expect(find.text('忠实原页 · 仅展示可读原文'), findsOneWidget);
      expect(find.text('高等数学期末真题卷.pdf · P.14'), findsOneWidget);
      expect(find.text('高数'), findsOneWidget);
      expect(find.text('已定位 2 处'), findsOneWidget);

      // Verify soft-amber highlighted spans inside SelectableText.
      final selectable = tester.widget<SelectableText>(find.byType(SelectableText).first);
      final rootSpan = selectable.textSpan!;
      final children = rootSpan.children!.whereType<TextSpan>().toList();
      final highlightedSpans = children.where((s) => s.style?.backgroundColor != null).toList();
      expect(highlightedSpans.length, 2);
      expect(highlightedSpans.every((s) => s.text == '拉格朗日中值定理'), isTrue);

      // Masked answer is NOT visible before user explicitly taps reveal.
      expect(find.textContaining('辅助函数构造'), findsNothing);
      expect(revealCount, 0);

      // Scroll to reveal CTA if needed and tap to trigger guardrail callback.
      await tester.ensureVisible(find.text('查看原卷参考答案（记为已看）'));
      await tester.tap(find.text('查看原卷参考答案（记为已看）'));
      await tester.pumpAndSettle();

      expect(revealCount, 1);
      expect(find.text('已记为已看'), findsOneWidget);
      expect(find.textContaining('辅助函数构造'), findsOneWidget);

      // Re-hiding and revealing again must not double-count the guardrail callback.
      await tester.ensureVisible(find.text('重新遮挡'));
      await tester.tap(find.text('重新遮挡'));
      await tester.pumpAndSettle();
      expect(find.textContaining('辅助函数构造'), findsNothing);

      await tester.ensureVisible(find.text('查看原卷参考答案（记为已看）'));
      await tester.tap(find.text('查看原卷参考答案（记为已看）'));
      await tester.pumpAndSettle();
      expect(revealCount, 1);

      // Send to board closes sheet and delivers snippet.
      await tester.tap(find.text('送上白板细讲'));
      await tester.pumpAndSettle();
      expect(boardSnippet!.pageText, sampleSnippet.pageText);
      expect(boardSnippet!.maskedAnswer, isNull);
      expect(find.text('忠实原页 · 仅展示可读原文'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders as slide-over drawer at 1024x768 with zero overflow and closes cleanly', (tester) async {
      await _setViewport(tester, const Size(1024, 768));
      EduSourceSnippet? sent;

      await tester.pumpWidget(
        _wrapApp(
          theme: buildDarkTheme(),
          Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showEduSourceViewerSheet(
                  context,
                  snippet: sampleSnippet,
                  onSendToBoard: (s) => sent = s,
                ),
                child: const Text('打开宽屏原页'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开宽屏原页'));
      await tester.pumpAndSettle();

      expect(find.text('忠实原页 · 仅展示可读原文'), findsOneWidget);
      final sheetRect = tester.getRect(find.byType(EduSourceViewerSheet));
      expect(sheetRect.right, closeTo(1024, 1));
      expect(sheetRect.width, lessThanOrEqualTo(541));
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.text('忠实原页 · 仅展示可读原文'), findsNothing);
      expect(sent, isNull);
    });

    testWidgets('handles regex metacharacters in highlightQuery and omits masked answer when null', (tester) async {
      await _setViewport(tester, const Size(390, 844));
      const formulaSnippet = EduSourceSnippet(
        fileName: '微积分讲义.pptx',
        pageLabel: 'P.7',
        pageText: '当 f(x) = x^2 时，导数为 2x；注意 f(x) = x^2 在原点处切线水平。',
        highlightQuery: 'f(x) = x^2',
      );

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showEduSourceViewerSheet(context, snippet: formulaSnippet),
                child: const Text('打开公式原页'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开公式原页'));
      await tester.pumpAndSettle();

      expect(find.text('微积分讲义.pptx · P.7'), findsOneWidget);
      expect(find.text('已定位 2 处'), findsOneWidget);
      expect(find.text('查看原卷参考答案（记为已看）'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('showEduMaterialIntakeSheet', () {
    testWidgets('paste text, preview update, pick subject, choose practiceMasked at 390x844 (zero overflow)', (
      tester,
    ) async {
      await _setViewport(tester, const Size(390, 844));
      EduIntakeResult? result;
      var analyzeCalls = 0;

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showEduMaterialIntakeSheet(
                    context,
                    existingSubjects: const ['高数', '概率论', '商法'],
                    onAnalyzePreview: (name, bytes, text) async {
                      analyzeCalls += 1;
                      return const EduIntakePreview(
                        pageCount: 2,
                        questionCount: 4,
                        firstQuestionStem: '设随机变量 X ~ N(0, 1)，求 P(|X| < 1.96)。',
                        warning: '检测到卷末附带参考答案，已自动遮挡。',
                      );
                    },
                  );
                },
                child: const Text('导入资料'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('导入资料'));
      await tester.pumpAndSettle();

      expect(find.text('卷子/课件'), findsOneWidget);
      expect(find.text('拍照/选图'), findsOneWidget);
      expect(find.text('粘贴题目'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Switch to paste tab and paste a question.
      await tester.tap(find.text('粘贴题目'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('edu_intake_paste_field')),
        '1. 设随机变量 X ~ N(0, 1)，求 P(|X| < 1.96)。\n参考答案：0.95',
      );
      await tester.pumpAndSettle();

      expect(analyzeCalls, greaterThanOrEqualTo(1));
      expect(find.text('共 2 页 · 识别 4 题'), findsOneWidget);
      expect(find.text('答案已自动遮挡'), findsOneWidget);
      expect(find.text('设随机变量 X ~ N(0, 1)，求 P(|X| < 1.96)。'), findsOneWidget);
      expect(find.text('检测到卷末附带参考答案，已自动遮挡。'), findsOneWidget);

      // Pick subject chip.
      await tester.ensureVisible(find.text('概率论'));
      await tester.tap(find.text('概率论'));
      await tester.pumpAndSettle();

      // Launch masked practice mode.
      await tester.tap(find.text('遮答案先试做'));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.subject, '概率论');
      expect(result!.sourceName, '粘贴题目');
      expect(result!.rawText, contains('P(|X| < 1.96)'));
      expect(result!.imageBytes, isNull);
      expect(result!.mode, EduIntakeMode.practiceMasked);
      expect(tester.takeException(), isNull);
    });

    testWidgets('file pick, custom subject, and whiteboardLecture mode at 1024x768 (zero overflow)', (tester) async {
      await _setViewport(tester, const Size(1024, 768));
      EduIntakeResult? result;
      final fakePdfBytes = Uint8List.fromList([0x25, 0x50, 0x44, 0x46, 0x2d, 0x31, 0x2e, 0x37]);

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showEduMaterialIntakeSheet(
                    context,
                    existingSubjects: const ['高数', '商法'],
                    onPickFile: () async => (name: '公司法案例讲义.pdf', bytes: fakePdfBytes),
                    onAnalyzePreview: (name, bytes, text) async => EduIntakePreview(
                      pageCount: 12,
                      questionCount: 3,
                      firstQuestionStem: '来自《$name》：甲公司股东抽逃出资的法律责任如何认定？',
                    ),
                  );
                },
                child: const Text('宽屏导入'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('宽屏导入'));
      await tester.pumpAndSettle();

      // Trigger file pick.
      await tester.tap(find.text('点击选择试卷或课件文件'));
      await tester.pumpAndSettle();

      expect(find.text('公司法案例讲义.pdf'), findsOneWidget);
      expect(find.text('共 12 页 · 识别 3 题'), findsOneWidget);
      expect(find.text('答案已自动遮挡'), findsOneWidget);
      expect(find.textContaining('甲公司股东抽逃出资'), findsOneWidget);

      // Add a brand-new custom subject.
      await tester.tap(find.text('新建学科'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('edu_intake_custom_subject_field')), '公司法');
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();

      // Launch whiteboard lecture mode.
      await tester.tap(find.text('直接上白板讲'));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.subject, '公司法');
      expect(result!.sourceName, '公司法案例讲义.pdf');
      expect(result!.imageBytes, fakePdfBytes);
      expect(result!.imageName, '公司法案例讲义.pdf');
      expect(result!.mode, EduIntakeMode.whiteboardLecture);
      expect(tester.takeException(), isNull);
    });

    testWidgets('photo pick with local fallback preview and quickReference mode', (tester) async {
      await _setViewport(tester, const Size(390, 844));
      EduIntakeResult? result;
      final mockPhotoBytes = Uint8List.fromList([1, 2, 3, 4, 5, 6]);

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showEduMaterialIntakeSheet(
                    context,
                    onPickPhoto: () async => (name: 'exam_q1.jpg', bytes: mockPhotoBytes),
                  );
                },
                child: const Text('拍题导入'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('拍题导入'));
      await tester.pumpAndSettle();

      // Tapping 拍照/选图 immediately triggers onPickPhoto when no photo is attached yet.
      await tester.tap(find.text('拍照/选图'));
      await tester.pumpAndSettle();

      expect(find.text('exam_q1.jpg'), findsOneWidget);
      expect(find.text('答案已自动遮挡'), findsOneWidget);

      await tester.tap(find.text('只查原页'));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.subject, '高数');
      expect(result!.sourceName, 'exam_q1.jpg');
      expect(result!.imageBytes, mockPhotoBytes);
      expect(result!.imageName, 'exam_q1.jpg');
      expect(result!.mode, EduIntakeMode.quickReference);
      expect(tester.takeException(), isNull);
    });

    testWidgets('local fallback masks reference answers in pasted text preview', (tester) async {
      await _setViewport(tester, const Size(390, 844));

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showEduMaterialIntakeSheet(context),
                child: const Text('打开默认解析'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开默认解析'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('粘贴题目'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('edu_intake_paste_field')),
        '1. 求极限 lim(x->0) (sin x)/x 的值。\n参考答案：极限为 1。\n2. 求 y = x^2 的导数。\n答案：2x',
      );
      await tester.pumpAndSettle();

      expect(find.text('共 1 页 · 识别 2 题'), findsOneWidget);
      expect(find.text('答案已自动遮挡'), findsOneWidget);
      // Question #1 preview shows the stem only, not the pasted reference answer.
      expect(find.text('1. 求极限 lim(x->0) (sin x)/x 的值。'), findsOneWidget);
      expect(find.text('参考答案：极限为 1。'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('disables launch actions when empty and stays overflow-free with dark theme and keyboard inset', (
      tester,
    ) async {
      await _setViewport(tester, const Size(390, 844));
      EduIntakeResult? result;

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(390, 844),
            viewInsets: EdgeInsets.only(bottom: 280),
          ),
          child: _wrapApp(
            theme: buildDarkTheme(),
            Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    result = await showEduMaterialIntakeSheet(context);
                  },
                  child: const Text('深色导入'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('深色导入'));
      await tester.pumpAndSettle();

      // Launch button should be disabled when no file/photo/text is provided.
      final practiceBtn = tester.widget<FilledButton>(
        find.ancestor(of: find.text('遮答案先试做'), matching: find.byType(FilledButton)),
      );
      expect(practiceBtn.onPressed, isNull);
      expect(result, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('createSubject intent uses the same Studio UI and creates empty subject without upload', (
      tester,
    ) async {
      await _setViewport(tester, const Size(390, 844));
      EduIntakeResult? result;

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showEduMaterialIntakeSheet(
                    context,
                    intent: EduIntakeIntent.createSubject,
                    existingSubjects: const ['高等数学', '商法'],
                  );
                },
                child: const Text('新建科目入口'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('新建科目入口'));
      await tester.pumpAndSettle();

      // Same unified upload tabs are immediately available on the Create Subject sheet.
      expect(find.text('新建科目'), findsOneWidget);
      expect(find.text('卷子/课件'), findsOneWidget);
      expect(find.text('拍照/选图'), findsOneWidget);
      expect(find.text('粘贴题目'), findsOneWidget);

      // Primary action is disabled until a subject name is entered.
      final disabledBtn = tester.widget<FilledButton>(find.byKey(const ValueKey('edu_intake_create_subject_only')));
      expect(disabledBtn.onPressed, isNull);

      // Existing subjects are filtered out of quick-pick suggestions; tapping an existing name shows calm notice.
      await tester.enterText(find.byKey(const ValueKey('edu_intake_custom_subject_field')), '高等数学');
      await tester.pumpAndSettle();
      expect(find.text('已在书架中，将归入该科目'), findsOneWidget);

      // Quick-pick a fresh subject chip and create without uploading material.
      await tester.tap(find.text('线性代数'));
      await tester.pumpAndSettle();
      expect(find.text('已在书架中，将归入该科目'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('edu_intake_create_subject_only')));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.subject, '线性代数');
      expect(result!.mode, EduIntakeMode.createSubjectOnly);
      expect(result!.hasMaterial, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('createSubject intent supports uploading a file and removing it back to empty subject creation', (
      tester,
    ) async {
      await _setViewport(tester, const Size(1024, 768));
      EduIntakeResult? result;
      final fakePdfBytes = Uint8List.fromList([0x25, 0x50, 0x44, 0x46, 0x2d, 0x31, 0x2e, 0x37]);

      await tester.pumpWidget(
        _wrapApp(
          theme: buildDarkTheme(),
          Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  result = await showEduMaterialIntakeSheet(
                    context,
                    intent: EduIntakeIntent.createSubject,
                    existingSubjects: const ['高数'],
                    onPickFile: () async => (name: '电磁学期末卷.pdf', bytes: fakePdfBytes),
                    onAnalyzePreview: (name, bytes, text) async => const EduIntakePreview(
                      pageCount: 6,
                      questionCount: 5,
                      firstQuestionStem: '一长直导线通有稳恒电流 I，求距导线 r 处的磁感应强度。',
                    ),
                  );
                },
                child: const Text('宽屏新建科目'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('宽屏新建科目'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('edu_intake_custom_subject_field')), '大学物理');
      await tester.pumpAndSettle();

      // Upload a file directly inside the Create Subject sheet.
      await tester.tap(find.text('点击选择试卷或课件文件'));
      await tester.pumpAndSettle();

      expect(find.text('电磁学期末卷.pdf'), findsOneWidget);
      expect(find.text('共 6 页 · 识别 5 题'), findsOneWidget);
      expect(find.text('遮答案先试做'), findsOneWidget);
      expect(find.text('直接上白板讲'), findsOneWidget);

      // Removing the uploaded file switches the action bar cleanly back to 创建科目.
      await tester.tap(find.text('移除'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu_intake_create_subject_only')), findsOneWidget);

      // Re-attach and launch whiteboard lecture.
      await tester.tap(find.text('点击选择试卷或课件文件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('直接上白板讲'));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.subject, '大学物理');
      expect(result!.sourceName, '电磁学期末卷.pdf');
      expect(result!.imageBytes, fakePdfBytes);
      expect(result!.mode, EduIntakeMode.whiteboardLecture);
      expect(result!.hasMaterial, isTrue);
      expect(tester.takeException(), isNull);
    });
  });
}
