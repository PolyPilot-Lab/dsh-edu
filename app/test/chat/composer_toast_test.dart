import 'dart:async';

import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/ui/board/edu_board_hero_tile.dart';
import 'package:dsh_app/ui/chat/composer_toast.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/foundation.dart';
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
      final themes = <({String name, ThemeData theme, bool expectDark, bool expectGreen})>[
        (name: 'light', theme: buildLightTheme(), expectDark: false, expectGreen: false),
        (name: 'dark', theme: buildDarkTheme(), expectDark: true, expectGreen: false),
        (
          name: 'chalkboard',
          theme: eduBoardRailTheme(buildDarkTheme(), EduBoardSurface.chalkboard),
          expectDark: true,
          expectGreen: true,
        ),
        (
          name: 'whiteboard',
          theme: eduBoardRailTheme(buildLightTheme(), EduBoardSurface.whiteboard),
          expectDark: false,
          expectGreen: false,
        ),
        (
          name: 'gridPaper',
          theme: eduBoardRailTheme(buildLightTheme(), EduBoardSurface.gridPaper),
          expectDark: false,
          expectGreen: false,
        ),
      ];

      final duration = composerCornerNoticeDuration('已放进输入框');
      expect(duration.inMilliseconds, inInclusiveRange(1500, 3000));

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
        } else {
          expect(fill.computeLuminance(), greaterThan(0.70), reason: '${entry.name} popup must stay light-toned');
        }
        if (entry.expectGreen) {
          expect(fill.g, greaterThan(fill.r), reason: '${entry.name} popup must carry chalkboard green tint');
        }

        // Remains visible before expiry, then auto-dismisses by deadline.
        await tester.pump(const Duration(milliseconds: 500));
        expect(popupFinder, findsOneWidget);
        await tester.pump(duration);
        expect(popupFinder, findsNothing);
      }
    });

    testWidgets('explicit theme override tints popup independently of outer MaterialApp theme', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showComposerCornerToast(
                  context,
                  '已放进输入框',
                  theme: eduBoardRailTheme(buildDarkTheme(), EduBoardSurface.chalkboard),
                ),
                child: const Text('show'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('show'));
      await tester.pumpAndSettle();

      final fill = tester.widget<Material>(find.byKey(composerCornerNoticeKey)).color!;
      expect(fill.computeLuminance(), lessThan(0.25));
      expect(fill.g, greaterThan(fill.r));
      dismissComposerCornerToast();
      await tester.pump();
    });

    testWidgets('respects overlay right safe-area padding even when caller MediaQuery strips it', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(844, 390);
      tester.view.padding = const FakeViewPadding(left: 48, right: 48);
      tester.view.viewPadding = const FakeViewPadding(left: 48, right: 48);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => MediaQuery(
                // Simulate AdaptiveScaffold(rightEdge: false) trimming caller padding.
                data: MediaQuery.of(context).copyWith(padding: EdgeInsets.zero),
                child: Builder(
                  builder: (inner) => TextButton(
                    onPressed: () => showComposerCornerToast(inner, '已放进输入框'),
                    child: const Text('show'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('show'));
      await tester.pumpAndSettle();

      final popupRect = tester.getRect(find.byKey(composerCornerNoticeKey));
      expect(popupRect.right, moreOrLessEquals(844 - 48 - 16, epsilon: 1));
      dismissComposerCornerToast();
      await tester.pump();
    });

    testWidgets('honors explicit rightOffset and maxWidth constraints', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 800);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      final context = tester.element(find.byType(Scaffold));
      showComposerCornerToast(
        context,
        '一条很长很长很长很长需要被窄分栏宽度约束折行的提示文字',
        topOffset: 72,
        rightOffset: 376,
        maxWidth: 180,
      );
      await tester.pumpAndSettle();

      final popupRect = tester.getRect(find.byKey(composerCornerNoticeKey));
      expect(popupRect.top, moreOrLessEquals(72, epsilon: 1));
      expect(popupRect.right, moreOrLessEquals(1200 - 376, epsilon: 1));
      expect(popupRect.width, lessThanOrEqualTo(180 + 0.5));
      dismissComposerCornerToast();
      await tester.pump();
    });

    testWidgets('reuses and disposes CurvedAnimation across rebuilds without leaking', (tester) async {
      final inset = ValueNotifier<double>(0);
      addTearDown(inset.dispose);
      await tester.pumpWidget(
        ValueListenableBuilder<double>(
          valueListenable: inset,
          builder: (context, bottom, _) => MaterialApp(
            builder: (ctx, child) => MediaQuery(
              data: MediaQuery.of(ctx).copyWith(size: const Size(390, 844), viewInsets: EdgeInsets.only(bottom: bottom)),
              child: child!,
            ),
            home: const Scaffold(),
          ),
        ),
      );

      final created = <CurvedAnimation>{};
      final disposed = <CurvedAnimation>{};
      void onAlloc(ObjectEvent event) {
        final obj = event.object;
        if (obj is! CurvedAnimation) return;
        if (event is ObjectCreated) created.add(obj);
        if (event is ObjectDisposed && created.contains(obj)) disposed.add(obj);
      }

      FlutterMemoryAllocations.instance.addListener(onAlloc);
      addTearDown(() => FlutterMemoryAllocations.instance.removeListener(onAlloc));

      final context = tester.element(find.byType(Scaffold));
      final handle = showComposerCornerToast(context, '已放进输入框')!;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));

      final fadeFinder = find.ancestor(of: find.byKey(composerCornerNoticeKey), matching: find.byType(FadeTransition));
      final firstOpacity = tester.widget<FadeTransition>(fadeFinder.first).opacity as CurvedAnimation;
      expect(created, contains(firstOpacity));
      final countAfterMount = created.length;

      for (final next in [50.0, 120.0, 220.0, 300.0]) {
        inset.value = next;
        await tester.pump();
      }

      expect(identical(tester.widget<FadeTransition>(fadeFinder.first).opacity, firstOpacity), isTrue);
      expect(created.length, countAfterMount, reason: 'rebuilds must not allocate new CurvedAnimation instances');
      expect(firstOpacity.isDisposed, isFalse);

      handle.dismiss();
      await tester.pump();
      expect(firstOpacity.isDisposed, isTrue);
      expect(disposed, created, reason: 'every created CurvedAnimation must be disposed on dismiss');
    });

    testWidgets('disableAnimations renders immediately without entry transitions and expires cleanly', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          builder: (ctx, child) => MediaQuery(
            data: MediaQuery.of(ctx).copyWith(size: const Size(390, 844), disableAnimations: true),
            child: child!,
          ),
          home: const Scaffold(),
        ),
      );
      final context = tester.element(find.byType(Scaffold));
      showComposerCornerToast(context, '已放进输入框');
      await tester.pump();

      expect(find.byKey(composerCornerNoticeKey), findsOneWidget);
      final popupSlide = find.ancestor(
        of: find.byKey(composerCornerNoticeKey),
        matching: find.byType(SlideTransition),
      );
      expect(popupSlide, findsNothing);

      await tester.pump(composerCornerNoticeDuration('已放进输入框'));
      expect(find.byKey(composerCornerNoticeKey), findsNothing);
    });

    testWidgets('synchronous and erroring dismissOn streams clean up without leaking listeners', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      final context = tester.element(find.byType(Scaffold));

      late final StreamController<void> syncController;
      syncController = StreamController<void>(
        sync: true,
        onListen: () => syncController.add(null),
      );
      addTearDown(syncController.close);
      showComposerCornerToast(context, 'sync-dismiss', dismissOn: syncController.stream);
      await tester.pump();
      expect(find.byKey(composerCornerNoticeKey), findsNothing);
      expect(syncController.hasListener, isFalse);

      final errController = StreamController<void>.broadcast();
      addTearDown(errController.close);
      showComposerCornerToast(context, 'err-dismiss', dismissOn: errController.stream);
      await tester.pump();
      expect(find.byKey(composerCornerNoticeKey), findsOneWidget);
      expect(errController.hasListener, isTrue);

      errController.addError(StateError('mux error'));
      await tester.pump();
      expect(find.byKey(composerCornerNoticeKey), findsNothing);
      expect(errController.hasListener, isFalse);
    });

    testWidgets('separate Overlays manage independent corner notices', (tester) async {
      final firstKey = GlobalKey();
      final secondKey = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          home: Row(
            children: [
              Expanded(
                child: Overlay(
                  initialEntries: [
                    OverlayEntry(builder: (_) => SizedBox.expand(key: firstKey)),
                  ],
                ),
              ),
              Expanded(
                child: Overlay(
                  initialEntries: [
                    OverlayEntry(builder: (_) => SizedBox.expand(key: secondKey)),
                  ],
                ),
              ),
            ],
          ),
        ),
      );

      showComposerCornerToast(firstKey.currentContext!, 'first-overlay');
      showComposerCornerToast(secondKey.currentContext!, 'second-overlay');
      await tester.pump();
      expect(find.text('first-overlay'), findsOneWidget);
      expect(find.text('second-overlay'), findsOneWidget);

      showComposerCornerToast(firstKey.currentContext!, 'first-replaced');
      await tester.pump();
      expect(find.text('first-overlay'), findsNothing);
      expect(find.text('first-replaced'), findsOneWidget);
      expect(find.text('second-overlay'), findsOneWidget);

      dismissComposerCornerToast();
      await tester.pump();
      expect(find.byKey(composerCornerNoticeKey), findsNothing);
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
