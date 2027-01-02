import 'dart:typed_data';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_layout.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/speech/call/edu_board_call.dart';
import 'package:dsh_app/speech/call/voice_call.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/speech/speech_audio.dart';
import 'package:dsh_app/speech/speech_out.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/board/edu_board_block.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_controllers.dart';
import 'package:dsh_app/ui/board/edu_board_labs.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_stroke_font.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_model.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_reply.dart';
import 'package:dsh_app/ui/chat/dsh_ui/dsh_ui_scope.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../speech/speech_fakes.dart';

const _sampleFenceJson = r'''
{
  "title": "定积分与向量综合",
  "subject": "高数",
  "reveal": "step",
  "columns": [
    {
      "id": "c1",
      "title": "导数切线",
      "steps": [
        {
          "id": "s1",
          "kind": "problem",
          "title": "求切线斜率",
          "body": "拖动切点观察 $f(x)=x^2$ 在 $x=1$ 处的斜率。",
          "formula": "f(x)=x^2",
          "say": "第一步看题目并拖动切点。",
          "lab": {"type": "tangent", "coefficient": 1, "power": 2, "at": 1}
        },
        {
          "id": "s2",
          "kind": "hint",
          "title": "求导提示",
          "body": "利用幂函数求导法则。",
          "formula": "f'(x)=2x",
          "say": "对 x 平方求导得到 2x。"
        }
      ]
    },
    {
      "id": "c2",
      "title": "向量平面",
      "steps": [
        {
          "id": "s3",
          "kind": "concept",
          "title": "拖动向量箭头",
          "body": "拖住箭头观察线性组合与面积缩放。",
          "lab": {
            "type": "vector_plane",
            "vectors": [
              {"name": "u", "x": 2, "y": 1},
              {"name": "v", "x": 0, "y": 2}
            ],
            "combo": [{"of": "u", "by": 1}, {"of": "v", "by": 1}],
            "matrix": [2, 0, 0, 1.5],
            "showUnitSquare": true
          }
        }
      ]
    }
  ]
}
''';

class _AssistWriter extends Fake implements StudyLedgerLocalWriter {
  final sessions = <String?>[];

  @override
  Future<StudyLedgerWriteResult> recordAssist({
    required String key,
    String? sessionId,
    String? source,
    String? sourceRef,
    String? boardId,
    String? note,
    String? mistake,
    DateTime? now,
  }) async {
    sessions.add(sessionId);
    return const StudyLedgerWriteResult(ok: true);
  }
}

