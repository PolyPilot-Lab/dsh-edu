import 'dart:async';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_study.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _PendingStudy extends EduBoardStudy {
  _PendingStudy(super.container, super.sessionId);

  final writes = <Completer<bool>>[];

  @override
  Future<bool> reveal(EduBoardDoc doc, EduBoardStep step) {
    final write = Completer<bool>();
    writes.add(write);
    return write.future;
  }
}

Widget _wrap(
  Widget child, {
  double textScale = 1.0,
  EdgeInsets padding = EdgeInsets.zero,
}) => ProviderScope(
  child: MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('zh'),
    theme: buildLightTheme(),
    builder: (context, inner) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(textScale),
        padding: padding,
        viewPadding: padding,
      ),
      child: inner!,
    ),
    home: child,
  ),
);

EduBoardDoc _sampleDoc() => parseEduBoard('''
  {
    "id": "draggable-pencase-test",
    "title": "可拖动右侧笔盒测试",
    "steps": [
      {
        "id": "s1",
        "title": "第一步",
        "body": "测试手机与平板默认右侧笔盒与自由拖动。"
      }
    ]
  }
''')!;

void main() {
  testWidgets('phone and tablet cards clear the default right dock and a multi-frame drag to the left', (tester) async {
    for (final size in [const Size(360, 740), const Size(1280, 840)]) {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrap(
          EduBoardPage(
            doc: _sampleDoc(),
            archive: EduBoardArchive(rootDir: () async => throw UnsupportedError('memory')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final dock = tester.getRect(find.byKey(const ValueKey('edu-board-side-pencase')));
      final card = tester.getRect(find.byType(EduBoardCard));
      expect(dock.right, closeTo(size.width - 10.0, 2.0));
      expect(card.overlaps(dock), isFalse, reason: 'size=$size card=$card dock=$dock');

      // Rebuild between pointer moves, as on a real drag across the board.
      final handle = find.byKey(const ValueKey('side-pencase-drag-handle'));
      await tester.tap(handle);
      await tester.pump();
      expect(await EduBoardStore.loadPenCasePosition(), isNull);
      final gesture = await tester.startGesture(tester.getCenter(handle));
      await gesture.moveBy(const Offset(-40, 0));
      await tester.pump();
      await gesture.moveBy(Offset(-size.width, 0));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      final left = tester.getRect(find.byKey(const ValueKey('edu-board-side-pencase')));
      expect(left.left, closeTo(10, 2));
      expect(tester.getRect(find.byType(EduBoardCard)).overlaps(left), isFalse, reason: 'size=$size');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }
  });

  testWidgets('dragging the handle moves the pen case freely in 2D, clamps within bounds, and persists', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _wrap(
        EduBoardPage(
          doc: _sampleDoc(),
          archive: EduBoardArchive(rootDir: () async => throw UnsupportedError('memory')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final penCase = find.byKey(const ValueKey('edu-board-side-pencase'));
    final handle = find.byKey(const ValueKey('side-pencase-drag-handle'));
    expect(handle, findsOneWidget);

    final before = tester.getRect(penCase);
    expect(before.left, greaterThan(900));

    // Drag handle left by 420px and up by 70px into the middle of the screen.
    await tester.drag(handle, const Offset(-420, -70));
    await tester.pumpAndSettle();

    final mid = tester.getRect(penCase);
    expect(mid.left, closeTo(before.left - 420, 24));
    expect(mid.top, lessThan(before.top - 30));

    // Persisted normalized position survives reopening the board.
    final saved = await EduBoardStore.loadPenCasePosition();
    expect(saved, isNotNull);
    expect(saved!.dx, inExclusiveRange(0.35, 0.70));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    await tester.pumpWidget(
      _wrap(
        EduBoardPage(
          doc: _sampleDoc(),
          archive: EduBoardArchive(rootDir: () async => throw UnsupportedError('memory')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final restored = tester.getRect(penCase);
    expect(restored.left, closeTo(mid.left, 4.0));
    expect(restored.top, closeTo(mid.top, 4.0));

    // Drag far beyond the top-left corner: must clamp cleanly inside safe bounds and snap to left edge.
    await tester.drag(handle, const Offset(-900, -500));
    await tester.pumpAndSettle();
    final clamped = tester.getRect(penCase);
    expect(clamped.left, closeTo(10.0, 1.5));
    expect(clamped.top, greaterThanOrEqualTo(74.0));
    expect(clamped.bottom, lessThanOrEqualTo(800.0 - 60.0 + 1.0));

    // Resize viewport: pen case stays cleanly inside the narrower screen.
    tester.view.physicalSize = const Size(360, 640);
    await tester.pumpAndSettle();
    final narrow = tester.getRect(penCase);
    expect(narrow.left, greaterThanOrEqualTo(9.0));
    expect(narrow.right, lessThanOrEqualTo(360.0));
    expect(narrow.top, greaterThanOrEqualTo(74.0));
    expect(narrow.bottom, lessThanOrEqualTo(640.0 - 60.0 + 1.0));

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('dragging horizontally on the pen case body moves it across the screen', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(900, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _wrap(
        EduBoardPage(
          doc: _sampleDoc(),
          archive: EduBoardArchive(rootDir: () async => throw UnsupportedError('memory')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final penCase = find.byKey(const ValueKey('edu-board-side-pencase'));
    final before = tester.getRect(penCase);
    final previous = find.byKey(const ValueKey('edu-board-prev'));
    final dockedX = tester.getCenter(previous).dx;
    await tester.drag(penCase, const Offset(-80, 0));
    await tester.pumpAndSettle();
    final floatingX = tester.getCenter(previous).dx;
    final nearEdge = tester.getRect(penCase);
    expect(before.left - nearEdge.left, inExclusiveRange(16, 110));
    await tester.drag(penCase, const Offset(-300, 0));
    await tester.pumpAndSettle();

    final after = tester.getRect(penCase);
    expect(after.left, closeTo(nearEdge.left - 300, 24));
    expect(floatingX, closeTo(tester.getCenter(previous).dx, 1));
    expect(floatingX, greaterThan(dockedX));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('drag handle is >= 48dp tall, exposes accessible tap reset, and small nudges stay docked without bottom-bar jump', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(900, 760);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _wrap(
        EduBoardPage(
          doc: _sampleDoc(),
          archive: EduBoardArchive(rootDir: () async => throw UnsupportedError('memory')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final penCase = find.byKey(const ValueKey('edu-board-side-pencase'));
    final handle = find.byKey(const ValueKey('side-pencase-drag-handle'));
    final previous = find.byKey(const ValueKey('edu-board-prev'));

    // Handle touch target meets 48dp vertical accessibility bar and exposes SemanticsAction.tap.
    final handleSize = tester.getSize(handle);
    expect(handleSize.height, greaterThanOrEqualTo(48.0));
    expect(handleSize.width, greaterThanOrEqualTo(44.0));
    final semNode = tester.getSemantics(handle);
    final semData = semNode.getSemanticsData();
    expect(semData.label, '调整笔盒位置');
    expect(semData.tooltip, isEmpty);
    expect(semData.hasAction(SemanticsAction.tap), isTrue);

    // A small drag entering active drag within the 16dp edge snap zone must NOT jump
    // the bottom bar mid-drag and must snap cleanly back to the right edge on release.
    final dockedX = tester.getCenter(previous).dx;
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await gesture.moveBy(const Offset(-28, 0));
    await tester.pump();
    expect(tester.getCenter(previous).dx, closeTo(dockedX, 0.5));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.getRect(penCase).right, closeTo(900.0 - 10.0, 1.5));
    expect(tester.getCenter(previous).dx, closeTo(dockedX, 0.5));

    // Drag to mid-screen, then trigger semantic tap action on handle to reset to right-center.
    await tester.drag(handle, const Offset(-380, -60));
    await tester.pumpAndSettle();
    expect(tester.getRect(penCase).right, lessThan(600.0));
    tester.semantics.tap(find.semantics.byLabel('调整笔盒位置'));
    await tester.pumpAndSettle();
    expect(tester.getRect(penCase).right, closeTo(900.0 - 10.0, 1.5));
    expect(await EduBoardStore.loadPenCasePosition(), (dx: 1.0, dy: 0.5));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('safe-area insets, 1.3x textScale, streaming chip, and bottom capsule stay clear of dragged pen case', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      _wrap(
        EduBoardPage(
          doc: _sampleDoc(),
          isStreaming: true,
          archive: EduBoardArchive(rootDir: () async => throw UnsupportedError('memory')),
        ),
        textScale: 1.3,
        padding: const EdgeInsets.only(top: 44, bottom: 34, left: 20, right: 20),
      ),
    );
    await tester.pumpAndSettle();

    final penCase = find.byKey(const ValueKey('edu-board-side-pencase'));
    final handle = find.byKey(const ValueKey('side-pencase-drag-handle'));
    final streamingPill = find.byKey(const ValueKey('edu-board-streaming-pill'));
    final autoplay = find.byKey(const ValueKey('edu-board-autoplay'));

    // Drag hard toward top-left: must respect pad.left + 10 and clear Row-2 streaming pill at 1.3x.
    await tester.drag(handle, const Offset(-500, -500));
    await tester.pumpAndSettle();
    final topLeft = tester.getRect(penCase);
    expect(topLeft.left, closeTo(30.0, 1.5));
    expect(topLeft.top, greaterThanOrEqualTo(tester.getRect(streamingPill).bottom));

    // Drag hard toward bottom-center: must clear the 44dp bottom playback capsule.
    await tester.drag(handle, const Offset(100, 500));
    await tester.pumpAndSettle();
    final bottomPos = tester.getRect(penCase);
    expect(bottomPos.bottom, lessThanOrEqualTo(tester.getRect(autoplay).top));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('mid-drag unmount to ledger-waiting state clears _penCaseDragging and hydrated left dock clears phone card', (
    tester,
  ) async {
    // 1. Pre-seeded left-docked preference hydrates on a 360px phone and clears the focused card.
    SharedPreferences.setMockInitialValues({'edu_board.pencase_pos.v1': '0.0000,0.5000'});
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final archive = EduBoardArchive(rootDir: () async => throw UnsupportedError('memory'));
    await tester.pumpWidget(_wrap(EduBoardPage(doc: _sampleDoc(), archive: archive)));
    await tester.pumpAndSettle();
    final hydratedDock = tester.getRect(find.byKey(const ValueKey('edu-board-side-pencase')));
    expect(hydratedDock.left, closeTo(10.0, 2.0));
    expect(tester.getRect(find.byType(EduBoardCard)).overlaps(hydratedDock), isFalse);

    // 2. Start an active drag, then switch to an assisted step-0 doc awaiting ledger approval
    // (_revealedCount == 0 unmounts the pen case without onPanEnd/onPanCancel).
    final handle = find.byKey(const ValueKey('side-pencase-drag-handle'));
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await gesture.moveBy(const Offset(80, 0));
    await tester.pump();
    AnimatedAlign penAlign() => tester.widget<AnimatedAlign>(
      find.ancestor(
        of: find.byKey(const ValueKey('edu-board-side-pencase')),
        matching: find.byType(AnimatedAlign),
      ),
    );
    expect(penAlign().duration, Duration.zero);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    final study = _PendingStudy(container, 's-drag-unmount');
    final protectedDoc = parseEduBoard(
      '{"id":"protected-drag","title":"闭卷等待","steps":[{"id":"r1","kind":"result","title":"结论","body":"x = 3"}]}',
    )!;
    await tester.pumpWidget(_wrap(EduBoardPage(doc: protectedDoc, study: study, archive: archive)));
    await tester.pump();
    expect(find.byKey(const ValueKey('edu-board-side-pencase')), findsNothing);
    expect(study.writes, hasLength(1));

    // Approve ledger reveal -> pen case remounts with drag state cleanly cleared.
    study.writes.single.complete(true);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu-board-side-pencase')), findsOneWidget);
    expect(penAlign().duration, isNot(Duration.zero));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
