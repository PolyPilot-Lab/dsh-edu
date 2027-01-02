import 'dart:typed_data';

import 'package:dsh_app/edu/edu_exam_splitter.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/edu_desk_theme.dart';
import 'package:dsh_app/ui/edu/edu_material_intake_sheet.dart';
import 'package:dsh_app/ui/edu/edu_source_viewer_sheet.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrapApp(Widget home, {ThemeData? theme}) => MaterialApp(
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  locale: const Locale('zh'),
  theme: theme ?? buildLightTheme(),
  home: home,
);

Future<void> _setViewport(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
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

      expect(tester.widget<BottomSheet>(find.byType(BottomSheet)).showDragHandle, isFalse);
      expect(find.text('忠实原页 · 仅展示可读原文'), findsNothing);
      expect(find.text(sampleSnippet.fileName), findsOneWidget);
      expect(find.text(sampleSnippet.pageLabel), findsOneWidget);

      await tester.tap(find.text('看参考答案'));
      await tester.pumpAndSettle();
      expect(revealed, 1);

      await tester.tap(find.text('白板讲解'));
      await tester.pumpAndSettle();
      expect(sent!.pageText, sampleSnippet.pageText);
      expect(sent!.maskedAnswer, isNull);
      expect(find.byType(EduSourceViewerSheet), findsNothing);
    });
  });

  group('showEduSourceViewerSheet', () {
    testWidgets('highlights evidence spans, guards masked answer reveal, and sends to board', (tester) async {
      await _setViewport(tester, const Size(390, 844));
      var revealCount = 0;
      EduSourceSnippet? boardSnippet;
      final theme = applyEduStudioTheme(buildLightTheme(), paper: EduPaper.blue);

      await tester.pumpWidget(
        _wrapApp(
          theme: theme,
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

      // Provenance, subject, and highlight count (engineering slogan & duplicate footer close removed).
      expect(find.text('忠实原页 · 仅展示可读原文'), findsNothing);
      expect(find.text(sampleSnippet.fileName), findsOneWidget);
      expect(find.text(sampleSnippet.pageLabel), findsOneWidget);
      expect(find.text('高数'), findsOneWidget);
      expect(find.text('已定位 2 处'), findsOneWidget);

      // The page highlight and reveal control should both follow the selected paper.
      final selectable = tester.widget<SelectableText>(find.byType(SelectableText).first);
      final rootSpan = selectable.textSpan!;
      final children = rootSpan.children!.whereType<TextSpan>().toList();
      final highlightedSpans = children.where((s) => s.style?.backgroundColor != null).toList();
      expect(highlightedSpans.length, 2);
      expect(highlightedSpans.every((s) => s.text == '拉格朗日中值定理'), isTrue);
      final scheme = theme.colorScheme;
      for (final span in highlightedSpans) {
        expect(span.style!.backgroundColor, scheme.primaryContainer);
        expect(span.style!.color, scheme.onPrimaryContainer);
      }
      final reveal = tester.widget<OutlinedButton>(find.byKey(const ValueKey('edu-source-reveal-answer')));
      expect(reveal.style!.foregroundColor!.resolve({}), scheme.onPrimaryContainer);
      expect(reveal.style!.backgroundColor!.resolve({}), scheme.primaryContainer);

      // Masked answer is NOT visible before user explicitly taps reveal.
      expect(find.textContaining('辅助函数构造'), findsNothing);
      expect(revealCount, 0);

      // Scroll to reveal CTA if needed and tap to trigger guardrail callback.
      await tester.ensureVisible(find.text('看参考答案'));
      await tester.tap(find.text('看参考答案'));
      await tester.pumpAndSettle();

      expect(revealCount, 1);
      expect(find.text('已记为已看'), findsOneWidget);
      expect(find.textContaining('辅助函数构造'), findsOneWidget);

      // Re-hiding and revealing again must not double-count the guardrail callback.
      await tester.ensureVisible(find.text('重新遮挡'));
      await tester.tap(find.text('重新遮挡'));
      await tester.pumpAndSettle();
      expect(find.textContaining('辅助函数构造'), findsNothing);

      await tester.ensureVisible(find.text('看参考答案'));
      await tester.tap(find.text('看参考答案'));
      await tester.pumpAndSettle();
      expect(revealCount, 1);

      // Send to board closes sheet and delivers snippet.
      await tester.tap(find.text('白板讲解'));
      await tester.pumpAndSettle();
      expect(boardSnippet!.pageText, sampleSnippet.pageText);
      expect(boardSnippet!.maskedAnswer, isNull);
      expect(find.byType(EduSourceViewerSheet), findsNothing);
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

      expect(find.byType(EduSourceViewerSheet), findsOneWidget);
      expect(find.text('忠实原页 · 仅展示可读原文'), findsNothing);
      final sheetRect = tester.getRect(find.byType(EduSourceViewerSheet));
      expect(sheetRect.right, closeTo(1024, 1));
      expect(sheetRect.width, lessThanOrEqualTo(541));
      expect(find.textContaining('受助'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(EduSourceViewerSheet), findsNothing);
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

      expect(find.text(formulaSnippet.fileName), findsOneWidget);
      expect(find.text(formulaSnippet.pageLabel), findsOneWidget);
      expect(find.text('已定位 2 处'), findsOneWidget);
      expect(find.text('看参考答案'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    const q1 = EduParsedQuestion(
      id: 'q-1',
      numberLabel: '1',
      stem: '求函数 f(x) = x^2 的导数。',
      maskedAnswer: '2x',
      sourceFile: '单题小测.pdf',
      pageLabel: 'P.1',
      topic: '高等数学',
      difficulty: 2,
      answerStatus: EduAnswerStatus.verified,
    );

    for (final width in [260.0, 320.0]) {
      testWidgets('long filename leaves the only page label readable at ${width}dp and 1.35x', (tester) async {
        await _setViewport(tester, Size(width, 700));
        tester.platformDispatcher.textScaleFactorTestValue = 1.35;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: EduSourceViewerSheet(
                snippet: const EduSourceSnippet(
                  fileName: '高等数学期末考试真题与模拟题汇编第一学期复习材料完整版.pdf',
                  pageLabel: 'P.1',
                  pageText: '求导',
                  subject: '高等数学',
                ),
                material: (questions: const [q1], recordView: (_) async => true),
                onDeleteMaterial: ({required onError, required onDeleted}) async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final page = find.textContaining(q1.pageLabel);
        expect(page, findsOneWidget);
        expect(tester.renderObject<RenderParagraph>(page).didExceedMaxLines, isFalse);
        expect(tester.getRect(page).right, lessThanOrEqualTo(tester.getRect(find.byTooltip('更多')).left));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('single-question phone sheet hugs content, uses dark chalk-slate palette, hides duplicate page label, and nests delete in overflow menu', (
      tester,
    ) async {
      await _setViewport(tester, const Size(390, 844));
      var deleteTriggered = 0;

      await tester.pumpWidget(
        _wrapApp(
          theme: applyEduStudioTheme(buildDarkTheme()),
          Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showEduSourceViewerSheet(
                  context,
                  snippet: const EduSourceSnippet(
                    fileName: '单题小测.pdf',
                    pageLabel: 'P.1',
                    pageText: '求函数 f(x) = x^2 的导数。',
                    subject: '高等数学',
                  ),
                  material: (questions: const [q1], recordView: (_) async => true),
                  onDeleteMaterial: ({required onError, required onDeleted}) async {
                    deleteTriggered += 1;
                  },
                ),
                child: const Text('打开单题原页'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开单题原页'));
      await tester.pumpAndSettle();

      expect(tester.widget<BottomSheet>(find.byType(BottomSheet)).showDragHandle, isFalse);
      final sheetRect = tester.getRect(find.byType(EduSourceViewerSheet));
      expect(sheetRect.height, lessThan(844 * 0.7));
      final sheetMaterial = tester.widget<Material>(
        find.descendant(of: find.byType(EduSourceViewerSheet), matching: find.byType(Material)).first,
      );
      expect(sheetMaterial.color, EduStudioPalette.dark.canvas);

      expect(find.text('单题小测.pdf'), findsOneWidget);
      expect(find.text('P.1'), findsOneWidget);
      expect(find.textContaining('已看').hitTestable(), findsOneWidget);
      expect(find.text('2x'), findsNothing);

      // Delete is tucked inside the overflow menu rather than exposed beside close.
      expect(find.byKey(const ValueKey('edu-source-viewer-more')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-source-viewer-delete')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('edu-source-viewer-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-source-viewer-delete')));
      await tester.pumpAndSettle();
      expect(deleteTriggered, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('multi-question structured PDF caps height, scrolls lazily to bottom question, and shows distinct page labels', (
      tester,
    ) async {
      await _setViewport(tester, const Size(390, 844));
      final viewedIds = <String>[];
      final questions = List<EduParsedQuestion>.generate(
        15,
        (i) => EduParsedQuestion(
          id: 'q-${i + 1}',
          numberLabel: '${i + 1}',
          stem: '第 ${i + 1} 题题干内容：请推导并化简表达式 E_${i + 1}(x)。',
          maskedAnswer: '答案_${i + 1}',
          sourceFile: '期末真题.pdf',
          pageLabel: 'P.${i + 1}',
          topic: '高等数学',
          difficulty: 2,
          answerStatus: EduAnswerStatus.verified,
        ),
      );

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showEduSourceViewerSheet(
                  context,
                  snippet: const EduSourceSnippet(
                    fileName: '期末真题.pdf',
                    pageLabel: 'P.1 – P.15',
                    pageText: '多题真题',
                    subject: '高等数学',
                  ),
                  material: (
                    questions: questions,
                    recordView: (q) async {
                      if (q != null) viewedIds.add(q.id);
                      return true;
                    },
                  ),
                ),
                child: const Text('打开多题原页'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开多题原页'));
      await tester.pumpAndSettle();

      final sheetRect = tester.getRect(find.byType(EduSourceViewerSheet));
      expect(sheetRect.height, lessThanOrEqualTo(844 * 0.88 + 1));
      expect(find.text('期末真题.pdf'), findsOneWidget);
      expect(find.text('P.1 – P.15'), findsOneWidget);
      expect(find.text('P.1'), findsOneWidget);

      final revealQ15 = find.text('查看第 15 题答案');
      await tester.scrollUntilVisible(
        revealQ15,
        240,
        scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('P.15'), findsOneWidget);
      expect(find.textContaining('答案_15'), findsNothing);

      await tester.tap(revealQ15);
      await tester.pumpAndSettle();
      expect(viewedIds, ['q-15']);
      expect(find.textContaining('答案_15'), findsOneWidget);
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

      expect(tester.widget<BottomSheet>(find.byType(BottomSheet)).showDragHandle, isFalse);
      expect(find.text('文件'), findsOneWidget);
      expect(find.text('图片'), findsOneWidget);
      expect(find.text('粘贴题目'), findsOneWidget);
      // Progressive disclosure: action buttons stay hidden until input is provided.
      expect(find.text('开始试做'), findsNothing);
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
      expect(find.text('共 2 页，识别 4 题'), findsOneWidget);
      expect(find.text('答案已自动遮挡'), findsOneWidget);
      expect(find.text('设随机变量 X ~ N(0, 1)，求 P(|X| < 1.96)。'), findsOneWidget);
      expect(find.text('检测到卷末附带参考答案，已自动遮挡。'), findsOneWidget);

      // Pick subject chip.
      await tester.ensureVisible(find.text('概率论'));
      await tester.tap(find.text('概率论'));
      await tester.pumpAndSettle();

      // Launch masked practice mode.
      await tester.tap(find.text('开始试做'));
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
      await tester.tap(find.text('选择文件'));
      await tester.pumpAndSettle();

      expect(find.text('公司法案例讲义.pdf'), findsOneWidget);
      expect(find.text('共 12 页，识别 3 题'), findsOneWidget);
      expect(find.text('答案已自动遮挡'), findsOneWidget);
      expect(find.textContaining('甲公司股东抽逃出资'), findsOneWidget);

      // Add a brand-new custom subject.
      await tester.tap(find.text('新建科目'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('edu_intake_custom_subject_field')), '公司法');
      await tester.tap(find.text('添加科目'));
      await tester.pumpAndSettle();

      // Launch whiteboard lecture mode.
      await tester.tap(find.text('白板讲解'));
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

      // Switching to 图片 shows the clean photo card without auto-popping a stacked modal.
      await tester.tap(find.text('图片'));
      await tester.pumpAndSettle();
      expect(find.text('exam_q1.jpg'), findsNothing);

      await tester.tap(find.text('拍照或选图'));
      await tester.pumpAndSettle();

      expect(find.text('exam_q1.jpg'), findsOneWidget);
      expect(find.text('答案已自动遮挡'), findsOneWidget);

      await tester.tap(find.text('查原页'));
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

      expect(find.text('共 1 页，识别 2 题'), findsOneWidget);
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

      // Launch actions stay hidden (progressive disclosure) when no input is provided.
      expect(find.text('开始试做'), findsNothing);
      expect(find.text('白板讲解'), findsNothing);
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

      // Create Subject starts compact without expanding upload tabs under the keyboard.
      expect(find.text('新建科目'), findsOneWidget);
      expect(find.byKey(const ValueKey('edu_intake_toggle_optional_upload')), findsOneWidget);
      expect(find.text('文件'), findsNothing);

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

      // Expand optional first-material upload and attach a file inside Create Subject.
      await tester.tap(find.byKey(const ValueKey('edu_intake_toggle_optional_upload')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('选择文件'));
      await tester.pumpAndSettle();

      expect(find.text('电磁学期末卷.pdf'), findsOneWidget);
      expect(find.text('共 6 页，识别 5 题'), findsOneWidget);
      expect(find.text('开始试做'), findsOneWidget);
      expect(find.text('白板讲解'), findsOneWidget);

      // Removing the uploaded file switches the action bar cleanly back to 创建科目.
      await tester.tap(find.text('移除'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu_intake_create_subject_only')), findsOneWidget);

      // Re-attach and launch whiteboard lecture.
      await tester.tap(find.text('选择文件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('白板讲解'));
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