Widget _wrap(Widget child, {_AssistWriter? writer}) => ProviderScope(
  overrides: [if (writer != null) studyLedgerWriterProvider.overrideWithValue(writer)],
  child: MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('zh'),
    theme: buildLightTheme(),
    home: child,
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('EduBoardModel & fence parsing', () {
    test('parses multi-column board, movable labs, and summarizes in dshUiPlainText', () {
      final doc = parseEduBoard(_sampleFenceJson);
      expect(doc, isNotNull);
      expect(doc!.title, '定积分与向量综合');
      expect(doc.columns, hasLength(2));
      expect(doc.steps, hasLength(3));
      expect(doc.labCount, 2);
      expect(doc.steps[0].lab, isA<EduLabTangent>());
      expect(doc.steps[1].kind.isAssistedReveal, isTrue);
      expect(doc.steps[2].lab, isA<EduLabVectorPlane>());
      expect((doc.steps[2].lab! as EduLabVectorPlane).determinant, closeTo(3.0, 1e-6));

      // Duplicate step ids across columns (common in LLM outputs) are disambiguated.
      final dup = parseEduBoard(
        '{"title":"重名测试","columns":[{"id":"c1","title":"一","steps":[{"id":"s1","title":"A","body":"a"}]},'
        '{"id":"c2","title":"二","steps":[{"id":"s1","title":"B","body":"b"}]}]}',
      );
      expect(dup, isNotNull);
      expect(dup!.steps.map((s) => s.id).toSet(), hasLength(2));

      final md = '下面给你白板：\n```dsh-board\n$_sampleFenceJson\n```\n看完了吗？';
      final extracted = extractLatestEduBoard([md]);
      expect(extracted?.title, doc.title);
      final plain = dshUiPlainText(md);
      expect(plain, contains('【无限白板】定积分与向量综合'));
      expect(plain, isNot(contains('"vector_plane"')));
    });

    test('computes exact integral & midpoint estimates accurately', () {
      const lab = EduLabIntegral(coefficient: 3, power: 2, lower: 0, upper: 2, initialDivisions: 8);
      expect(lab.exactIntegral(), closeTo(8.0, 1e-6));
      final est4 = lab.midpointEstimate(4);
      final est32 = lab.midpointEstimate(32);
      expect((est32 - 8.0).abs(), lessThan((est4 - 8.0).abs()));
    });
  });

  group('EduBoardLayout & Camera', () {
    test('auto-wraps tall columns to the right and keeps focal zoom invariant', () {
      final steps = List.filled(11, '{"body":"Step"}').join(',');
      final doc = parseEduBoard('{"columns":[{"steps":[$steps]},{"steps":[{"body":"Result"}]}]}')!;
      final partial = EduBoardLayout.compute(doc, visibleStepCount: 11);
      final layout = EduBoardLayout.compute(doc);
      expect(layout.steps[doc.steps[9].id]!.visualColumn, 0);
      expect(layout.steps[doc.steps[10].id]!.visualColumn, 1);
      expect(layout.steps[doc.steps[11].id]!.visualColumn, 2);
      expect(layout.columns[1].isContinuation, isTrue);
      expect(layout.columns.map((c) => c.left), [32, 460, 888]);
      expect(layout.steps[doc.steps[10].id]!.rect, partial.steps[doc.steps[10].id]!.rect);

      const cam = EduBoardCamera(x: 40, y: -20, zoom: 1.0);
      const focal = Offset(180, 260);
      final worldBefore = cam.screenToWorld(focal);
      final zoomed = cam.zoomAround(focal, 1.5);
      final worldAfter = zoomed.screenToWorld(focal);
      expect(worldAfter.dx, closeTo(worldBefore.dx, 1e-6));
      expect(worldAfter.dy, closeTo(worldBefore.dy, 1e-6));

      for (final z in [0.25, 0.5, 1.0, 2.0, 3.0]) {
        final grid = dotGridSpacing(z);
        expect(grid, inInclusiveRange(13.0, 35.0));
      }
    });
  });

  group('EduInkController & Lasso', () {
    test('supports pen drawing, swept eraser, undo/redo, pinch cancel, and persistence', () {
      final ink = EduInkController();
      expect(ink.begin(const Offset(10, 10), EduBoardTool.bluePen, 1.0), isTrue);
      expect(ink.move(const Offset(60, 10)), isTrue);
      expect(ink.end(), isTrue);
      expect(ink.strokes, hasLength(1));

      // Variable-width calligraphy outline builds closed polygon with entry/exit taper.
      final outline = buildTaperedStrokeOutline(
        const [Offset(0, 0), Offset(20, 0), Offset(40, 2), Offset(60, 0)],
        const [0.8, 1.1, 1.0, 0.7],
        4.0,
      );
      expect(outline.length, greaterThanOrEqualTo(8));

      // Legacy ink JSON without per-point pressures decodes cleanly.
      final legacy = EduInkController()..loadJson('[{"c":"blue","w":3,"p":[0,0,20,10,40,12]}]');
      expect(legacy.strokes, hasLength(1));
      expect(legacy.strokes.first.pressures, hasLength(3));

      // Straight-line ruler snap subdivides stroke cleanly with tapered pressures.
      final straight = EduInkController();
      expect(straight.begin(const Offset(0, 0), EduBoardTool.redPen, 1.0, straightLine: true), isTrue);
      expect(straight.move(const Offset(100, 0)), isTrue);
      expect(straight.end(), isTrue);
      expect(straight.strokes.single.points.length, greaterThanOrEqualTo(4));
      expect(straight.strokes.single.points.last.dx, closeTo(100, 0.2));

      // Arrow shape generates 2 tapered arrowhead wings and round-trips through JSON.
      final arrow = EduInkController();
      expect(arrow.begin(const Offset(0, 0), EduBoardTool.bluePen, 1.0, shape: EduStrokeShape.arrow), isTrue);
      expect(arrow.move(const Offset(120, 40)), isTrue);
      expect(arrow.end(), isTrue);
      expect(arrow.strokes.single.extras, hasLength(2));
      final arrowRestored = EduInkController()..loadJson(arrow.encodeJson());
      expect(arrowRestored.strokes.single.extras, hasLength(2));

      // Second-finger cancel discards tentative stroke without polluting undo stack.
      expect(ink.begin(const Offset(20, 40), EduBoardTool.redPen, 1.0), isTrue);
      expect(ink.cancel(), isTrue);
      expect(ink.strokes, hasLength(1));

      // Fast vertical eraser swipe crosses horizontal blue stroke and deletes it.
      expect(ink.begin(const Offset(35, -20), EduBoardTool.eraser, 1.0), isTrue);
      expect(ink.move(const Offset(35, 40)), isTrue);
      expect(ink.end(), isTrue);
      expect(ink.strokes, isEmpty);

      // Undo restores stroke, encode/decode round-trips cleanly.
      expect(ink.undo(), isTrue);
      expect(ink.strokes, hasLength(1));
      final encoded = ink.encodeJson();
      final restored = EduInkController()..loadJson(encoded);
      expect(restored.strokes, hasLength(1));
      expect(restored.strokes.first.kind, EduInkKind.blue);
    });

    test('hitTestLasso identifies circled cards by overlap area', () {
      const rects = {
        's1': Rect.fromLTWH(0, 0, 300, 200),
        's2': Rect.fromLTWH(400, 0, 300, 200),
      };
      final hits = hitTestLasso(
        const [Offset(40, 40), Offset(220, 40), Offset(220, 160), Offset(40, 160)],
        rects,
      );
      expect(hits, ['s1']);
    });
  });

  group('EduBoard widgets', () {
    testWidgets('EduBoardBlock opens fullscreen EduBoardPage, reveals steps, and quotes back', (tester) async {
      String? quoted;
      final writer = _AssistWriter();

      await tester.pumpWidget(
        _wrap(
          Scaffold(
            body: DshUiScope(
              sessionId: 'sess1',
              messageId: 'msg1',
              state: DshUiState.expired,
              onQuote: (text) => quoted = text,
              child: EduBoardBlock(source: _sampleFenceJson),
            ),
          ),
          writer: writer,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('定积分与向量综合'), findsOneWidget);
      expect(find.text('切线可动实验'), findsOneWidget);
      expect(find.text('向量与变换平面'), findsOneWidget);

      await tester.tap(find.text('定积分与向量综合'));
      await tester.pumpAndSettle();
      expect(tester.widget<EduBoardPage>(find.byType(EduBoardPage)).autoStartLecture, isFalse);

      // Progressive reveal: initially only step 1 is visible.
      expect(find.text('求切线斜率'), findsOneWidget);
      expect(find.text('求导提示'), findsNothing);
      expect(find.byType(TangentLabWidget), findsOneWidget);

      // Reveal step 2 (hint).
      await tester.tap(find.byKey(const ValueKey('edu-board-next')));
      await tester.pumpAndSettle();
      expect(find.text('求导提示'), findsOneWidget);

      // Clicking 追问 opens the quick-ask box; submitting without typing delivers
      // formatted excerpt via the onQuote fallback and pops standalone routes.
      await tester.tap(find.text('追问').first);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-followup-box')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-board-followup-submit')));
      await tester.pumpAndSettle();
      expect(quoted, isNotNull);
      expect(quoted, contains('白板第 1 步'));
      expect(writer.sessions, ['sess1']);
    });

    testWidgets('the narrow inline lecture button starts the standalone walkthrough', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_wrap(const Scaffold(body: EduBoardBlock(source: _sampleFenceJson))));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('edu-board-open')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final page = tester.widget<EduBoardPage>(find.byType(EduBoardPage));
      expect(page.embedded, isFalse);
      expect(page.autoStartLecture, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('zoom, split view and rotation keep ink aligned with the second column', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final doc = parseEduBoard('''
{"title":"Resize","reveal":"all","columns":[
  {"id":"first","steps":[{"id":"s1","body":"First"}]},
  {"id":"second","steps":[{"id":"s2","body":"Second"}]}
]}
''')!;
      final archive = EduBoardArchive(rootDir: () async => throw StateError('No platform storage'));
      await tester.pumpWidget(_wrap(EduBoardPage(doc: doc, archive: archive, onQuote: (_) {})));
      await tester.pumpAndSettle();
      EduBoardCanvas canvas() => tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
      final card = canvas().layout.steps['s2']!.rect;
      expect(canvas().layout.columnGap, EduBoardMetrics.columnGap);
      final ink = canvas().ink
        ..begin(card.topLeft + const Offset(40, 40), EduBoardTool.bluePen, 1)
        ..end();
      canvas().onInkChanged();
      await tester.pump();
      final beforeZoom = canvas().cameraListenable!.value.zoom;
      final left = await tester.startGesture(const Offset(580, 400));
      final right = await tester.startGesture(const Offset(700, 400));
      await tester.pump(const Duration(milliseconds: 24));
      await left.moveBy(const Offset(-40, 0));
      await right.moveBy(const Offset(40, 0));
      await tester.pump(const Duration(milliseconds: 24));
      await left.up();
      await right.up();
      await tester.pumpAndSettle();
      expect(canvas().cameraListenable!.value.zoom, greaterThan(beforeZoom));

      for (final size in const [Size(760, 800), Size(800, 1280), Size(1280, 800)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('tool-blue')));
        await tester.pumpAndSettle();
        final step = canvas().layout.steps['s2']!;
        expect(ink.strokes.single.points.single - step.rect.topLeft, const Offset(40, 40), reason: '$size');
      }
    });

    testWidgets('EduBoardPage sample board renders all three movable labs and tools', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      EduBoardStep? assisted;
      final doc = parseEduBoard(_sampleFenceJson)!;
      await tester.pumpWidget(
        _wrap(
          EduBoardPage(
            doc: doc,
            onQuote: (_) {},
            onAssistReveal: (step) => assisted = step,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Revealing a hint step triggers onAssistReveal once.
      await tester.tap(find.byKey(const ValueKey('edu-board-next')));
      await tester.pumpAndSettle();
      expect(assisted?.id, 's2');

      // Switch to blue pen, fit overview, and zoom.
      await tester.tap(find.byKey(const ValueKey('tool-blue')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('tool-fit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-return-live')), findsOneWidget);
    });

    testWidgets('eduSampleBoard mounts native labs and embedded dsh-ui v2 live plot cleanly', (tester) async {
      tester.view.physicalSize = const Size(1800, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(EduBoardPage(doc: eduSampleBoard(), onQuote: (_) {})));
      await tester.pumpAndSettle();

      // Starts progressively on step 1 without exposing later columns early.
      expect(find.byType(TangentLabWidget), findsOneWidget);
      expect(find.byType(IntegralLabWidget), findsNothing);
      expect(find.byType(VectorPlaneLabWidget), findsNothing);

      // Reveal all 4 columns and fit into view so all labs and embedded dsh-ui card materialize.
      await tester.tap(find.byKey(const ValueKey('edu-board-reveal-all')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tool-fit')));
      await tester.pumpAndSettle();

      expect(find.byType(TangentLabWidget), findsOneWidget);
      expect(find.byType(IntegralLabWidget), findsOneWidget);
      expect(find.byType(VectorPlaneLabWidget), findsOneWidget);
      expect(find.text('阻尼正弦波参数实验'), findsOneWidget);
      expect(find.textContaining('教程示例'), findsOneWidget);
    });

    testWidgets('dark mode defaults to chalkboard and light surfaces stay light-themed', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            locale: const Locale('zh'),
            theme: buildLightTheme(),
            darkTheme: buildDarkTheme(),
            themeMode: ThemeMode.dark,
            home: EduBoardPage(doc: eduSampleBoard(), onQuote: (_) {}),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Dark app defaults to chalkboard (dark board surface + dark theme + light text).
      expect(find.text('黑板'), findsOneWidget);
      final darkScaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(darkScaffold.backgroundColor, const Color(0xFF182822));
      final darkTheme = Theme.of(tester.element(find.byType(Scaffold).first));
      expect(darkTheme.brightness, Brightness.dark);
      expect(darkTheme.colorScheme.onSurface.computeLuminance(), greaterThan(0.7));

      // Cycling to whiteboard switches canvas & card Theme to light polarity (no white-on-white).
      await tester.tap(find.byKey(const ValueKey('edu-board-surface')));
      await tester.pumpAndSettle();
      expect(find.text('暖白板'), findsOneWidget);
      final lightScaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(lightScaffold.backgroundColor, const Color(0xFFFAF9F5));
      final boardTheme = Theme.of(tester.element(find.byType(Scaffold).first));
      expect(boardTheme.brightness, Brightness.light);
      expect(boardTheme.colorScheme.onSurface.computeLuminance(), lessThan(0.25));

      // Cycling to gridPaper keeps light polarity and crisp paper background.
      await tester.tap(find.byKey(const ValueKey('edu-board-surface')));
      await tester.pumpAndSettle();
      expect(find.text('方格纸'), findsOneWidget);
      final gridScaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(gridScaffold.backgroundColor, const Color(0xFFF6F9FC));
      final gridTheme = Theme.of(tester.element(find.byType(Scaffold).first));
      expect(gridTheme.brightness, Brightness.light);
      expect(gridTheme.colorScheme.onSurface.computeLuminance(), lessThan(0.25));
      expect(tester.takeException(), isNull);
    });

    testWidgets('dark theme paints paper card text dark and chalkboard card text light', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            locale: const Locale('zh'),
            theme: buildLightTheme(),
            darkTheme: buildDarkTheme(),
            themeMode: ThemeMode.dark,
            home: EduBoardPage(doc: eduSampleBoard(), onQuote: (_) {}),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final title = find.descendant(
        of: find.byType(EduBoardCard),
        matching: find.text('拖动切点，观察切线变化'),
      );
      double titleLuminance() =>
          tester.widget<Text>(title).style!.color!.computeLuminance();

      // Dark app starts on the chalkboard: light chalk ink on the dark surface.
      expect(titleLuminance(), greaterThan(0.7));

      // Warm whiteboard switches the card to dark ink on light paper.
      await tester.tap(find.byKey(const ValueKey('edu-board-surface')));
      await tester.pumpAndSettle();
      expect(find.text('暖白板'), findsOneWidget);
      expect(titleLuminance(), lessThan(0.25));

      // Grid paper keeps dark ink.
      await tester.tap(find.byKey(const ValueKey('edu-board-surface')));
      await tester.pumpAndSettle();
      expect(find.text('方格纸'), findsOneWidget);
      expect(titleLuminance(), lessThan(0.25));
      expect(tester.takeException(), isNull);
    });

    testWidgets('step focus starts column headers below the status bar and floating top chrome', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      tester.view.padding = const FakeViewPadding(top: 48);
      tester.view.viewPadding = const FakeViewPadding(top: 48);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            locale: const Locale('zh'),
            theme: buildLightTheme(),
            home: EduBoardPage(doc: eduSampleBoard(), onQuote: (_) {}),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The top chrome's bottom edge must clear the first column header cleanly.
      final chromeBottom = tester.getBottomLeft(find.byKey(const ValueKey('edu-board-top-chrome'))).dy;
      final header = find.descendant(
        of: find.byType(EduBoardCanvas),
        matching: find.text('1. 导数与切线斜率'),
      );
      expect(header, findsOneWidget);
      expect(tester.getTopLeft(header).dy, greaterThanOrEqualTo(chromeBottom));
      expect(tester.takeException(), isNull);
    });

    testWidgets('minimalist chrome mounts pen case on the right by default, removes clutter, and routes secondary utilities to overflow menu', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(EduBoardPage(doc: eduSampleBoard(), onQuote: (_) {})));
      await tester.pumpAndSettle();

      // 1. Floating pen case is mounted on the RIGHT edge by default without any mode toggle.
      final penCase = find.byKey(const ValueKey('edu-board-side-pencase'));
      expect(penCase, findsOneWidget);
      final rightEdge = tester.getTopLeft(penCase).dx;
      expect(rightEdge, greaterThan(1180.0));

      // 2. Removed clutter (handwrite toggle, chapter strip, minimap, zoom stepper, idle speed/speak) is gone.
      expect(find.byKey(const ValueKey('edu-board-tablet-handwrite')), findsNothing);
      expect(find.byKey(const ValueKey('edu-board-chapters')), findsNothing);
      expect(find.byKey(const ValueKey('tool-zoom-in')), findsNothing);
      expect(find.byKey(const ValueKey('tool-zoom-out')), findsNothing);
      expect(find.byKey(const ValueKey('edu-board-speak')), findsNothing);
      expect(find.byKey(const ValueKey('edu-board-playback-speed')), findsNothing);
      expect(find.byKey(const ValueKey('edu-board-advance-mode')), findsNothing);

      // 3. Flipping side-dock-flip moves pen case to the left edge and back to the right edge.
      await tester.tap(find.byKey(const ValueKey('side-dock-flip')));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(penCase).dx, lessThan(24.0));
      await tester.tap(find.byKey(const ValueKey('side-dock-flip')));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(penCase).dx, greaterThan(1180.0));

      // 4. Picking a pen swaps the bottom capsule into the compact contextual ink bar; 完成 restores playback capsule.
      await tester.tap(find.byKey(const ValueKey('tool-blue')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-tool-hint')), findsOneWidget);
      expect(find.byKey(const ValueKey('tool-stylus-only')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tool-finish-ink')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-tool-hint')), findsNothing);
      expect(find.byKey(const ValueKey('edu-board-autoplay')), findsOneWidget);

      // 5. Overflow menu exposes export, replay, pacing, and playback speed cleanly.
      final container = ProviderScope.containerOf(tester.element(find.byType(EduBoardPage)), listen: false);
      await tester.tap(find.byKey(const ValueKey('edu-board-more')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-export')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-board-replay')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-board-advance-mode')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-board-playback-speed')), findsOneWidget);
      expect(find.text('语速：1.0×'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-board-playback-speed')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(container.read(readAloudProvider).playbackRate, closeTo(1.25, 1e-6));
      expect(find.text('语速 1.25×'), findsOneWidget);

      // Reopen menu to verify updated speed label, and confirm non-preset rates step forward monotonically.
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-board-more')));
      await tester.pumpAndSettle();
      expect(find.text('语速：1.25×'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      container.read(readAloudProvider.notifier).setPlaybackRate(1.1);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-board-more')));
      await tester.pumpAndSettle();
      expect(find.text('语速：1.1×'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-board-playback-speed')));
      await tester.pumpAndSettle();
      expect(container.read(readAloudProvider).playbackRate, closeTo(1.25, 1e-6));
      expect(tester.takeException(), isNull);
    });

    testWidgets('overview viewport resize updates camera immediately in one frame without starting a glide', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(EduBoardPage(doc: eduSampleBoard(), onQuote: (_) {})));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('tool-fit')));
      await tester.pumpAndSettle();

      final canvas = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
      final beforeResize = canvas.cameraListenable!.value;

      tester.view.physicalSize = const Size(900, 620);
      await tester.pump();
      await tester.pump();
      final afterResize = canvas.cameraListenable!.value;
      expect(
        (afterResize.zoom - beforeResize.zoom).abs() > 1e-4 ||
            (afterResize.x - beforeResize.x).abs() > 1e-4 ||
            (afterResize.y - beforeResize.y).abs() > 1e-4,
        isTrue,
        reason: 'resizing viewport in overview mode should immediately update the camera',
      );

      await tester.pump(const Duration(milliseconds: 250));
      final later = canvas.cameraListenable!.value;
      expect(later.zoom, closeTo(afterResize.zoom, 1e-6));
      expect(later.x, closeTo(afterResize.x, 1e-6));
      expect(later.y, closeTo(afterResize.y, 1e-6));
    });

    testWidgets('embedded EduBoardPage calls onClose and onQuote without popping, and switches docs on update', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1024, 818);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var closes = 0;
      String? quoted;
      final docA = parseEduBoard(_sampleFenceJson)!;
      final docB = eduSampleBoard(id: 'edu-sample-b');
      final currentDoc = ValueNotifier<EduBoardDoc>(docA);
      addTearDown(currentDoc.dispose);

      await tester.pumpWidget(
        _wrap(
          ValueListenableBuilder<EduBoardDoc>(
            valueListenable: currentDoc,
            builder: (_, doc, _) => EduBoardPage(
              doc: doc,
              embedded: true,
              onClose: () => closes++,
              onQuote: (text) => quoted = text,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Quick-ask fallback via onQuote does not pop the embedded route.
      await tester.tap(find.text('追问').first);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-followup-box')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-board-followup-submit')));
      await tester.pumpAndSettle();
      expect(quoted, contains('白板第 1 步'));
      expect(find.byType(EduBoardPage), findsOneWidget);

      // Embedded close button uses 收起白板 tooltip and invokes onClose without popping.
      final closeFinder = find.byKey(const ValueKey('edu-board-close'));
      expect(closeFinder, findsOneWidget);
      expect(find.byTooltip('收起白板'), findsOneWidget);
      await tester.tap(closeFinder);
      await tester.pumpAndSettle();
      expect(closes, 1);
      expect(find.byType(EduBoardPage), findsOneWidget);

      // Updating doc switches the embedded board cleanly without losing the page.
      currentDoc.value = docB;
      await tester.pumpAndSettle();
      expect(find.textContaining('教程示例'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('progressive writing, 重播板书, 开始讲解, and synthetic fallback cues settle cleanly under pumpAndSettle', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // A board with NO explicit cues on either step: step 1 has a formula (auto laser + circle),
      // step 2 has no formula (auto laser + underline).
      final noCueDoc = parseEduBoard(r'''
{
  "id": "no-cue-doc",
  "title": "无显式批注的AI白板",
  "subject": "代数",
  "reveal": "step",
  "columns": [
    {
      "id": "c1",
      "title": "核心步骤",
      "steps": [
        {
          "id": "n1",
          "kind": "concept",
          "title": "写出求根公式",
          "body": "先写出判别式与求根公式。",
          "formula": "\\Delta = b^2 - 4ac",
          "say": "先写出判别式。"
        },
        {
          "id": "n2",
          "kind": "check",
          "title": "代入检验",
          "body": "把结果代回原方程检验是否满足题意。",
          "say": "最后把根代回原方程检验。"
        }
      ]
    }
  ]
}
''')!;

      final reportedSurfaces = <EduBoardSurface>[];
      await tester.pumpWidget(
        _wrap(
          EduBoardPage(
            doc: noCueDoc,
            initialSurface: EduBoardSurface.chalkboard,
            onSurfaceChanged: reportedSurfaces.add,
            onQuote: (_) {},
          ),
        ),
      );
      // Let post-frame callback start writing animation, then inspect mid-write progress.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      final writingCard = tester.widget<EduBoardCard>(find.byType(EduBoardCard).first);
      expect(writingCard.writingActive, isTrue);
      expect(writingCard.writeProgress, greaterThan(0.0));
      expect(writingCard.writeProgress, lessThan(1.0));
      expect(reportedSurfaces, contains(EduBoardSurface.chalkboard));

      // All finite writing + laser + synthetic circle animations settle cleanly.
      await tester.pumpAndSettle();
      final settledCard = tester.widget<EduBoardCard>(find.byType(EduBoardCard).first);
      expect(settledCard.writingActive, isFalse);
      expect(settledCard.writeProgress, closeTo(1.0, 1e-6));
      // Synthetic fallback red circle cue remains visible and clearable.
      expect(find.byKey(const ValueKey('edu-board-clear-cues')), findsOneWidget);

      // Clear cues, then tap 重播当前步 in overflow menu to replay progressive writing + synthetic cues.
      await tester.tap(find.byKey(const ValueKey('edu-board-clear-cues')));
      await tester.pump();
      expect(find.byKey(const ValueKey('edu-board-clear-cues')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('edu-board-more')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-replay')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-board-replay')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      expect(tester.widget<EduBoardCard>(find.byType(EduBoardCard).first).writingActive, isTrue);
      await tester.pumpAndSettle();
      expect(tester.widget<EduBoardCard>(find.byType(EduBoardCard).first).writeProgress, closeTo(1.0, 1e-6));
      expect(find.byKey(const ValueKey('edu-board-clear-cues')), findsOneWidget);

      // Tap 开始讲解 (edu-board-autoplay): starts lecture, advances to step 2 (kind=check stops autoplay cleanly),
      // synthesizes fallback underline cue on the non-formula step, and settles cleanly!
      expect(find.byKey(const ValueKey('edu-board-autoplay')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('暂停讲解'), findsOneWidget);
      await tester.pumpAndSettle();

      // Step 2 auto-revealed and autoplay stopped at the check step so no timers linger.
      expect(find.text('代入检验'), findsOneWidget);
      expect(find.text('开始讲解'), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-board-clear-cues')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('distant column controls stay 100% hit-testable on a 390px phone viewport', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(EduBoardPage(doc: eduSampleBoard(), onQuote: (_) {})));
      await tester.pumpAndSettle(const Duration(milliseconds: 400));

      // Step forward to column 4 (world x > 1300dp, well beyond 390px phone width).
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byKey(const ValueKey('edu-board-next')));
        await tester.pumpAndSettle(const Duration(milliseconds: 300));
      }

      expect(find.text('阻尼正弦波参数实验'), findsOneWidget);
      // Dragging the live slider inside column 4 must hit-test cleanly without warning or exception.
      await tester.drag(find.byType(Slider).last, const Offset(48, 0));
      await tester.pumpAndSettle(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull);
    });
  });

  group('Dynamic teacher cues & EduBoardCallConversation', () {
    const liveDeepSeekReply = '''
好问题，这正是幂函数求导的核心。看 \$x^2\$，指数是 2，求导时把指数“搬”到前面当系数，指数本身减 1，所以 \$(x^2)' = 2x\$。

```dsh-board-cue
[{"kind":"circle","stepId":"s2","target":"formula","note":"指数2降到前面"},{"kind":"arrow","stepId":"s2","target":"formula","note":"指数再减1"}]
```
''';

    test('extractEduBoardCues & stripEduBoardCueFences parse live DeepSeek reply and hide streaming JSON', () {
      final cues = extractEduBoardCues(liveDeepSeekReply);
      expect(cues, hasLength(2));
      expect(cues[0].kind, EduCueKind.circle);
      expect(cues[0].stepId, 's2');
      expect(cues[0].target, EduCueTarget.formula);
      expect(cues[0].note, '指数2降到前面');
      expect(cues[1].kind, EduCueKind.arrow);
      expect(cues[1].note, '指数再减1');

      // Smart alias resolution: "s2" resolves cleanly even on boards whose 2nd step has a custom id.
      final sample = eduSampleBoard();
      expect(cues[0].resolveStep(sample)?.order, 1);

      final spoken = stripEduBoardCueFences(liveDeepSeekReply);
      expect(spoken, contains('幂函数求导的核心'));
      expect(spoken, isNot(contains('dsh-board-cue')));
      expect(spoken, isNot(contains('stepId')));

      // Incomplete streaming fence must also be stripped before TTS sees it.
      const streamingHalf = '看这里第一步。\n```dsh-board-cue\n[{"kind":"circle","step';
      expect(stripEduBoardCueFences(streamingHalf), '看这里第一步。');

      // dshUiPlainText strips dsh-board-cue from chat copy/export cleanly.
      final plain = dshUiPlainText(liveDeepSeekReply);
      expect(plain, contains('幂函数求导的核心'));
      expect(plain, isNot(contains('dsh-board-cue')));
      expect(plain, isNot(contains('stepId')));
    });

    test('nearestStepIdForPoint and buildBoardVoiceContext describe active step and red-pen stroke', () {
      final doc = parseEduBoard(_sampleFenceJson)!;
      final rects = {
        's1': const Rect.fromLTWH(0, 0, 360, 260),
        's2': const Rect.fromLTWH(0, 280, 360, 220),
      };
      final stroke = EduInkStroke(
        kind: EduInkKind.red,
        width: 3.0,
        points: const [Offset(80, 330), Offset(140, 350)],
        pressures: const [0.8, 0.9],
      );
      expect(nearestStepIdForPoint(stroke.bounds.center, rects), 's2');

      final ctx = buildBoardVoiceContext(
        doc: doc,
        activeIndex: 0,
        revealedCount: 2,
        strokes: [stroke],
        cardRects: rects,
      );
      expect(ctx, contains('[白板实时上下文]'));
      expect(ctx, contains('红笔'));
      expect(ctx, contains('第2步(s2)'));
      expect(ctx, contains('dsh-board-cue'));

      // Gesture classification: closed loop in formula zone -> 公式区画圈标记了
      final loopStroke = EduInkStroke(
        kind: EduInkKind.red,
        width: 3.0,
        points: const [
          Offset(60, 310),
          Offset(120, 305),
          Offset(160, 325),
          Offset(145, 355),
          Offset(90, 358),
          Offset(58, 335),
          Offset(62, 312),
        ],
      );
      expect(describeInkGesture(loopStroke, rects['s2']!), '公式区画圈标记了');

      // Spoken-math TTS sanitizer strips all LaTeX delimiters/commands into Chinese speech.
      final tts = cleanSpokenMathForTts(
        r"看 $\int_0^2 3x^2 dx = x^3|_0^2 = 8$，再算 $\frac{a}{b}$ 和 $f'(x)$ 与 \begin{pmatrix}1&0\\0&1\end{pmatrix}。",
      );
      expect(tts, contains('从0到2积分'));
      expect(tts, contains('x的平方'));
      expect(tts, contains('x的三次方'));
      expect(tts, contains('a除以b'));
      expect(tts, contains('f撇x'));
      expect(tts, contains('矩阵'));
      expect(tts, isNot(contains(r'$')));
      expect(tts, isNot(contains(r'\')));
      expect(tts, isNot(contains('^')));
    });

    test('EduBoardCallConversation injects context, streams cues once, and strips JSON from TTS', () async {
      final inner = FakeConversation();
      final receivedCues = <EduBoardCue>[];
      String? updatedBoard;
      final wrapped = EduBoardCallConversation(
        inner: inner,
        contextBuilder: () => '[白板实时上下文] 当前聚焦第2步(s2)',
        onCues: receivedCues.addAll,
        onBoardUpdated: (raw) => updatedBoard = raw,
      );
      addTearDown(wrapped.dispose);

      final replies = <CallReply>[];
      final sub = wrapped.replies.listen(replies.add);
      addTearDown(sub.cancel);

      expect(await wrapped.send('为什么系数变成2？'), isTrue);
      expect(inner.sent.single, contains('[白板实时上下文] 当前聚焦第2步(s2)'));
      expect(inner.sent.single, contains('为什么系数变成2？'));

      // Partial streaming chunk with unclosed fence -> TTS sees only prose, no cues yet.
      inner.reply('先看幂函数的指数。\n```dsh-board-cue\n[{"kind":"circle"');
      await Future<void>.delayed(Duration.zero);
      expect(receivedCues, isEmpty);
      expect(replies.last.text, '先看幂函数的指数。');

      // Fence closes -> cues fire once and TTS stays pure prose.
      inner.reply(liveDeepSeekReply, done: true);
      await Future<void>.delayed(Duration.zero);
      expect(receivedCues, hasLength(2));
      expect(receivedCues.first.kind, EduCueKind.circle);
      expect(replies.last.text, isNot(contains('dsh-board-cue')));
      expect(replies.last.done, isTrue);
      expect(updatedBoard, isNull);
    });
  });

  group('Tablet Handwriting Mode, Laser & Full-Duplex Voice Dock', () {
    testWidgets('EduBoardCueChip renders compact summary pill instead of raw JSON', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const EduBoardCueChip(
            source: '[{"kind":"circle","stepId":"s2","note":"指数2降到前面"},{"kind":"arrow","stepId":"s2","note":"指数再减1"}]',
          ),
        ),
      );
      expect(find.byKey(const ValueKey('edu-board-cue-chip')), findsOneWidget);
      expect(find.textContaining('白板批注'), findsOneWidget);
      expect(find.textContaining('圈出 · 指点'), findsOneWidget);
      expect(find.textContaining('指数2降到前面'), findsNothing);
      expect(find.textContaining('指数再减1'), findsNothing);
    });

    testWidgets('Tablet Handwriting Mode mounts side pen case, supports stylus hover/laser & preserves live full-duplex call', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1180, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final fakeConv = FakeConversation();
      final fakeAudio = FakeAudio();
      final fakeCloud = FakeCloud('老师我刚圈的第2步求导为什么指数掉前面了？');
      final outs = <FakeOut>[];
      final doc = parseEduBoard(_sampleFenceJson)!;

      await tester.pumpWidget(
        _wrap(
          EduBoardPage(
            doc: doc,
            onQuote: (_) {},
            callConversationFactory: () => fakeConv,
            voiceControllerFactory: (wrapped) => VoiceCallController(
              audio: fakeAudio,
              conversation: wrapped,
              recognizer: () async => fakeCloud,
              voice: () {
                final out = FakeOut();
                outs.add(out);
                return out;
              },
              choices: () async => (bargeIn: true, speaker: true, spokenHint: null, pause: CallPause.quick),
              keepInBackground: () async => false,
              cutNote: (heard) => '（打断：$heard）',
              thinkingCue: () async {},
              confirmAfter: const Duration(milliseconds: 40),
              cueAfter: const Duration(milliseconds: 30),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Start embedded full-duplex voice lecturing on the whiteboard.
      expect(find.byKey(const ValueKey('edu-board-voice-call')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-board-voice-call')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-voice-live')), findsOneWidget);
      expect(find.textContaining('全双工聆听'), findsOneWidget);

      // 2. Side pen case is ALREADY mounted on the RIGHT edge by default while voice call is LIVE.
      // Flipping right <-> left & cycling surface must NOT hang up or reset the live call!
      expect(find.byKey(const ValueKey('edu-board-side-pencase')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-board-voice-live')), findsOneWidget);

      final rightBefore = tester.getTopLeft(find.byKey(const ValueKey('edu-board-side-pencase'))).dx;
      expect(rightBefore, greaterThan(1080.0));
      await tester.tap(find.byKey(const ValueKey('side-dock-flip')));
      await tester.pumpAndSettle();
      final leftAfter = tester.getTopLeft(find.byKey(const ValueKey('edu-board-side-pencase'))).dx;
      expect(leftAfter, lessThan(rightBefore - 500));
      await tester.tap(find.byKey(const ValueKey('side-dock-flip')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-board-surface')));
      await tester.pumpAndSettle();

      // Step forward via compact bottom capsule while call stays live.
      await tester.tap(find.byKey(const ValueKey('edu-board-next')));
      await tester.pumpAndSettle();
      expect(find.text('求导提示'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-board-prev')));
      await tester.pumpAndSettle();

      // 3. Test resting palm + simultaneous Apple Pencil stroke (hardware-grade palm rejection),
      // plus fading laser pointer & hover cursor from the left pen case.
      await tester.tap(find.byKey(const ValueKey('tool-blue')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('tool-stylus-only')));
      await tester.pump();
      final palm = await tester.createGesture(kind: PointerDeviceKind.touch);
      await palm.down(const Offset(900, 620));
      final pencil = await tester.createGesture(kind: PointerDeviceKind.stylus);
      await pencil.down(const Offset(480, 320));
      await pencil.moveTo(const Offset(560, 335));
      await palm.moveTo(const Offset(915, 628)); // resting palm drifts while pencil writes
      await pencil.up(); // pencil lifts while palm STILL rests -> stroke commits cleanly!
      await tester.pump();
      // Undo + Redo must both work on the committed stroke while palm was resting!
      await tester.tap(find.byKey(const ValueKey('tool-undo')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('tool-redo')));
      await tester.pump();
      await palm.up();
      await pencil.removePointer();

      await tester.tap(find.byKey(const ValueKey('tool-laser')));
      await tester.pump();
      final stylusHover = await tester.createGesture(kind: PointerDeviceKind.stylus);
      await stylusHover.addPointer(location: const Offset(420, 320));
      await stylusHover.moveTo(const Offset(520, 340));
      await tester.pump(const Duration(milliseconds: 32));
      await stylusHover.down(const Offset(520, 340));
      await stylusHover.moveTo(const Offset(660, 380));
      await stylusHover.up();
      await tester.pump(const Duration(milliseconds: 120));
      await stylusHover.removePointer();

      // 4. Simulate student spoken barge-in -> context injected -> teacher streams spoken prose + dynamic cues!
      fakeAudio.emit(const SpeechStart(over: false));
      fakeAudio.emit(Utterance(Uint8List(44 + 32000), const Duration(seconds: 1)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(fakeConv.sent, isNotEmpty);
      expect(fakeConv.sent.last, contains('[白板实时上下文]'));

      // Teacher replies targeting hidden Step 2 (s2) with dynamic circle + arrow cues.
      fakeConv.reply(
        '看第2步，把指数 2 降到前面就得到 2x。\n```dsh-board-cue\n'
        '[{"kind":"circle","stepId":"s2","target":"formula","note":"指数2降到前面"},'
        '{"kind":"arrow","stepId":"s2","target":"formula","note":"再代x0=1"}]\n```',
        done: true,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 650));

      // Step 2 auto-revealed, dynamic teacher cues active, and TTS never received raw JSON!
      expect(find.text('求导提示'), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-board-clear-cues')), findsOneWidget);
      expect(outs, isNotEmpty);
      expect(outs.last.added.join(' '), contains('把指数 2 降到前面'));
      expect(outs.last.added.join(' '), isNot(contains('dsh-board-cue')));

      // 5. Clear teacher cues, toggle mute, and hang up cleanly.
      await tester.tap(find.byKey(const ValueKey('edu-board-clear-cues')));
      await tester.pump();
      expect(find.byKey(const ValueKey('edu-board-clear-cues')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('voice-mute')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('voice-hangup')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-voice-call')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('390x844 phone live full-duplex voice dock renders with zero RenderFlex overflow', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final fakeConv = FakeConversation();
      final fakeAudio = FakeAudio();
      final fakeCloud = FakeCloud('老师第一步怎么看？');
      final outs = <FakeOut>[];

      await tester.pumpWidget(
        _wrap(
          EduBoardPage(
            doc: eduSampleBoard(),
            onQuote: (_) {},
            callConversationFactory: () => fakeConv,
            voiceControllerFactory: (wrapped) => VoiceCallController(
              audio: fakeAudio,
              conversation: wrapped,
              recognizer: () async => fakeCloud,
              voice: () {
                final out = FakeOut();
                outs.add(out);
                return out;
              },
              choices: () async => (bargeIn: true, speaker: true, spokenHint: null, pause: CallPause.quick),
              keepInBackground: () async => false,
              cutNote: (heard) => '（打断：$heard）',
              thinkingCue: () async {},
              confirmAfter: const Duration(milliseconds: 40),
              cueAfter: const Duration(milliseconds: 30),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('edu-board-voice-call')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-voice-live')), findsOneWidget);

      fakeAudio.emit(const SpeechStart(over: false));
      fakeAudio.emit(Utterance(Uint8List(44 + 32000), const Duration(seconds: 1)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      fakeConv.reply('先看第一栏切点，把红点拖到一处斜率就是二。', done: true);
      await tester.pump();
      outs.last.emit(const SpeechOutStarted());
      await tester.pumpAndSettle();
      expect(find.textContaining('师：先看第一栏切点'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('voice-hangup')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('Clean-room stroke formula font, tap-to-skip writing & progressive lab draw', () {
    test('settled handwriting consumes full TeX commands without changing their meaning', () {
      expect(normalizeTexForStrokeFont(r'x \leq y \geq z'), 'x ≤ y ≥ z');
      expect(normalizeTexForStrokeFont(r'x \le y \ge z'), 'x ≤ y ≥ z');
      expect(normalizeTexForStrokeFont(r'a \neq b'), 'a ≠ b');
      expect(normalizeTexForStrokeFont(r'a \rightarrow b'), 'a → b');
      expect(normalizeTexForStrokeFont(r'x \leqslant y'), isNull);
      expect(normalizeTexForStrokeFont(r'\piano'), isNull);
      expect(normalizeTexForStrokeFont(r'\neg P'), isNull);
      expect(normalizeTexForStrokeFont(r'a \cdots b'), isNull);
      expect(normalizeTexForStrokeFont(r'f^\prime(x)'), isNull);
    });

    test('settled handwriting leaves unsupported exponents to TeX', () {
      expect(normalizeTexForStrokeFont(r'x^2 + x^{3}'), 'x² + x³');
      expect(normalizeTexForStrokeFont(r'x^n'), isNull);
      expect(normalizeTexForStrokeFont(r'e^4'), isNull);
      expect(normalizeTexForStrokeFont(r'x^{23}'), isNull);
      expect(normalizeTexForStrokeFont(r'x^2^3'), isNull);
    });

    test('normalizeTexForStrokeFont accepts simple single-line math and rejects complex TeX', () {
      expect(normalizeTexForStrokeFont(r"f(x) = x^2"), 'f(x) = x²');
      expect(normalizeTexForStrokeFont(r"f'(x) = 2x"), "f'(x) = 2x");
      expect(normalizeTexForStrokeFont(r'\Delta x \to 0'), 'Δ x → 0');
      expect(canRenderEduStrokeFormula("f'(1) = 2"), isTrue);

      // Complex TeX falls back cleanly to Math.tex + _WritingReveal.
      expect(normalizeTexForStrokeFont(r'\frac{dy}{dx} = 2x'), isNull);
      expect(normalizeTexForStrokeFont(r'A = \begin{pmatrix}1 & 0\\ 0 & 1\end{pmatrix}'), isNull);
      expect(normalizeTexForStrokeFont(r'x_1 = -1'), isNull);
      expect(normalizeTexForStrokeFont('切线斜率 = 2'), isNull);

      final layout = EduStrokeFormulaLayout.build("f(x) = x²", fontSize: 22);
      expect(layout.paths, isNotEmpty);
      expect(layout.totalLength, greaterThan(50));
      expect(layout.size.width, greaterThan(40));
      expect(layout.size.height, greaterThan(20));
    });

    testWidgets('tapping active card mid-write finishes writing immediately while preserving teacher cues', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final doc = parseEduBoard(_sampleFenceJson)!;
      await tester.pumpWidget(_wrap(EduBoardPage(doc: doc, onQuote: (_) {})));
      // Advance into the formula slice (14 chars/s: ~410ms..~1190ms of step 1).
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final midStroke = tester.widget<EduStrokeFormulaView>(find.byKey(const ValueKey('edu-stroke-formula-s1')));
      expect(midStroke.progress, allOf(greaterThan(0), lessThan(1)));
      expect(midStroke.showNib, isTrue);

      // Tapping the card skips the rest of the writing animation immediately
      // while preserving the completed handwritten stroke formula (no Math.tex swap).
      await tester.tap(find.text('求切线斜率'));
      await tester.pump();
      final skippedStroke = tester.widget<EduStrokeFormulaView>(find.byKey(const ValueKey('edu-stroke-formula-s1')));
      expect(skippedStroke.progress, 1.0);
      expect(skippedStroke.showNib, isFalse);
      // The formula can settle before the timer-driven teacher cues. Advance
      // through their original writing window even when no frame is pending.
      await tester.pump(Duration(milliseconds: EduBoardWritingNotifier.durationMsForStep(doc.steps.first)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-clear-cues')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('all 3 native labs render cleanly across progressive drawProgress 0.0 -> 0.5 -> 1.0', (tester) async {
      const specs = <EduLabSpec>[
        EduLabTangent(coefficient: 1, power: 2, at: 1),
        EduLabIntegral(coefficient: 3, power: 2, lower: 0, upper: 2, initialDivisions: 6),
        EduLabVectorPlane(
          vectors: [EduPlaneVector(name: 'u', x: 2, y: 1), EduPlaneVector(name: 'v', x: 0, y: 2)],
          combo: [EduVectorComboTerm(of: 'u', by: 1), EduVectorComboTerm(of: 'v', by: 1)],
          matrix: [1.5, 0.5, 0, 1.2],
          showUnitSquare: true,
        ),
      ];

      for (final p in [0.0, 0.45, 1.0]) {
        await tester.pumpWidget(
          _wrap(
            Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    for (final spec in specs) EduLabView(spec: spec, drawProgress: p),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
    });
  });
}
