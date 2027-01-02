// Regression tests for async ink vision capture session/document/archive isolation
// so a slow PNG snapshot cannot inject into a newly selected conversation or board.

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/ui/board/edu_board_study.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart' show ChatHarness;

final Uint8List _tinyPng = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

EduBoardDoc _singleStepDoc(String id, String stepId, String title) {
  final step = EduBoardStep(
    id: stepId,
    columnIndex: 0,
    order: 0,
    kind: EduStepKind.problem,
    title: title,
    body: '写出 $title 的关键推导步骤。',
    formula: r'x^2 - 1 = 0',
  );
  return EduBoardDoc(
    id: id,
    title: title,
    columns: [EduBoardColumn(id: 'c1', title: title, steps: [step])],
    steps: [step],
  );
}

Future<void> _drawAndLassoLeftInk(WidgetTester tester, String stepId) async {
  final canvasWidget = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
  final cam = canvasWidget.cameraListenable!.value;
  final stepScreen = tester.getRect(find.byKey(ValueKey('board-card-$stepId')));
  final leftCenter = Offset(stepScreen.left - 180, stepScreen.center.dy);

  final ink = canvasWidget.ink;
  ink
    ..begin(cam.screenToWorld(leftCenter + const Offset(-32, -10)), EduBoardTool.bluePen, cam.zoom)
    ..move(cam.screenToWorld(leftCenter + const Offset(32, -8)))
    ..end()
    ..begin(cam.screenToWorld(leftCenter + const Offset(-28, 12)), EduBoardTool.bluePen, cam.zoom)
    ..move(cam.screenToWorld(leftCenter + const Offset(30, 14)))
    ..end();
  canvasWidget.onInkChanged();
  await tester.pump();

  await tester.tap(find.byKey(const ValueKey('tool-lasso')));
  await tester.pump();

  final gesture = await tester.startGesture(leftCenter + const Offset(72, 0), pointer: 42);
  await tester.pump(const Duration(milliseconds: 16));
  const steps = 16;
  for (var i = 1; i <= steps; i++) {
    final angle = (i / steps) * math.pi * 2.0;
    await gesture.moveTo(leftCenter + Offset(72 * math.cos(angle), 50 * math.sin(angle)));
    await tester.pump(const Duration(milliseconds: 16));
  }
  await gesture.up();
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('edu-board-lasso-vision')), findsOneWidget);
}

