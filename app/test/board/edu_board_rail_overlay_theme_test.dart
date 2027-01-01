import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/ui/board/edu_board_hero_tile.dart';
import 'package:dsh_app/ui/common/app_dialog.dart';
import 'package:dsh_app/ui/common/app_sheet.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('eduBoardRailTheme overlay & popup sub-themes', () {
    test('light base + chalkboard surface harmonizes all overlay themes to dark chalkboard polarity', () {
      final rail = eduBoardRailTheme(buildLightTheme(), EduBoardSurface.chalkboard);

      expect(rail.brightness, Brightness.dark);
      expect(rail.dialogTheme.backgroundColor!.computeLuminance(), lessThan(0.15));
      expect(rail.dialogTheme.titleTextStyle!.color!.computeLuminance(), greaterThan(0.65));
      expect(rail.bottomSheetTheme.backgroundColor!.computeLuminance(), lessThan(0.15));
      expect(rail.bottomSheetTheme.modalBackgroundColor!.computeLuminance(), lessThan(0.15));
      expect(rail.popupMenuTheme.color!.computeLuminance(), lessThan(0.15));
      expect(rail.popupMenuTheme.textStyle!.color!.computeLuminance(), greaterThan(0.65));
      final menuBg = rail.menuTheme.style!.backgroundColor!.resolve(const <WidgetState>{});
      expect(menuBg!.computeLuminance(), lessThan(0.15));
      expect(rail.listTileTheme.titleTextStyle!.color!.computeLuminance(), greaterThan(0.65));
      expect(rail.snackBarTheme.backgroundColor!.computeLuminance(), greaterThan(0.65));
      expect(rail.snackBarTheme.contentTextStyle!.color!.computeLuminance(), lessThan(0.15));
      final tooltipDeco = rail.tooltipTheme.decoration! as BoxDecoration;
      expect(tooltipDeco.color!.computeLuminance(), greaterThan(0.65));
      expect(rail.tooltipTheme.textStyle!.color!.computeLuminance(), lessThan(0.15));
    });

    test('dark base + whiteboard/gridPaper surfaces harmonize all overlay themes to light polarity', () {
      for (final surface in [EduBoardSurface.whiteboard, EduBoardSurface.gridPaper]) {
        final rail = eduBoardRailTheme(buildDarkTheme(), surface);

        expect(rail.brightness, Brightness.light);
        expect(rail.dialogTheme.backgroundColor!.computeLuminance(), greaterThan(0.85));
        expect(rail.dialogTheme.titleTextStyle!.color!.computeLuminance(), lessThan(0.15));
        expect(rail.bottomSheetTheme.backgroundColor!.computeLuminance(), greaterThan(0.85));
        expect(rail.bottomSheetTheme.modalBackgroundColor!.computeLuminance(), greaterThan(0.85));
        expect(rail.popupMenuTheme.color!.computeLuminance(), greaterThan(0.85));
        expect(rail.popupMenuTheme.textStyle!.color!.computeLuminance(), lessThan(0.15));
        final menuBg = rail.menuTheme.style!.backgroundColor!.resolve(const <WidgetState>{});
        expect(menuBg!.computeLuminance(), greaterThan(0.85));
        expect(rail.listTileTheme.titleTextStyle!.color!.computeLuminance(), lessThan(0.15));
      }
    });

    test('ThemeData.lerp between base theme and every board surface succeeds without inherit mismatch', () {
      for (final base in [buildLightTheme(), buildDarkTheme()]) {
        for (final surface in EduBoardSurface.values) {
          final rail = eduBoardRailTheme(base, surface);
          expect(() => ThemeData.lerp(base, rail, 0.5), returnsNormally);
          expect(() => ThemeData.lerp(rail, base, 0.5), returnsNormally);
        }
      }
    });

    testWidgets('showAppSheet and showAppDialog opened from chalkboard rail render dark surface, not white', (
      tester,
    ) async {
      final lightBase = buildLightTheme();
      final chalkRail = eduBoardRailTheme(lightBase, EduBoardSurface.chalkboard);
      late BuildContext railContext;

      await tester.pumpWidget(
        MaterialApp(
          theme: lightBase,
          home: Theme(
            data: chalkRail,
            child: Builder(
              builder: (ctx) {
                railContext = ctx;
                return const Scaffold(body: SizedBox.shrink());
              },
            ),
          ),
        ),
      );

      // 1. Opaque bottom sheet opened from chalkboard rail keeps chalkboard dark surface.
      Color? sheetBgInRoute;
      Color? listTileColorInRoute;
      showAppSheet<void>(
        railContext,
        glass: false,
        builder: (ctx) {
          sheetBgInRoute = Theme.of(ctx).bottomSheetTheme.modalBackgroundColor;
          listTileColorInRoute = Theme.of(ctx).listTileTheme.titleTextStyle?.color;
          return const SizedBox(height: 120, child: ListTile(title: Text('黑板菜单项')));
        },
      );
      await tester.pumpAndSettle();

      expect(find.text('黑板菜单项'), findsOneWidget);
      expect(sheetBgInRoute!.computeLuminance(), lessThan(0.15));
      expect(listTileColorInRoute!.computeLuminance(), greaterThan(0.65));

      Navigator.of(railContext).pop();
      await tester.pumpAndSettle();

      // 2. Dialog opened from chalkboard rail keeps chalkboard dark background + light text.
      Color? dialogBgInRoute;
      Color? dialogTitleColorInRoute;
      showAppDialog<void>(
        context: railContext,
        builder: (ctx) {
          dialogBgInRoute = Theme.of(ctx).dialogTheme.backgroundColor;
          dialogTitleColorInRoute = Theme.of(ctx).dialogTheme.titleTextStyle?.color;
          return const AlertDialog(title: Text('黑板确认框'), content: Text('正文可读'));
        },
      );
      await tester.pumpAndSettle();

      expect(find.text('黑板确认框'), findsOneWidget);
      expect(dialogBgInRoute!.computeLuminance(), lessThan(0.15));
      expect(dialogTitleColorInRoute!.computeLuminance(), greaterThan(0.65));
    });
  });
}
