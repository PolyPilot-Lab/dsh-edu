import 'dart:async';

import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/ui/board/edu_board_hero_tile.dart';
import 'package:dsh_app/ui/chat/composer_toast.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pumpPage(WidgetTester tester, {VoidCallback? onAction}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating)),
      home: Scaffold(
        body: Builder(
          builder: (context) => Column(
            children: [
              Expanded(
                child: Center(
                  child: TextButton(
                    onPressed: () => showComposerToast(
                      context,
                      'Inserted',
                      composerHeight: 120,
                      actionLabel: onAction == null ? null : 'Return',
                      onAction: onAction,
                    ),
                    child: const Text('go'),
                  ),
                ),
              ),
              const SizedBox(height: 120, child: TextField()),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('go'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a plain composer toast clears the input and dismisses on tap', (tester) async {
    await _pumpPage(tester);
    final card = find.descendant(of: find.byType(SnackBar), matching: find.byType(Material)).first;
    final rect = tester.getRect(card);
    expect(rect.bottom, lessThan(tester.getRect(find.byType(TextField)).top));
    await tester.tapAt(rect.bottomRight - const Offset(2, 2));
    await tester.pump();
    expect(find.byType(SnackBar), findsNothing);
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isTrue);
  });

  testWidgets('the input remains tappable while a composer toast is visible', (tester) async {
    await _pumpPage(tester);
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isTrue);
    expect(find.byType(SnackBar), findsOneWidget);
  });

  testWidgets('a composer action keeps its duration and still runs', (tester) async {
    var actions = 0;
    await _pumpPage(tester, onAction: () => actions++);
    final bar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(bar.duration, composerToastActionDuration);
    expect(bar.persist, isFalse);
    await tester.tap(find.text('Return'));
    await tester.pumpAndSettle();
    expect(actions, 1);
    expect(find.byType(SnackBar), findsNothing);
  });

  group('showComposerCornerToast', () {
    tearDown(dismissComposerCornerToast);

    testWidgets('anchors at top-right with active environment color (never white inverseSurface) in light/dark/chalkboard', (
      tester,
    ) async {
      final themes = <({String name, ThemeData theme, bool expectDark})>[
        (name: 'light', theme: buildLightTheme(), expectDark: false),
        (name: 'dark', theme: buildDarkTheme(), expectDark: true),
        (name: 'chalkboard', theme: eduBoardRailTheme(buildDarkTheme(), EduBoardSurface.chalkboard), expectDark: true),
        (name: 'whiteboard', theme: eduBoardRailTheme(buildLightTheme(), EduBoardSurface.whiteboard), expectDark: false),
      ];

      for (final entry in themes) {
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('corner-toast-${entry.name}'),
            theme: entry.theme,
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    onPressed: () => showComposerCornerToast(context, '已放进输入框', topOffset: 64),
                    child: const Text('show'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('show'));
        await tester.pumpAndSettle();

        expect(find.byType(SnackBar), findsNothing, reason: '${entry.name} should not use SnackBar banner');
        final popupFinder = find.byKey(composerCornerNoticeKey);
        expect(popupFinder, findsOneWidget);
        expect(find.text('已放进输入框'), findsOneWidget);

        final popupRect = tester.getRect(popupFinder);
        final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
        expect(popupRect.top, moreOrLessEquals(64, epsilon: 1));
        expect(popupRect.right, moreOrLessEquals(screen.width - 16, epsilon: 1));
        expect(popupRect.width, lessThan(screen.width * 0.5), reason: 'compact popup, not full-width banner');

        final material = tester.widget<Material>(popupFinder);
        final fill = material.color!;
        expect(fill, isNot(Colors.white), reason: '${entry.name} popup must not be stark white');
        expect(fill, isNot(entry.theme.colorScheme.inverseSurface), reason: '${entry.name} must not invert');
        if (entry.expectDark) {
          expect(fill.computeLuminance(), lessThan(0.25), reason: '${entry.name} popup must stay dark-toned');
        }

        // Auto-dismisses after composerCornerNoticeDuration.
        await tester.pump(composerCornerNoticeDuration('已放进输入框') + const Duration(milliseconds: 20));
        expect(popupFinder, findsNothing);
      }
    });

    testWidgets('same-frame replacement removes the unmounted entry and expires cleanly', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      final context = tester.element(find.byType(Scaffold));
      final changes = StreamController<void>.broadcast();
      addTearDown(changes.close);
      final first = showComposerCornerToast(context, 'first', dismissOn: changes.stream);
      showComposerCornerToast(context, 'second', dismissOn: changes.stream);
      first!.dismiss();
      await tester.pump();

      expect(find.text('first'), findsNothing);
      expect(find.text('second'), findsOneWidget);
      expect(changes.hasListener, isTrue);
      await tester.pump(composerCornerNoticeDuration('second'));
      expect(find.byKey(composerCornerNoticeKey), findsNothing);
      expect(changes.hasListener, isFalse);
    });

    testWidgets('replaces previous notice without stacking and dismisses immediately on tap', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildDarkTheme(),
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TextButton(
                    onPressed: () => showComposerCornerToast(context, '第一条提示'),
                    child: const Text('first'),
                  ),
                  TextButton(
                    onPressed: () => showComposerCornerToast(context, '已放进输入框'),
                    child: const Text('second'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('first'));
      await tester.pumpAndSettle();
      expect(find.text('第一条提示'), findsOneWidget);

      await tester.tap(find.text('second'));
      await tester.pumpAndSettle();
      expect(find.text('第一条提示'), findsNothing);
      expect(find.text('已放进输入框'), findsOneWidget);
      expect(find.byKey(composerCornerNoticeKey), findsOneWidget);

      await tester.tap(find.byKey(composerCornerNoticeKey));
      await tester.pump();
      expect(find.byKey(composerCornerNoticeKey), findsNothing);
    });
  });
}