Widget _hostApp(Widget child) => ProviderScope(
  overrides: ChatHarness(connected: false).overrides,
  child: MaterialApp(
    locale: const Locale('zh'),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    theme: buildLightTheme(),
    home: Scaffold(body: child),
  ),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(const {'edu_board_welcome_seen_v1': true});
  });

  testWidgets('drops stale ink vision snapshot when board doc switches while capture is in flight', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final archive = EduBoardArchive(rootDir: () async => throw StateError('No platform storage'));
    final docA = _singleStepDoc('doc-a', 'step_a', '数学会话 A');
    final docB = _singleStepDoc('doc-b', 'step_b', '物理会话 B');
    final activeDoc = ValueNotifier<EduBoardDoc>(docA);
    addTearDown(activeDoc.dispose);

    final pending = <Completer<DraftAttachment>>[];
    final delivered = <({DraftAttachment attachment, String prompt})>[];

    await tester.pumpWidget(
      _hostApp(
        ValueListenableBuilder<EduBoardDoc>(
          valueListenable: activeDoc,
          builder: (_, doc, _) => EduBoardPage(
            doc: doc,
            embedded: true,
            archive: archive,
            inkAttachmentBuilder: ({
              required worldRect,
              required strokes,
              required stepHeaders,
              required lassoPolygon,
              required lassoGesture,
              required lassoZoom,
              required surface,
              required stepId,
            }) {
              final c = Completer<DraftAttachment>();
              pending.add(c);
              return c.future;
            },
            onSubmitInkVision: (attachment, prompt) {
              delivered.add((attachment: attachment, prompt: prompt));
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await _drawAndLassoLeftInk(tester, 'step_a');
    await tester.tap(find.byKey(const ValueKey('edu-board-lasso-vision')));
    await tester.pump();
    expect(pending, hasLength(1));

    // Switch to another conversation's board before PNG encoding finishes.
    activeDoc.value = docB;
    await tester.pumpAndSettle();

    final staleAttachment = DraftAttachment.sniff('stale_a.png', _tinyPng);
    pending.first.complete(staleAttachment);
    await tester.pumpAndSettle();

    expect(delivered, isEmpty);

    // A fresh capture on the newly active board still delivers cleanly.
    await _drawAndLassoLeftInk(tester, 'step_b');
    await tester.tap(find.byKey(const ValueKey('edu-board-lasso-vision')));
    await tester.pump();
    expect(pending, hasLength(2));

    activeDoc.value = _singleStepDoc('doc-b', 'step_b', '物理会话 B');
    await tester.pumpAndSettle();
    final freshAttachment = DraftAttachment.sniff('fresh_b.png', _tinyPng);
    pending.last.complete(freshAttachment);
    await tester.pumpAndSettle();

    expect(delivered, hasLength(1));
    expect(delivered.single.attachment, same(freshAttachment));
    expect(delivered.single.prompt, contains('step_b'));

    activeDoc.value = docA;
    await tester.pumpAndSettle();
    await _drawAndLassoLeftInk(tester, 'step_a');
    await tester.tap(find.byKey(const ValueKey('edu-board-lasso-vision')));
    await tester.pump();
    expect(pending, hasLength(3));

    // An in-place correction can replace the problem while retaining every ID.
    final corrected = _singleStepDoc('doc-a', 'step_a', '更正后的题目').copyWith(title: docA.title);
    expect(corrected.effectiveLedgerKey, docA.effectiveLedgerKey);
    activeDoc.value = corrected;
    await tester.pumpAndSettle();
    pending.last.complete(DraftAttachment.sniff('before_correction.png', _tinyPng));
    await tester.pumpAndSettle();
    expect(delivered, hasLength(1));
  });

  testWidgets('drops stale ink vision snapshot when study session or archive switches while capture is in flight', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final archiveA = EduBoardArchive(rootDir: () async => throw StateError('No platform storage'));
    final archiveB = EduBoardArchive(rootDir: () async => throw StateError('No platform storage'));
    final doc = _singleStepDoc('shared-doc', 'step_shared', '同题跨会话');
    final scope = ValueNotifier<({String sessionId, EduBoardArchive archive})>((
      sessionId: 'session-a',
      archive: archiveA,
    ));
    addTearDown(scope.dispose);

    final pending = <Completer<DraftAttachment>>[];
    final delivered = <({DraftAttachment attachment, String prompt})>[];

    await tester.pumpWidget(
      _hostApp(
        Consumer(
          builder: (context, ref, _) {
            final container = ProviderScope.containerOf(context, listen: false);
            return ValueListenableBuilder<({String sessionId, EduBoardArchive archive})>(
              valueListenable: scope,
              builder: (_, current, _) => EduBoardPage(
                doc: doc,
                embedded: true,
                archive: current.archive,
                study: EduBoardStudy(container, current.sessionId),
                inkAttachmentBuilder: ({
                  required worldRect,
                  required strokes,
                  required stepHeaders,
                  required lassoPolygon,
                  required lassoGesture,
                  required lassoZoom,
                  required surface,
                  required stepId,
                }) {
                  final c = Completer<DraftAttachment>();
                  pending.add(c);
                  return c.future;
                },
                onSubmitInkVision: (attachment, prompt) {
                  delivered.add((attachment: attachment, prompt: prompt));
                },
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Case 1: sessionId changes while capture is suspended -> dropped.
    await _drawAndLassoLeftInk(tester, 'step_shared');
    await tester.tap(find.byKey(const ValueKey('edu-board-lasso-vision')));
    await tester.pump();
    expect(pending, hasLength(1));

    scope.value = (sessionId: 'session-b', archive: archiveA);
    await tester.pumpAndSettle();
    pending.first.complete(DraftAttachment.sniff('session_a.png', _tinyPng));
    await tester.pumpAndSettle();
    expect(delivered, isEmpty);

    // Case 2: archive (host scope) changes while capture is suspended -> dropped.
    await _drawAndLassoLeftInk(tester, 'step_shared');
    await tester.tap(find.byKey(const ValueKey('edu-board-lasso-vision')));
    await tester.pump();
    expect(pending, hasLength(2));

    scope.value = (sessionId: 'session-b', archive: archiveB);
    await tester.pumpAndSettle();
    pending.last.complete(DraftAttachment.sniff('archive_a.png', _tinyPng));
    await tester.pumpAndSettle();
    expect(delivered, isEmpty);
  });
}
