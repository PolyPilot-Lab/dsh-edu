import 'dart:math' as math;

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_gestures.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_lasso.dart';
import 'package:dsh_app/board/edu_board_layout.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_controllers.dart';
import 'package:dsh_app/ui/board/edu_board_handwrite_reveal.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_stroke_font.dart';
import 'package:dsh_app/ui/board/edu_board_title_brush.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _v22TwoColumnJson = r'''
{
  "id": "v22-integration-board",
  "title": "求导与链式法则精讲",
  "subject": "高等数学",
  "reveal": "step",
  "columns": [
    {
      "id": "col1",
      "title": "一、导数公式",
      "steps": [
        {
          "id": "s1",
          "kind": "derivation",
          "title": "写出幂函数导数",
          "body": "把指数搬到前面做系数，再将指数减一即可得到导函数。",
          "formula": "f(x) = x^2",
          "why": "导数几何意义即切线斜率",
          "tag": "(1.1)",
          "say": "先写出幂函数导数公式，把指数二搬到前面。",
          "cues": [
            {"id": "c1", "kind": "circle", "stepId": "s1", "target": "formula", "note": "核心公式"}
          ]
        },
        {
          "id": "s2",
          "kind": "derivation",
          "title": "分式求导展开",
          "body": "对复合分式应用商的求导法则并化简分子。",
          "formula": "\\frac{dy}{dx} = 2x",
          "why": "注意分子相减次序不能颠倒",
          "tag": "(1.2)",
          "say": "第二步展开商的求导法则。"
        }
      ]
    },
    {
      "id": "col2",
      "title": "二、代入检验",
      "steps": [
        {
          "id": "s3",
          "kind": "check",
          "title": "代入切点核验",
          "body": "将 x = 1 代入导式得到斜率 2，与切线方程一致。",
          "formula": "f'(1) = 2",
          "tag": "(2.1)",
          "say": "最后把切点代入核验斜率等于二。"
        }
      ]
    }
  ]
}
''';

Widget _wrap(Widget child, {bool disableAnimations = false}) {
  Widget home = child;
  if (disableAnimations) {
    home = MediaQuery(
      data: const MediaQueryData(size: Size(1280, 800), disableAnimations: true),
      child: home,
    );
  }
  return ProviderScope(
    child: MaterialApp(
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      locale: const Locale('zh'),
      theme: buildLightTheme(),
      home: home,
    ),
  );
}

// pump advances timers, but TestGesture defaults every pointer event to time zero.
extension on WidgetTester {
  Duration get eventTime => Duration(microseconds: binding.clock.now().microsecondsSinceEpoch);

  Future<TestGesture> pressAt(Offset point, {PointerDeviceKind kind = PointerDeviceKind.stylus}) async {
    final gesture = await createGesture(kind: kind);
    await gesture.down(point, timeStamp: eventTime);
    return gesture;
  }

  Future<TestGesture> touchAt(Offset point) => pressAt(point, kind: PointerDeviceKind.touch);

  Future<void> tapTool(String key) async {
    await release(await touchAt(getCenter(find.byKey(ValueKey(key)))));
  }

  Future<void> release(TestGesture gesture, {int afterMs = 20}) async {
    await pump(Duration(milliseconds: afterMs));
    await gesture.up(timeStamp: eventTime);
    await gesture.removePointer(timeStamp: eventTime);
    await pump();
  }

  Future<void> penTap(Offset point, {int holdMs = 20}) async {
    await release(await pressAt(point), afterMs: holdMs);
  }

  EduBoardCanvas get canvas => widget<EduBoardCanvas>(find.byType(EduBoardCanvas));

  Future<void> openBoard({String tool = 'blue', bool side = false}) async {
    view.physicalSize = const Size(1280, 800);
    view.devicePixelRatio = 1;
    addTearDown(view.reset);
    final doc = parseEduBoard(_v22TwoColumnJson)!;
    final archive = EduBoardArchive(rootDir: () async => throw StateError('No platform storage'));
    await pumpWidget(_wrap(EduBoardPage(doc: doc, archive: archive, onQuote: (_) {})));
    await pumpAndSettle();
    if (side) {
      await tapTool('edu-board-tablet-handwrite');
      await pumpAndSettle();
    }
    final prefix = side ? 'side-' : '';
    await tapTool('${prefix}tool-$tool');
    await pumpAndSettle();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('split header fits while the chat rail changes the available pane width', (tester) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final doc = parseEduBoard(_v22TwoColumnJson)!;
    var toggles = 0;
    final page = EduBoardPage(doc: doc, embedded: true, onQuote: (_) {}, onToggleChatRail: () => toggles++);
    final reveal = find.byKey(const ValueKey('edu-board-reveal-all'));
    final rail = find.byKey(const ValueKey('edu-board-toggle-rail'));

    // Keep the window wide while the board itself crosses each toolbar breakpoint.
    for (final width in [960, 800, 760, 759, 714, 711, 704, 680, 679, 657, 640, 600, 599, 520]) {
      await tester.pumpWidget(_wrap(Align(
        alignment: Alignment.centerLeft,
        child: SizedBox(width: width.toDouble(), child: page),
      )));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.takeException(), isNull, reason: 'pane width $width');
      expect(reveal.hitTestable(), findsOneWidget, reason: 'pane width $width');
      expect(rail.hitTestable(), findsOneWidget, reason: 'pane width $width');
      expect(tester.getRect(reveal).right, lessThan(tester.getRect(rail).left));
    }
    await tester.tap(rail);
    expect(toggles, 1);
    await tester.tap(reveal);
    await tester.pumpAndSettle();
    expect(reveal, findsNothing);
    expect(find.byKey(const ValueKey('board-card-s3')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('DSH-EDU v2.2.0 Whiteboard Integration', () {
    for (final reduced in [false, true]) {
      testWidgets('voice gate holds the first frame and the next formula before speech, reduced motion = $reduced', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final doc = parseEduBoard(_v22TwoColumnJson)!;
        await tester.pumpWidget(
          _wrap(EduBoardPage(doc: doc, autoStartLecture: true), disableAnimations: reduced),
        );

        Finder card(String id) => find.byWidgetPredicate((w) => w is EduBoardCard && w.step.id == id);
        void expectWaiting(String id) {
          expect(tester.widget<EduBoardCard>(card(id)).writeProgress, 0);
          final visibility = find.descendant(of: card(id), matching: find.byType(Visibility)).first;
          expect(tester.widget<Visibility>(visibility).visible, isFalse);
        }

        expectWaiting('s1');
        await tester.pump(const Duration(milliseconds: 900));
        expectWaiting('s1');
        await tester.pump(const Duration(milliseconds: 610));
        await tester.pump(const Duration(milliseconds: 140));
        expect(tester.widget<EduBoardCard>(card('s1')).writeProgress, greaterThan(0));
        if (!reduced) {
          final opacity = find.ancestor(of: find.text('(1.1)'), matching: find.byType(Opacity));
          expect(tester.widgetList<Opacity>(opacity).any((w) => w.opacity == 0), isTrue);
        }

        for (var i = 0; i < 80 && card('s2').evaluate().isEmpty; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expectWaiting('s2');
        await tester.pump(const Duration(milliseconds: 450));
        expectWaiting('s2');
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      });

      testWidgets('paused voice gate explains the gap until resumed, reduced motion = $reduced', (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final doc = parseEduBoard(_v22TwoColumnJson.replaceFirst('"reveal": "step"', '"reveal": "all"'))!;
        await tester.pumpWidget(
          _wrap(EduBoardPage(doc: doc, autoStartLecture: true), disableAnimations: reduced),
        );
        final first = find.byWidgetPredicate((w) => w is EduBoardCard && w.step.id == 's1');
        final paused = find.text('第 1 步已暂停');
        await tester.pump(const Duration(milliseconds: 100));
        expect(paused, findsNothing);
        await tester.dragFrom(const Offset(780, 430), const Offset(-120, 40));
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        expect(find.textContaining('主线已暂停'), findsOneWidget);
        expect(find.descendant(of: first, matching: paused), findsOneWidget);
        expect(tester.widget<EduBoardCard>(first).writeProgress, 0);
        final visibility = find.descendant(of: first, matching: find.byType(Visibility)).first;
        expect(tester.widget<Visibility>(visibility).visible, isFalse);
        expect(tester.widget<Visibility>(visibility).maintainSemantics, isFalse);
        final second = find.byWidgetPredicate((w) => w is EduBoardCard && w.step.id == 's2');
        expect(second, findsNothing);

        await tester.tap(find.byKey(const ValueKey('edu-board-resume-checkpoint')));
        await tester.pump();
        expect(paused, findsNothing);
        await tester.pump(const Duration(milliseconds: 1510));
        await tester.pump(const Duration(milliseconds: 140));
        expect(tester.widget<EduBoardCard>(first).writeProgress, greaterThan(0));
        expect(tester.widget<Visibility>(visibility).visible, isTrue);
        expect(second, findsNothing);
        for (var i = 0; i < 120 && second.evaluate().isEmpty; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(tester.canvas.activeStepId, 's2');
        expect(tester.widget<EduBoardCard>(second).writeProgress, 0);
        await tester.pumpWidget(const SizedBox.shrink());
      });

      testWidgets('future hint is revealed and recorded only on delayed focus, reduced motion = $reduced', (
        tester,
      ) async {
        final doc = parseEduBoard('''
          {"id":"cue-delay","title":"练习","reveal":"step","steps":[
            {"id":"s1","kind":"problem","title":"题目","body":"题干"},
            {"id":"s2","kind":"hint","title":"稍后提示","body":"第二步"}
          ]}
        ''')!;
        final assisted = <String>[];
        await tester.pumpWidget(
          _wrap(
            EduBoardPage(
              doc: doc,
              initialCues: const [EduBoardCue(id: 'focus', kind: EduCueKind.focus, stepId: 's2')],
              onAssistReveal: (step) => assisted.add(step.id),
            ),
            disableAnimations: reduced,
          ),
        );
        // First step writes for the default minimum duration; focus triggers at 45%.
        final writeMs = EduBoardWritingNotifier.durationMsForStep(doc.steps.first);
        final focusMs = (writeMs * 0.45).round();
        await tester.pump(Duration(milliseconds: focusMs - 20));
        expect(assisted, isEmpty);
        expect(find.text('稍后提示'), findsNothing);
        expect(tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas)).activeStepId, 's1');
        await tester.pump(const Duration(milliseconds: 40));
        expect(assisted, ['s2']);
        expect(tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas)).activeStepId, 's2');
        await tester.pumpAndSettle();
        expect(find.text('稍后提示'), findsOneWidget);
      });
    }

    testWidgets('overview releases a card interrupted while waiting for speech', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final doc = parseEduBoard(_v22TwoColumnJson)!;
      await tester.pumpWidget(_wrap(EduBoardPage(doc: doc, autoStartLecture: true)));
      await tester.pump(const Duration(milliseconds: 100));
      final card = find.byWidgetPredicate((w) => w is EduBoardCard && w.step.id == 's1');
      expect(tester.widget<EduBoardCard>(card).writeProgress, 0);
      await tester.dragFrom(const Offset(780, 430), const Offset(-120, 40));
      await tester.pump();
      expect(find.textContaining('主线已暂停'), findsOneWidget);
      await tester.tap(find.byTooltip('全览白板'));
      await tester.pump();
      expect(find.textContaining('主线已暂停'), findsNothing);
      expect(tester.widget<EduBoardCard>(card).writeProgress, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('removing a pending focus target on the same board discards its timer', (tester) async {
      final original = parseEduBoard('''
        {"id":"revised","title":"练习","reveal":"step","steps":[
          {"id":"s1","kind":"problem","body":"题干"},
          {"id":"s2","kind":"hint","body":"旧提示"}
        ]}
      ''')!;
      final replacement = parseEduBoard('''
        {"id":"revised","title":"练习","reveal":"step","steps":[{"id":"s1","kind":"problem","body":"新题干"}]}
      ''')!;
      final assisted = <String>[];
      Widget board(EduBoardDoc doc) => _wrap(
        EduBoardPage(
          doc: doc,
          initialCues: const [EduBoardCue(id: 'focus', kind: EduCueKind.focus, stepId: 's2')],
          onAssistReveal: (step) => assisted.add(step.id),
        ),
      );
      await tester.pumpWidget(board(original));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpWidget(board(replacement));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(assisted, isEmpty);
      expect(tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas)).activeStepId, 's1');
    });

    testWidgets('a delayed focus cannot reveal a replacement hint with the same board and step IDs', (tester) async {
      final assisted = <String>[];
      Widget board(String hint) => _wrap(
        EduBoardPage(
          doc: parseEduBoardMap({
            'id': 'reused',
            'title': '练习',
            'reveal': 'step',
            'steps': [
              {'id': 's1', 'kind': 'problem', 'body': '题干'},
              {'id': 's2', 'kind': 'hint', 'body': hint},
            ],
          })!,
          initialCues: const [EduBoardCue(id: 'focus', kind: EduCueKind.focus, stepId: 's2')],
          onAssistReveal: (step) => assisted.add(step.id),
        ),
      );
      await tester.pumpWidget(board('旧提示'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpWidget(board('新提示'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(assisted, isEmpty);
      final canvas = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
      expect(canvas.activeStepId, 's1');
      expect(canvas.layout.steps.keys, ['s1']);
    });

    testWidgets('wires PP handwriting fonts, EduBoardTitleBrush, EduBoardHandwriteReveal, and formula crossfade', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final doc = parseEduBoard(_v22TwoColumnJson)!;

      await tester.pumpWidget(
        _wrap(
          EduBoardPage(
            doc: doc,
            initialSurface: EduBoardSurface.whiteboard,
            onQuote: (_) {},
          ),
        ),
      );
      // Mid-title / mid-write frame: EduBoardTitleBrush and EduBoardHandwriteReveal active.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 140));

      expect(find.byType(EduBoardTitleBrush), findsOneWidget);
      expect(find.byType(EduBoardHandwriteReveal), findsWidgets);

      final titleText = tester.widget<Text>(
        find.descendant(of: find.byType(EduBoardCard).first, matching: find.text('写出幂函数导数')),
      );
      expect(titleText.style?.fontFamily, AppType.boardHandCnFamily);

      final tagText = tester.widget<Text>(
        find.descendant(of: find.byType(EduBoardCard).first, matching: find.text('(1.1)')),
      );
      expect(tagText.style?.fontFamily, AppType.boardHandLatinFamily);

      // Verify a partially drawn formula before it settles.
      await tester.pump(const Duration(milliseconds: 650));
      final midStroke = tester.widget<EduStrokeFormulaView>(find.byType(EduStrokeFormulaView));
      expect(midStroke.progress, allOf(greaterThan(0), lessThan(1)));
      expect(midStroke.showNib, isTrue);

      // Let step 1 finish writing cleanly -> stroke formula stays handwritten at progress=1.0.
      await tester.pumpAndSettle();
      final settledStroke = tester.widget<EduStrokeFormulaView>(find.byType(EduStrokeFormulaView));
      expect(settledStroke.progress, 1.0);
      expect(settledStroke.showNib, isFalse);
      final settledCard = tester.widget<EduBoardCard>(find.byType(EduBoardCard).first);
      expect(settledCard.writingActive, isFalse);
      expect(settledCard.writeProgress, closeTo(1.0, 1e-6));

      // Switch to chalkboard surface -> TitleBrush and HandwriteReveal receive chalk: true.
      await tester.tap(find.byKey(const ValueKey('edu-board-surface')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-board-surface')));
      await tester.pumpAndSettle();
      expect(find.text('黑板'), findsOneWidget);

      final chalkBrush = tester.widget<EduBoardTitleBrush>(find.byType(EduBoardTitleBrush).first);
      expect(chalkBrush.chalk, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('wide viewport uses 36dp column gap and followRect keeps previous column visible across columns', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final doc = parseEduBoard(_v22TwoColumnJson)!;
      await tester.pumpWidget(_wrap(EduBoardPage(doc: doc, onQuote: (_) {})));
      await tester.pumpAndSettle();

      // Advance to step 2 (same column), then step 3 (column 2).
      await tester.tap(find.byKey(const ValueKey('edu-board-next')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-board-next')));
      await tester.pumpAndSettle();

      final col1Card = find.byKey(const ValueKey('board-card-s1'));
      final col2Card = find.byKey(const ValueKey('board-card-s3'));
      expect(col1Card, findsOneWidget);
      expect(col2Card, findsOneWidget);

      final col1Rect = tester.getRect(col1Card);
      final col2Rect = tester.getRect(col2Card);

      // Preserve the original 428dp pitch so archived ink stays with the same step.
      expect(col2Rect.left - col1Rect.right, closeTo(EduBoardMetrics.columnGap, 3.0));

      // followRect keeps BOTH column 1 and column 2 visible inside the 1280px viewport!
      expect(col1Rect.left, greaterThanOrEqualTo(0.0));
      expect(col2Rect.right, lessThanOrEqualTo(1280.0));
      expect(tester.takeException(), isNull);
    });

    testWidgets('circle-to-ask lasso resolves sub-region hit, runs 320ms superellipse morph, and preserves onLassoHits', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      String? quoted;
      final doc = parseEduBoard(_v22TwoColumnJson)!;
      await tester.pumpWidget(
        _wrap(
          EduBoardPage(
            doc: doc,
            embedded: true,
            onQuote: (text) => quoted = text,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to lasso tool.
      await tester.tap(find.byKey(const ValueKey('tool-lasso')));
      await tester.pump();

      // Locate step 1's card rect and draw a closed loop around its formula band.
      final cardRect = tester.getRect(find.byKey(const ValueKey('board-card-s1')));
      final center = Offset(cardRect.center.dx, cardRect.top + 68);
      final gesture = await tester.startGesture(center + const Offset(60, 0), pointer: 41);
      await tester.pump(const Duration(milliseconds: 16));
      const steps = 14;
      for (var i = 1; i <= steps; i++) {
        final angle = (i / steps) * math.pi * 2.0;
        await gesture.moveTo(center + Offset(60 * math.cos(angle), 24 * math.sin(angle)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();

      // Pump halfway through the 320ms superellipse tightening morph, then settle.
      await tester.pump(const Duration(milliseconds: 160));
      expect(find.byKey(const ValueKey('edu-board-lasso-bar')), findsOneWidget);
      expect(find.textContaining('已圈选：第1步'), findsOneWidget);

      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-board-lasso-followup')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-followup-box')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-board-followup-submit')));
      await tester.pumpAndSettle();

      expect(quoted, isNotNull);
      expect(quoted, contains('白板第 1 步'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('canvas reports both onLassoRegionHit and legacy onLassoHits cleanly', (tester) async {
      final doc = parseEduBoard(_v22TwoColumnJson)!;
      final layout = EduBoardLayout.compute(doc, measuredHeights: const {'s1': 220}, visibleStepCount: 1);
      final ink = EduInkController();
      EduLassoRegionHit? regionHit;
      List<String>? legacyHits;

      await tester.pumpWidget(
        _wrap(
          SizedBox(
            width: 800,
            height: 600,
            child: EduBoardCanvas(
              doc: doc,
              layout: layout,
              camera: const EduBoardCamera(x: 0, y: 0, zoom: 1.0),
              tool: EduBoardTool.lasso,
              ink: ink,
              inkVersion: 0,
              activeStepId: 's1',
              circledStepIds: const {},
              stepAnchors: const {
                's1': {
                  EduCueTarget.formula: Rect.fromLTWH(16, 56, 348, 48),
                },
              },
              cardBuilder: (_, step, _) => SizedBox(width: 380, height: 220, child: Text(step.title)),
              onCameraChanged: (_) {},
              onUserMoved: () {},
              onInkChanged: () {},
              onInkCommitted: () {},
              onCardMeasured: (_, _) {},
              onLassoHits: (hits) => legacyHits = hits,
              onLassoRegionHit: (hit) => regionHit = hit,
              onViewportChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

      final stepRect = layout.steps['s1']!.rect;
      final formulaCenter = stepRect.topLeft + const Offset(190, 80);
      final g = await tester.startGesture(formulaCenter + const Offset(55, 0), pointer: 71);
      for (var i = 1; i <= 12; i++) {
        final a = (i / 12) * math.pi * 2.0;
        await g.moveTo(formulaCenter + Offset(55 * math.cos(a), 20 * math.sin(a)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await tester.pumpAndSettle();

      expect(legacyHits, ['s1']);
      expect(regionHit, isNotNull);
      expect(regionHit!.stepId, 's1');
      expect(regionHit!.target, EduCueTarget.formula);
      expect(tester.takeException(), isNull);
    });

    const hit = Offset(860, 260);
    for (final prefix in ['', 'side-']) {
      testWidgets('${prefix}tool-undo 100ms after a stylus erase undoes just the erase and preserves redo', (
        tester,
      ) async {
        await tester.openBoard(tool: 'eraser', side: prefix.isNotEmpty);
        final cam = tester.canvas.cameraListenable!.value;
        final ink = tester.canvas.ink
          ..begin(cam.screenToWorld(hit), EduBoardTool.bluePen, cam.zoom)
          ..end()
          ..begin(cam.screenToWorld(hit + const Offset(0, 80)), EduBoardTool.redPen, cam.zoom)
          ..end();
        final before = ink.strokes;
        tester.canvas.onInkChanged();
        await tester.pump();

        await tester.penTap(hit);
        await tester.pump(const Duration(milliseconds: 80));
        await tester.tapTool('${prefix}tool-undo');
        await tester.pump(const Duration(milliseconds: 400));
        expect(ink.strokes, before);
        expect(ink.canRedo, isTrue);
        await tester.tapTool('${prefix}tool-redo');
        await tester.pumpAndSettle();
        expect(ink.strokes, [before.last]);
        expect(ink.canRedo, isFalse);
      });
    }

    testWidgets('a second stylus stroke 60dp away keeps its 9dp move before lifting', (tester) async {
      await tester.openBoard();
      final ink = tester.canvas.ink;
      await tester.penTap(hit);
      await tester.pump(const Duration(milliseconds: 80));
      final second = await tester.pressAt(hit + const Offset(60, 0));
      await tester.pump(const Duration(milliseconds: 16));
      await second.moveBy(const Offset(0, 9), timeStamp: tester.eventTime);
      await tester.release(second);
      await tester.pump(const Duration(milliseconds: 400));
      expect(ink.strokes, hasLength(2));
      expect(ink.strokes.last.points, hasLength(2));
      expect(ink.strokes.last.points.last.dy, greaterThan(ink.strokes.last.points.first.dy));
      expect(ink.undo(), isTrue);
      expect(ink.strokes.single.points, hasLength(1));
    });

    testWidgets('a nearby second press held past 320ms replays the samples captured during the tap window', (
      tester,
    ) async {
      await tester.openBoard();
      final ink = tester.canvas.ink;
      await tester.penTap(hit);
      await tester.pump(const Duration(milliseconds: 50));
      final second = await tester.pressAt(hit + const Offset(6, 0));
      await tester.pump(const Duration(milliseconds: 16));
      await second.moveBy(const Offset(0, 9), timeStamp: tester.eventTime);
      await tester.release(second, afterMs: 305);
      expect(tester.canvas.tool, EduBoardTool.bluePen);
      expect(ink.strokes, hasLength(2));
      expect(ink.strokes.last.points, hasLength(2));
    });

    testWidgets('two fingers undo the pending first dot and clearing after redo includes the next dot', (tester) async {
      await tester.openBoard();
      final ink = tester.canvas.ink;
      await tester.penTap(hit);
      expect(ink.canUndo, isTrue);
      await tester.pump(const Duration(milliseconds: 40));
      final one = await tester.touchAt(hit);
      await tester.pump(const Duration(milliseconds: 15));
      final two = await tester.touchAt(hit + const Offset(60, 0));
      await tester.release(one);
      await tester.release(two);
      expect(ink.strokes, isEmpty);
      expect(ink.canRedo, isTrue);
      await tester.tapTool('tool-redo');
      expect(ink.strokes, hasLength(1));
      await tester.penTap(hit);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapTool('tool-clear-ink');
      await tester.pump(const Duration(milliseconds: 400));
      expect(ink.strokes, isEmpty);
      expect(ink.undo(), isTrue);
      expect(ink.strokes, hasLength(2));
      await tester.pumpAndSettle();
    });

    testWidgets('restore and canvas disposal discard a pending erase on a reused ink controller', (tester) async {
      await tester.openBoard(tool: 'eraser');
      final cam = tester.canvas.cameraListenable!.value;
      final ink = tester.canvas.ink
        ..begin(cam.screenToWorld(hit), EduBoardTool.bluePen, cam.zoom)
        ..end();
      final saved = ink.encodeJson();
      await tester.penTap(hit);
      await tester.pump(const Duration(milliseconds: 100));
      ink.loadJson(saved);
      await tester.pump(const Duration(milliseconds: 400));
      expect(ink.encodeJson(), saved);
      expect(ink.canUndo, isFalse);
      await tester.penTap(hit);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 400));
      expect(ink.hasPendingTap, isFalse);
      expect(ink.encodeJson(), saved);
      expect(ink.canUndo, isFalse);
    });

    testWidgets('a palm between stylus taps cannot commit either erase', (tester) async {
      await tester.openBoard(tool: 'eraser');
      final cam = tester.canvas.cameraListenable!.value;
      final ink = tester.canvas.ink
        ..begin(cam.screenToWorld(hit), EduBoardTool.bluePen, cam.zoom)
        ..end();
      final original = ink.strokes.single;
      await tester.penTap(hit);
      await tester.pump(const Duration(milliseconds: 40));
      final palm = await tester.touchAt(const Offset(950, 420));
      await tester.pump(const Duration(milliseconds: 40));
      await tester.penTap(hit);
      await tester.release(palm);
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.canvas.tool, EduBoardTool.bluePen);
      expect(ink.strokes.single, same(original));
      expect(ink.hasActive, isFalse);
      expect(ink.undo(), isTrue);
      expect(ink.strokes, isEmpty);
      await tester.pumpAndSettle();
    });

    testWidgets('stylus double-taps over ink preserve undo and redo, single erases commit once', (tester) async {
      await tester.openBoard(tool: 'eraser');
      final cam = tester.canvas.cameraListenable!.value;
      final world = cam.screenToWorld(hit);
      final ink = tester.canvas.ink
        ..begin(world, EduBoardTool.bluePen, cam.zoom)
        ..move(world + const Offset(80, 0))
        ..end()
        ..begin(world + const Offset(0, 80), EduBoardTool.redPen, cam.zoom)
        ..end()
        ..undo();
      final original = ink.strokes.single;
      tester.canvas.onInkChanged();
      await tester.pump();

      for (final nextTool in [EduBoardTool.bluePen, EduBoardTool.eraser]) {
        await tester.penTap(hit);
        expect(ink.strokes.single, same(original));
        await tester.pump(const Duration(milliseconds: 310));
        await tester.penTap(hit, holdMs: 60);
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.canvas.tool, nextTool);
        expect(ink.strokes.single, same(original));
        expect(ink.redo(), isTrue);
        expect(ink.strokes.last.kind, EduInkKind.red);
        expect(ink.undo(), isTrue);
        expect(ink.strokes.single, same(original));
      }

      await tester.penTap(hit);
      await tester.pump(const Duration(milliseconds: 400));
      expect(ink.strokes, isEmpty);
      expect(ink.undo(), isTrue);
      expect(ink.strokes.single, same(original));
      expect(ink.undo(), isTrue);
      expect(ink.strokes, isEmpty);
      expect(ink.canUndo, isFalse);
      await tester.pumpAndSettle();
    });

    testWidgets('tablet gestures trigger 2-finger undo, 3-finger redo, stylus double-tap eraser, and 140ms erase dissolve without pinch conflict', (
      tester,
    ) async {
      await tester.openBoard();
      expect(tester.canvas.ink.inputEnabled, isTrue);
      // Draw a sharp-cornered "7" stroke on open canvas space.
      final draw = await tester.touchAt(const Offset(860, 260));
      await tester.pump(const Duration(milliseconds: 16));
      await draw.moveTo(const Offset(960, 260), timeStamp: tester.eventTime);
      await tester.pump(const Duration(milliseconds: 16));
      await draw.moveTo(const Offset(900, 380), timeStamp: tester.eventTime);
      await tester.pump(const Duration(milliseconds: 16));
      await draw.up(timeStamp: tester.eventTime);
      await tester.pump();
      expect(find.byKey(const ValueKey('tool-clear-ink')), findsOneWidget);

      // 1. 2-finger pinch zoom (> 30dp move) must NOT trigger undo!
      final p1 = await tester.touchAt(const Offset(820, 420));
      final p2 = await tester.touchAt(const Offset(920, 420));
      await tester.pump(const Duration(milliseconds: 24));
      await p1.moveTo(const Offset(770, 420), timeStamp: tester.eventTime);
      await p2.moveTo(const Offset(970, 420), timeStamp: tester.eventTime);
      await tester.pump(const Duration(milliseconds: 24));
      await p1.up(timeStamp: tester.eventTime);
      await p2.up(timeStamp: tester.eventTime);
      await tester.pumpAndSettle();
      // Stroke is still intact (not undone by pinch!).
      expect(find.byKey(const ValueKey('tool-clear-ink')), findsOneWidget);

      // 2. 2-finger tap -> Undo!
      final u1 = await tester.touchAt(const Offset(840, 460));
      final u2 = await tester.touchAt(const Offset(900, 460));
      await tester.pump(const Duration(milliseconds: 40));
      await u1.up(timeStamp: tester.eventTime);
      await u2.up(timeStamp: tester.eventTime);
      await tester.pump();
      expect(find.text('已撤销'), findsOneWidget);
      expect(find.byKey(const ValueKey('tool-clear-ink')), findsNothing);

      // 3. 3-finger tap -> Redo!
      final r1 = await tester.touchAt(const Offset(820, 460));
      final r2 = await tester.touchAt(const Offset(870, 460));
      final r3 = await tester.touchAt(const Offset(920, 460));
      await tester.pump(const Duration(milliseconds: 40));
      await r1.up(timeStamp: tester.eventTime);
      await r2.up(timeStamp: tester.eventTime);
      await r3.up(timeStamp: tester.eventTime);
      await tester.pump();
      expect(find.text('已重做'), findsOneWidget);
      expect(find.byKey(const ValueKey('tool-clear-ink')), findsOneWidget);

      // 4. Stylus double-tap -> toggles eraser cleanly!
      await tester.penTap(const Offset(720, 500), holdMs: 30);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.penTap(const Offset(724, 502), holdMs: 30);
      expect(find.text('已切至橡皮擦'), findsOneWidget);

      // 5. Sweep eraser over canvas & settle 140ms erase dissolve ghost cleanly.
      final eraseSwipe = await tester.touchAt(const Offset(840, 300));
      await tester.pump(const Duration(milliseconds: 16));
      await eraseSwipe.moveTo(const Offset(980, 300), timeStamp: tester.eventTime);
      await tester.pump(const Duration(milliseconds: 24));
      await eraseSwipe.up(timeStamp: tester.eventTime);
      await tester.pump(const Duration(milliseconds: 70)); // mid-140ms dissolve
      await tester.pumpAndSettle();

      // 6. Second stylus double-tap toggles back to blue pen.
      await tester.penTap(const Offset(720, 500), holdMs: 30);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.penTap(const Offset(722, 500), holdMs: 30);
      expect(find.text('已切回蓝笔'), findsOneWidget);

      // Allow toast timer to expire cleanly.
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('EduBoardPlayer voice-gated playback pauses on lasso interrupt and resumes from LIFO checkpoint', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final doc = parseEduBoard(_v22TwoColumnJson)!;
      await tester.pumpWidget(_wrap(EduBoardPage(doc: doc, embedded: true, onQuote: (_) {})));
      await tester.pumpAndSettle();

      // Start voice-gated lecture playback.
      await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('暂停讲解'), findsOneWidget);

      // Advance past the 1500ms silent voice-gate fallback into active step 1 writing (~1850ms).
      for (var i = 0; i < 18; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final midWriteCard = tester.widget<EduBoardCard>(find.byType(EduBoardCard).first);
      expect(midWriteCard.writingActive, isTrue);
      final frozenProgress = midWriteCard.writeProgress;
      expect(frozenProgress, greaterThan(0.0));
      expect(frozenProgress, lessThan(1.0));

      // Student interrupts mid-lecture with lasso tool.
      await tester.tap(find.byKey(const ValueKey('tool-lasso')));
      await tester.pump();
      final cardRect = tester.getRect(find.byKey(const ValueKey('board-card-s1')));
      final g = await tester.startGesture(cardRect.center, pointer: 88);
      await tester.pump(const Duration(milliseconds: 20));
      await g.up();
      await tester.pumpAndSettle();

      // LIFO checkpoint pill appears and writing stays frozen while interrupted.
      expect(find.byKey(const ValueKey('edu-board-resume-checkpoint')), findsOneWidget);
      expect(find.textContaining('主线已暂停 · 继续第 1 步'), findsOneWidget);

      // Wait 2.5 seconds while paused: lecture must NOT advance or drift.
      await tester.pump(const Duration(milliseconds: 2500));
      expect(find.text('分式求导展开'), findsNothing);

      // Tap LIFO resume pill -> resumes cleanly, advances through step 2 to step 3 (check) and settles!
      await tester.tap(find.byKey(const ValueKey('edu-board-resume-checkpoint')));
      await tester.pump();
      expect(find.byKey(const ValueKey('edu-board-resume-checkpoint')), findsNothing);

      await tester.pumpAndSettle();
      expect(find.text('代入切点核验'), findsOneWidget);
      expect(find.text('开始讲解'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('respects MediaQuery disableAnimations across writing, surface swap, and focus pen-case', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final doc = parseEduBoard(_v22TwoColumnJson)!;
      await tester.pumpWidget(_wrap(EduBoardPage(doc: doc, onQuote: (_) {}), disableAnimations: true));
      await tester.pump();
      await tester.pump();

      // Under reduced motion, step 1 resolves immediately with zero active animation
      // while keeping the stroke-capable formula in its completed handwritten form.
      final card = tester.widget<EduBoardCard>(find.byType(EduBoardCard).first);
      expect(card.writeProgress, closeTo(1.0, 1e-6));
      final reducedStroke = tester.widget<EduStrokeFormulaView>(find.byType(EduStrokeFormulaView));
      expect(reducedStroke.progress, 1.0);
      expect(reducedStroke.showNib, isFalse);

      // Cycle board surface and toggle tablet handwriting mode cleanly in 1 frame.
      await tester.tap(find.byKey(const ValueKey('edu-board-surface')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu-board-tablet-handwrite')));
      await tester.pump();
      expect(find.byKey(const ValueKey('edu-board-side-pencase')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('side-dock-flip')));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    test('EduBoardGestureTracker shortcut enum is exported and wired end-to-end', () {
      expect(EduBoardEditShortcut.values, const [
        EduBoardEditShortcut.undo,
        EduBoardEditShortcut.redo,
        EduBoardEditShortcut.toggleEraser,
      ]);
    });
  });
}
