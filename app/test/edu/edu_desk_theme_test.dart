import 'package:dsh_app/state/edu_desk_theme.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:dsh_app/ui/theme/glow_motion.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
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
      expect(scheme.primary.toARGB32(), accent);
      expect(theme.switchTheme.trackColor!.resolve({WidgetState.selected}), scheme.primary);

      expect(contrastRatio(scheme.onPrimary, scheme.primary), greaterThanOrEqualTo(4.5));
      expect(contrastRatio(scheme.onPrimaryContainer, scheme.primaryContainer), greaterThanOrEqualTo(4.5));
      expect(contrastRatio(scheme.onSurfaceVariant, scheme.surface), greaterThanOrEqualTo(4.5));
      expect(contrastRatio(theme.extension<DshColors>()!.textTertiary, scheme.surface), greaterThanOrEqualTo(4.5));
    }
  });

  test('a new selection takes priority over restoration and survives restart', () async {
    SharedPreferences.setMockInitialValues({'edu_desk_theme': 'neon'});
    final session = ProviderContainer();
    addTearDown(session.dispose);
    expect(session.read(eduDeskThemeProvider), EduDeskTheme.soft);
    await session.read(eduDeskThemeProvider.notifier).select(EduDeskTheme.classic);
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
