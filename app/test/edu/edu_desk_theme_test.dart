import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/state/edu_desk_theme.dart';
import 'package:dsh_app/ui/board/edu_board_hero_tile.dart';
import 'package:dsh_app/ui/board/edu_closed_book_gate.dart';
import 'package:dsh_app/ui/edu/edu_sprint_bar.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:dsh_app/ui/theme/glow_motion.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final paper in EduPaper.values) {
    testWidgets('resume and selected confidence use readable text on ${paper.name}', (tester) async {
      final theme = applyEduStudioTheme(buildLightTheme(), paper: paper);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: ListView(
              children: [
                EduSprintBar(
                  state: const EduSprintSessionState(
                    subject: '数学',
                    totalMinutes: 10,
                    remainingSeconds: 58,
                    currentIndex: 0,
                    totalQuestions: 3,
                    paused: true,
                  ),
                  onTogglePause: () {},
                ),
                const EduClosedBookGatePanel(
                  task: EduClosedBookTask(
                    variantKey: 'v',
                    originalKey: 'o',
                    stem: '1+1',
                    kind: EduVariantKind.choice,
                    options: ['1', '2'],
                    correctOptionIndex: 1,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      final button = tester.widget<OutlinedButton>(find.byKey(const ValueKey('edu-sprint-bar-pause')));
      final style = button.style!;
      void check(Color text, Color fill) {
        expect(text, theme.colorScheme.onPrimaryContainer);
        expect(fill, theme.colorScheme.primaryContainer);
        expect(contrastRatio(text, fill), greaterThanOrEqualTo(4.5));
      }

      check(style.foregroundColor!.resolve({})!, style.backgroundColor!.resolve({})!);
      final sure = find.byKey(const ValueKey('edu-closed-book-conf-sure'));
      await tester.ensureVisible(sure);
      await tester.tap(sure);
      await tester.pumpAndSettle();
      final label = tester.widget<Text>(find.text('有把握'));
      final fill = tester.widget<Material>(find.descendant(of: sure, matching: find.byType(Material)).first);
      check(label.style!.color!, fill.color!);
    });
  }

  testWidgets('board preview, grid and split rail follow all eight desk palettes', (tester) async {
    final backgrounds = <int>{};
    for (final theme in [
      for (final variant in EduDeskTheme.values) applyEduStudioTheme(buildDarkTheme(), variant: variant),
      for (final paper in EduPaper.values) applyEduStudioTheme(buildLightTheme(), paper: paper),
    ]) {
      final studio = theme.extension<EduStudioPalette>()!;
      final surface = studio.isDark ? EduBoardSurface.chalkboard : EduBoardSurface.whiteboard;
      await tester.pumpWidget(Theme(data: theme, child: const SizedBox()));
      final tile = EduBoardTilePalette.forContext(tester.element(find.byType(SizedBox)), surface);
      expect(tile.boardBg, studio.boardPaper);
      expect(tile.gridColor, studio.boardGrid);
      expect(contrastRatio(tile.inkPrimary, tile.boardBg), greaterThanOrEqualTo(7));
      expect(eduBoardRailTheme(theme, surface).colorScheme.primary, studio.accent);
      backgrounds.add(tile.boardBg.toARGB32());
    }
    expect(backgrounds, hasLength(8));
  });

  testWidgets('glow drifts, follows the pointer through a button and releases on exit', (tester) async {
    final motion = GlowMotion(vsync: tester, seconds: 9);
    addTearDown(motion.dispose);
    motion.setActive(true);
    const size = Size(200, 100);
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox.fromSize(
            size: size,
            child: GlowMotion.track(motion, FilledButton(onPressed: () => taps++, child: const Text('open'))),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(motion.clock.value, greaterThan(0));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    final button = find.byType(FilledButton);
    await mouse.moveTo(tester.getCenter(button));
    await tester.pump(const Duration(milliseconds: 600));
    expect(motion.follow(Offset.zero, size, 1).dx, closeTo(100, 2));
    await tester.tap(button);
    expect(taps, 1);
    await mouse.moveTo(Offset.zero);
    await tester.pump(const Duration(milliseconds: 800));
    expect(motion.follow(Offset.zero, size, 1).distance, lessThan(1));
    motion.setActive(false);
    expect(motion.clock.isAnimating, isFalse);
  });

  test('desk typography and launcher assets follow all eight palettes', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final light = buildLightTheme();
    final dark = buildDarkTheme();
    final themes = <ThemeData, String>{
      applyEduStudioTheme(dark, variant: EduDeskTheme.soft): 'Moonlight',
      applyEduStudioTheme(dark, variant: EduDeskTheme.neon): 'Neon',
      applyEduStudioTheme(dark, variant: EduDeskTheme.bamboo): 'Neon',
      applyEduStudioTheme(dark, variant: EduDeskTheme.classic): 'Neon',
      applyEduStudioTheme(light, paper: EduPaper.amber): 'Amber',
      applyEduStudioTheme(light, paper: EduPaper.lilac): 'Lilac',
      applyEduStudioTheme(light, paper: EduPaper.blue): 'Mist',
      applyEduStudioTheme(light, paper: EduPaper.olive): 'Olive',
    };
    for (final entry in themes.entries) {
      final theme = entry.key;
      final palette = theme.extension<EduStudioPalette>()!;
      expect(palette.iconAsset, 'assets/desk/icons/${entry.value}');
      expect(theme.textTheme.bodyMedium!.fontFamily, 'Outfit');
      expect(theme.textTheme.labelLarge!.fontFamily, 'Outfit');
      expect(theme.primaryTextTheme.titleMedium!.fontFamily, 'Outfit');
      for (final ext in ['ico', 'png']) {
        expect((await rootBundle.load('${palette.iconAsset}.$ext')).lengthInBytes, greaterThan(0));
      }
    }
  });

  test('bamboo lighting follows the selected dark desk', () {
    final dark = buildDarkTheme();
    final soft = applyEduStudioTheme(dark, variant: EduDeskTheme.soft);
    final neon = applyEduStudioTheme(dark, variant: EduDeskTheme.neon);
    final classic = applyEduStudioTheme(dark, variant: EduDeskTheme.classic);
    Color? tint(ThemeData theme) => theme.extension<DshThemeStyle>()?.bambooLight;
    expect(tint(soft)!.b, greaterThan(tint(soft)!.g));
    expect(tint(neon)!.g, greaterThan(tint(neon)!.b));
    final bamboo = applyEduStudioTheme(dark, variant: EduDeskTheme.bamboo);
    expect(tint(bamboo), const Color(0xFFC8F2A5));
    expect(tint(classic), isNull);
    for (final paper in EduPaper.values) {
      expect(tint(applyEduStudioTheme(buildLightTheme(), paper: paper)), isNull);
    }
  });

  test('desk search follows all palettes with readable labels and icons', () {
    final palettes = [
      for (final paper in EduPaper.values) EduStudioPalette.forPaper(paper),
      for (final variant in EduDeskTheme.values) EduStudioPalette.resolve(Brightness.dark, variant),
    ];
    expect(palettes.map((p) => p.searchStyle.fill.toARGB32()).toSet(), hasLength(palettes.length));
    for (final p in palettes) {
      expect(contrastRatio(p.inkSecondary, p.searchStyle.fill), greaterThanOrEqualTo(4.5));
      expect(contrastRatio(p.searchIcon, p.searchStyle.fill), greaterThanOrEqualTo(3));
    }
  });

  test('light palettes keep sampled backgrounds, controls and readable labels', () {
    final base = buildLightTheme();
    const expected = [
      (0xFFF2E5BC, 0xFFAF3A03),
      (0xFFF2E9E1, 0xFF907AA9),
      (0xFFE6E9EF, 0xFF7287FD),
      (0xFFEFEBD4, 0xFF8DA101),
    ];
    for (final (i, paper) in EduPaper.values.indexed) {
      final (background, accent) = expected[i];
      final theme = applyEduStudioTheme(base, paper: paper);
      final surfaces = theme.extension<DshSurfaces>()!;
      expect(surfaces.backdropTop.toARGB32(), background);
      expect(surfaces.backdropBottom.toARGB32(), background);
      expect(surfaces.glowPrimary.a, 0);
      expect(surfaces.glowSecondary.a, 0);
      final scheme = theme.colorScheme;
      expect(theme.switchTheme.trackColor!.resolve({WidgetState.selected})!.toARGB32(), accent);
      expect(contrastRatio(scheme.primary, scheme.surface), greaterThanOrEqualTo(4.5));
      expect(contrastRatio(scheme.onPrimary, scheme.primary), greaterThanOrEqualTo(5));
      expect(contrastRatio(scheme.onPrimaryContainer, scheme.primaryContainer), greaterThanOrEqualTo(6));
      expect(contrastRatio(scheme.onSurface, scheme.surface), greaterThanOrEqualTo(8));

      expect(contrastRatio(scheme.onSurfaceVariant, scheme.surface), greaterThanOrEqualTo(4.5));
      expect(contrastRatio(theme.extension<DshColors>()!.textTertiary, scheme.surface), greaterThanOrEqualTo(4.5));
    }
  });

  test('a new selection takes priority over restoration and survives restart', () async {
    SharedPreferences.setMockInitialValues({'edu_desk_theme': 'neon'});
    final session = ProviderContainer();
    addTearDown(session.dispose);
    expect(session.read(eduDeskThemeProvider), EduDeskTheme.soft);
    final desk = session.read(eduDeskThemeProvider.notifier);
    await Future.wait([
      desk.select(EduDeskTheme.neon),
      desk.select(EduDeskTheme.bamboo),
      desk.select(EduDeskTheme.classic),
    ]);
    expect(session.read(eduDeskThemeProvider), EduDeskTheme.classic);
    await session.read(eduPaperProvider.notifier).select(EduPaper.olive);
    final restarted = ProviderContainer();
    addTearDown(restarted.dispose);
    restarted.read(eduDeskThemeProvider);
    restarted.read(eduPaperProvider);
    await Future<void>.delayed(Duration.zero);
    expect(restarted.read(eduPaperProvider), EduPaper.olive);
    expect(restarted.read(eduDeskThemeProvider), EduDeskTheme.classic);
  });
}
