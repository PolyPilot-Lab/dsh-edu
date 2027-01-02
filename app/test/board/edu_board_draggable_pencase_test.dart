import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrap(Widget child) => ProviderScope(
  child: MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('zh'),
    theme: buildLightTheme(),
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
}
