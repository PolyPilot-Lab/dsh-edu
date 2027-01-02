// DSH-EDU Academic Studio visual identity tokens and theme overlay.
//
// Shifts the shell from a developer chat aesthetic into a calm, warm,
// high-contrast personal study studio (ivory paper / ink slate in light mode,
// midnight blue / vivid green in dark mode) while preserving all upstream
// DshColors, DshSurfaces, and DshThemeStyle extensions.

import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../state/edu_desk_theme.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// Eight harmonious notebook-spine hues (light mode) in fixed editorial order:
/// teal, ochre, sage, indigo, terracotta, plum, slate, moss.
const List<Color> eduSubjectSpineLightColors = <Color>[
  Color(0xFF1F5E7A), // teal
  Color(0xFFB8731E), // ochre
  Color(0xFF2B7A5B), // sage
  Color(0xFF3F5296), // indigo
  Color(0xFFB84A39), // terracotta
  Color(0xFF74457A), // plum
  Color(0xFF4E6070), // slate
  Color(0xFF587439), // moss
];

/// Eight harmonious notebook-spine hues (dark chalk-slate mode) matching
/// [eduSubjectSpineLightColors] in order.
const List<Color> eduSubjectSpineDarkColors = <Color>[
  Color(0xFF6EC2E0), // teal
  Color(0xFFE5B367), // ochre
  Color(0xFF78CFA3), // sage
  Color(0xFF95A9F0), // indigo
  Color(0xFFEC9182), // terracotta
  Color(0xFFCE9BD4), // plum
  Color(0xFF9BB0C2), // slate
  Color(0xFFA6C97D), // moss
];

/// Returns one of 8 harmonious notebook-spine hues (teal, ochre, sage, indigo,
/// terracotta, plum, slate, moss) for [index], wrapping cleanly for any integer.
Color eduSubjectSpineColor(int index, {bool dark = false}) {
  final palette = dark ? eduSubjectSpineDarkColors : eduSubjectSpineLightColors;
  return palette[index % palette.length];
}

/// Stable notebook-spine hue derived from a subject name via FNV-1a hashing.
Color eduSubjectSpineColorFor(String subject, {bool dark = false}) =>
    eduSubjectSpineColor(DshColors.identityIndex(subject, eduSubjectSpineLightColors.length), dark: dark);

/// Academic Studio palette tokens for light warm ivory paper and dark
/// chalk-slate study surfaces.
@immutable
class EduStudioPalette extends ThemeExtension<EduStudioPalette> {
  const EduStudioPalette({
    required this.brightness,
    this.variant = EduDeskTheme.neon,
    this.paper = EduPaper.amber,
    required this.canvas,
    required this.canvasBottom,
    required this.card,
    required this.surfaceLow,
    required this.surfaceContainer,
    required this.surfaceHigh,
    required this.surfaceHighest,
    required this.ink,
    required this.inkSecondary,
    required this.inkTertiary,
    required this.inkDisabled,
    required this.accent,
    required this.onAccent,
    required this.accentContainer,
    required this.onAccentContainer,
    required this.mastery,
    required this.onMastery,
    required this.masteryContainer,
    required this.onMasteryContainer,
    required this.teacherRed,
    required this.onTeacherRed,
    required this.teacherRedContainer,
    required this.onTeacherRedContainer,
    required this.amber,
    required this.onAmber,
    required this.amberContainer,
    required this.onAmberContainer,
    required this.hairline,
    required this.outline,
    required this.codeWellBg,
    required this.codeWellHeader,
    required this.codeWellBorder,
    required this.userBubble,
    required this.onUserBubble,
  });

  final Brightness brightness;
  final EduDeskTheme variant;
  final EduPaper paper;

  /// The three green night palettes share the supplied dark green mark.
  String get iconAsset {
    final name = brightness == Brightness.dark
        ? (variant == EduDeskTheme.soft ? 'Moonlight' : 'Neon')
        : switch (paper) {
            EduPaper.amber => 'Amber',
            EduPaper.lilac => 'Lilac',
            EduPaper.blue => 'Mist',
            EduPaper.olive => 'Olive',
          };
    return 'assets/desk/icons/$name';
  }

  /// Primary paper / chalk-slate canvas.
  final Color canvas;

  /// Subtle lower gradient stop for the study backdrop.
  final Color canvasBottom;

  /// Crisp desk card sitting atop [canvas].
  final Color card;

  final Color surfaceLow;
  final Color surfaceContainer;
  final Color surfaceHigh;
  final Color surfaceHighest;

  /// Primary editorial ink.
  final Color ink;

  /// Secondary prose / metadata ink.
  final Color inkSecondary;

  /// Quiet tertiary caption ink (still WCAG AA >= 4.5:1 on [canvas] & [card]).
  final Color inkTertiary;

  /// Decorative / disabled ink.
  final Color inkDisabled;

  /// Scholarly primary accent (teal-blue in light, chalk sage in dark).
  final Color accent;
  final Color onAccent;
  final Color accentContainer;
  final Color onAccentContainer;

  /// Mastery / independent-pass emerald.
  final Color mastery;
  final Color onMastery;
  final Color masteryContainer;
  final Color onMasteryContainer;

  /// Teacher red pen / chalk coral for corrections, warnings, and guard alerts.
  final Color teacherRed;
  final Color onTeacherRed;
  final Color teacherRedContainer;
  final Color onTeacherRedContainer;

  /// Warm amber for assisted items, hints, and pending review marks.
  final Color amber;
  final Color onAmber;
  final Color amberContainer;
  final Color onAmberContainer;

  /// Subtle paper / chalk hairline border.
  final Color hairline;

  /// Interactive control border (WCAG non-text contrast >= 3:1).
  final Color outline;

  /// Quiet well for formulas, snippets, or expandable study tool details.
  final Color codeWellBg;
  final Color codeWellHeader;
  final Color codeWellBorder;

  /// Soft student message bubble tint.
  final Color userBubble;
  final Color onUserBubble;

  bool get isDark => brightness == Brightness.dark;

  Color get boardPaper => isDark ? Color.lerp(canvas, card, 0.42)! : card;
  Color get boardGrid => Color.lerp(boardPaper, ink, isDark ? 0.15 : 0.13)!;

  Color get searchIcon => isDark ? accent : mastery;

  GlassStyle get searchStyle {
    final fill = Color.lerp(isDark ? surfaceContainer : card, accent, isDark ? 0.10 : 0.09)!;
    return GlassStyle(
      fill: fill,
      fallbackFill: fill,
      hairline: Color.lerp(hairline, accent, 0.32)!,
      rim: Colors.transparent,
      hairlineWidth: 1,
    );
  }

  /// Warm ivory paper & scholarly ink studio palette.
  static const light = EduStudioPalette(
    brightness: Brightness.light,
    canvas: Color(0xFFFAF8F3),
    canvasBottom: Color(0xFFF3EFE6),
    card: Color(0xFFFFFFFF),
    surfaceLow: Color(0xFFF6F3EC),
    surfaceContainer: Color(0xFFEFEAE0),
    surfaceHigh: Color(0xFFE6E0D3),
    surfaceHighest: Color(0xFFDDD6C7),
    ink: Color(0xFF1D242B),
    inkSecondary: Color(0xFF47525C),
    inkTertiary: Color(0xFF5E6973),
    inkDisabled: Color(0xFF9BA1A8),
    accent: Color(0xFF1F5E7A),
    onAccent: Color(0xFFFFFFFF),
    accentContainer: Color(0xFFDCECF2),
    onAccentContainer: Color(0xFF10374A),
    mastery: Color(0xFF2B7A5B),
    onMastery: Color(0xFFFFFFFF),
    masteryContainer: Color(0xFFD9EFE4),
    onMasteryContainer: Color(0xFF133E2C),
    teacherRed: Color(0xFFC93B2B),
    onTeacherRed: Color(0xFFFFFFFF),
    teacherRedContainer: Color(0xFFFCE3E0),
    onTeacherRedContainer: Color(0xFF6D1B12),
    amber: Color(0xFFC77D1A),
    onAmber: Color(0xFFFFFFFF),
    amberContainer: Color(0xFFFAEBD2),
    onAmberContainer: Color(0xFF5B3507),
    hairline: Color(0xFFDFD9CC),
    outline: Color(0xFF7B766C),
    codeWellBg: Color(0xFFF0ECE2),
    codeWellHeader: Color(0xFFE8E2D6),
    codeWellBorder: Color(0xFFDAD3C4),
    userBubble: Color(0xFFE4EDF1),
    onUserBubble: Color(0xFF1D242B),
  );

  /// Midnight blue and green studio palette for late-night study.
  static const dark = EduStudioPalette(
    brightness: Brightness.dark,
    canvas: Color(0xFF071820),
    canvasBottom: Color(0xFF020A12),
    card: Color(0xFF112833),
    surfaceLow: Color(0xFF0B1E28),
    surfaceContainer: Color(0xFF112833),
    surfaceHigh: Color(0xFF1A3540),
    surfaceHighest: Color(0xFF25434D),
    ink: Color(0xFFF0F6F7),
    inkSecondary: Color(0xFFCCDADE),
    inkTertiary: Color(0xFFA6B9C1),
    inkDisabled: Color(0xFF697D87),
    accent: Color(0xFF30FF91),
    onAccent: Color(0xFF031A19),
    accentContainer: Color(0xFF143C3A),
    onAccentContainer: Color(0xFFD8FFF2),
    mastery: Color(0xFF52F6B5),
    onMastery: Color(0xFF031A19),
    masteryContainer: Color(0xFF114036),
    onMasteryContainer: Color(0xFFCDFFEA),
    teacherRed: Color(0xFFFF7A6B),
    onTeacherRed: Color(0xFF3A0E0A),
    teacherRedContainer: Color(0xFF4E2421),
    onTeacherRedContainer: Color(0xFFFFD8D3),
    amber: Color(0xFFE9B462),
    onAmber: Color(0xFF2D1B04),
    amberContainer: Color(0xFF46351A),
    onAmberContainer: Color(0xFFFBE3B8),
    hairline: Color(0xFF29404A),
    outline: Color(0xFF688692),
    codeWellBg: Color(0xFF06131D),
    codeWellHeader: Color(0xFF0B202B),
    codeWellBorder: Color(0xFF203C46),
    userBubble: Color(0xFF103639),
    onUserBubble: Color(0xFFF0F6F7),
  );

  // Keep the sampled paper and switch colors. Solid actions need a darker
  // shade of the same hue to carry light text, even on the blue and olive papers.
  static EduStudioPalette forPaper(EduPaper paper) {
    final bg = paper.background;
    final (ink, accent, onAccent, foreground) = switch (paper) {
      EduPaper.amber => const (Color(0xFF3D2D21), Color(0xFFAF3A03), Color(0xFFFFF6DA), Color(0xFF662A0C)),
      EduPaper.lilac => const (Color(0xFF3B3045), Color(0xFF76568F), Color(0xFFFFF8FF), Color(0xFF513465)),
      EduPaper.blue => const (Color(0xFF2C344D), Color(0xFF475FC7), Color(0xFFF8FAFF), Color(0xFF293B7C)),
      EduPaper.olive => const (Color(0xFF2D3724), Color(0xFF5B700E), Color(0xFFFCFBE6), Color(0xFF3A4910)),
    };
    Color shade(Color color, double amount) => Color.lerp(color, Colors.black, amount)!;
    final card = Color.lerp(bg, Colors.white, 0.39)!;
    final container = Color.lerp(card, paper.accent, 0.17)!;
    final edge = Color.lerp(bg, ink, 0.13)!;
    return light.copyWith(
      paper: paper,
      canvas: bg,
      canvasBottom: bg,
      card: card,
      surfaceLow: Color.lerp(bg, card, 0.64),
      surfaceContainer: shade(bg, 0.035),
      surfaceHigh: shade(bg, 0.065),
      surfaceHighest: shade(bg, 0.11),
      ink: ink,
      inkSecondary: Color.lerp(ink, bg, 0.13),
      inkTertiary: Color.lerp(ink, bg, 0.18),
      inkDisabled: Color.lerp(ink, bg, 0.55),
      accent: accent,
      onAccent: onAccent,
      accentContainer: container,
      onAccentContainer: foreground,
      mastery: accent,
      onMastery: card,
      masteryContainer: container,
      onMasteryContainer: foreground,
      teacherRed: accent,
      onTeacherRed: card,
      teacherRedContainer: container,
      onTeacherRedContainer: foreground,
      amber: accent,
      onAmber: card,
      amberContainer: container,
      onAmberContainer: foreground,
      hairline: edge,
      outline: Color.lerp(ink, bg, 0.45),
      codeWellBg: shade(bg, 0.03),
      codeWellHeader: shade(bg, 0.07),
      codeWellBorder: edge,
      userBubble: container,
      onUserBubble: ink,
    );
  }

  static EduStudioPalette resolve(Brightness brightness, EduDeskTheme variant, {EduPaper paper = EduPaper.amber}) {
    if (brightness == Brightness.light) return forPaper(paper);
    return switch (variant) {
      EduDeskTheme.neon => dark,
      EduDeskTheme.soft => dark.copyWith(
        variant: variant,
        canvas: const Color(0xFF132433),
        canvasBottom: const Color(0xFF0C1521),
        card: const Color(0xFF1C3040),
        surfaceLow: const Color(0xFF152431),
        surfaceContainer: const Color(0xFF1C3040),
        surfaceHigh: const Color(0xFF283F50),
        surfaceHighest: const Color(0xFF364E62),
        hairline: const Color(0xFF354C5C),
        accent: const Color(0xFF93D8DF),
        onAccent: const Color(0xFF092733),
        accentContainer: const Color(0xFF204254),
        onAccentContainer: const Color(0xFFD6F3FA),
        mastery: const Color(0xFF94D4BD),
        userBubble: const Color(0xFF213E50),
      ),
      EduDeskTheme.bamboo => dark.copyWith(
        variant: variant,
        canvas: const Color(0xFF0A251D),
        canvasBottom: const Color(0xFF031412),
        card: const Color(0xFF102F25),
        surfaceLow: const Color(0xFF0B211B),
        surfaceContainer: const Color(0xFF123127),
        surfaceHigh: const Color(0xFF204537),
        surfaceHighest: const Color(0xFF2D5346),
        hairline: const Color(0xFF345446),
        ink: const Color(0xFFECF6E9),
        inkSecondary: const Color(0xFFBFD2C4),
        inkTertiary: const Color(0xFF98B7A5),
        accent: const Color(0xFFA9DFA1),
        onAccent: const Color(0xFF0B291C),
        accentContainer: const Color(0xFF28543A),
        onAccentContainer: const Color(0xFFD6F4CE),
        mastery: const Color(0xFFA9DFA1),
        userBubble: const Color(0xFF214836),
      ),

      EduDeskTheme.classic => dark.copyWith(
        variant: variant,
        canvas: const Color(0xFF141D1A),
        canvasBottom: const Color(0xFF101815),
        card: const Color(0xFF1B2823),
        surfaceLow: const Color(0xFF18241F),
        surfaceContainer: const Color(0xFF202F29),
        surfaceHigh: const Color(0xFF273932),
        surfaceHighest: const Color(0xFF2F443C),
        hairline: const Color(0xFF2D4038),
        ink: const Color(0xFFECF3EE),
        inkSecondary: const Color(0xFFB7C7BE),
        inkTertiary: const Color(0xFF92A89C),
        accent: const Color(0xFF78CFA3),
        onAccent: const Color(0xFF0E291D),
        accentContainer: const Color(0xFF1F4033),
        onAccentContainer: const Color(0xFFCBEFD9),
        mastery: const Color(0xFF78CFA3),
        userBubble: const Color(0xFF1F3930),
      ),
    };
  }

  static EduStudioPalette forBrightness(Brightness brightness) => brightness == Brightness.dark ? dark : light;

  /// Resolves the active [EduStudioPalette] from [ThemeData], gracefully
  /// falling back to [light] or [dark] when [applyEduStudioTheme] is not active.
  static EduStudioPalette of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<EduStudioPalette>() ?? forBrightness(theme.brightness);
  }

  @override
  EduStudioPalette copyWith({
    Brightness? brightness,
    EduDeskTheme? variant,
    EduPaper? paper,
    Color? canvas,
    Color? canvasBottom,
    Color? card,
    Color? surfaceLow,
    Color? surfaceContainer,
    Color? surfaceHigh,
    Color? surfaceHighest,
    Color? ink,
    Color? inkSecondary,
    Color? inkTertiary,
    Color? inkDisabled,
    Color? accent,
    Color? onAccent,
    Color? accentContainer,
    Color? onAccentContainer,
    Color? mastery,
    Color? onMastery,
    Color? masteryContainer,
    Color? onMasteryContainer,
    Color? teacherRed,
    Color? onTeacherRed,
    Color? teacherRedContainer,
    Color? onTeacherRedContainer,
    Color? amber,
    Color? onAmber,
    Color? amberContainer,
    Color? onAmberContainer,
    Color? hairline,
    Color? outline,
    Color? codeWellBg,
    Color? codeWellHeader,
    Color? codeWellBorder,
    Color? userBubble,
    Color? onUserBubble,
  }) => EduStudioPalette(
    brightness: brightness ?? this.brightness,
    variant: variant ?? this.variant,
    paper: paper ?? this.paper,
    canvas: canvas ?? this.canvas,
    canvasBottom: canvasBottom ?? this.canvasBottom,
    card: card ?? this.card,
    surfaceLow: surfaceLow ?? this.surfaceLow,
    surfaceContainer: surfaceContainer ?? this.surfaceContainer,
    surfaceHigh: surfaceHigh ?? this.surfaceHigh,
    surfaceHighest: surfaceHighest ?? this.surfaceHighest,
    ink: ink ?? this.ink,
    inkSecondary: inkSecondary ?? this.inkSecondary,
    inkTertiary: inkTertiary ?? this.inkTertiary,
    inkDisabled: inkDisabled ?? this.inkDisabled,
    accent: accent ?? this.accent,
    onAccent: onAccent ?? this.onAccent,
    accentContainer: accentContainer ?? this.accentContainer,
    onAccentContainer: onAccentContainer ?? this.onAccentContainer,
    mastery: mastery ?? this.mastery,
    onMastery: onMastery ?? this.onMastery,
    masteryContainer: masteryContainer ?? this.masteryContainer,
    onMasteryContainer: onMasteryContainer ?? this.onMasteryContainer,
    teacherRed: teacherRed ?? this.teacherRed,
    onTeacherRed: onTeacherRed ?? this.onTeacherRed,
    teacherRedContainer: teacherRedContainer ?? this.teacherRedContainer,
    onTeacherRedContainer: onTeacherRedContainer ?? this.onTeacherRedContainer,
    amber: amber ?? this.amber,
    onAmber: onAmber ?? this.onAmber,
    amberContainer: amberContainer ?? this.amberContainer,
    onAmberContainer: onAmberContainer ?? this.onAmberContainer,
    hairline: hairline ?? this.hairline,
    outline: outline ?? this.outline,
    codeWellBg: codeWellBg ?? this.codeWellBg,
    codeWellHeader: codeWellHeader ?? this.codeWellHeader,
    codeWellBorder: codeWellBorder ?? this.codeWellBorder,
    userBubble: userBubble ?? this.userBubble,
    onUserBubble: onUserBubble ?? this.onUserBubble,
  );

  @override
  EduStudioPalette lerp(EduStudioPalette? other, double t) {
    if (other is! EduStudioPalette) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return EduStudioPalette(
      brightness: t < 0.5 ? brightness : other.brightness,
      variant: t < 0.5 ? variant : other.variant,
      paper: t < 0.5 ? paper : other.paper,
      canvas: mix(canvas, other.canvas),
      canvasBottom: mix(canvasBottom, other.canvasBottom),
      card: mix(card, other.card),
      surfaceLow: mix(surfaceLow, other.surfaceLow),
      surfaceContainer: mix(surfaceContainer, other.surfaceContainer),
      surfaceHigh: mix(surfaceHigh, other.surfaceHigh),
      surfaceHighest: mix(surfaceHighest, other.surfaceHighest),
      ink: mix(ink, other.ink),
      inkSecondary: mix(inkSecondary, other.inkSecondary),
      inkTertiary: mix(inkTertiary, other.inkTertiary),
      inkDisabled: mix(inkDisabled, other.inkDisabled),
      accent: mix(accent, other.accent),
      onAccent: mix(onAccent, other.onAccent),
      accentContainer: mix(accentContainer, other.accentContainer),
      onAccentContainer: mix(onAccentContainer, other.onAccentContainer),
      mastery: mix(mastery, other.mastery),
      onMastery: mix(onMastery, other.onMastery),
      masteryContainer: mix(masteryContainer, other.masteryContainer),
      onMasteryContainer: mix(onMasteryContainer, other.onMasteryContainer),
      teacherRed: mix(teacherRed, other.teacherRed),
      onTeacherRed: mix(onTeacherRed, other.onTeacherRed),
      teacherRedContainer: mix(teacherRedContainer, other.teacherRedContainer),
      onTeacherRedContainer: mix(onTeacherRedContainer, other.onTeacherRedContainer),
      amber: mix(amber, other.amber),
      onAmber: mix(onAmber, other.onAmber),
      amberContainer: mix(amberContainer, other.amberContainer),
      onAmberContainer: mix(onAmberContainer, other.onAmberContainer),
      hairline: mix(hairline, other.hairline),
      outline: mix(outline, other.outline),
      codeWellBg: mix(codeWellBg, other.codeWellBg),
      codeWellHeader: mix(codeWellHeader, other.codeWellHeader),
      codeWellBorder: mix(codeWellBorder, other.codeWellBorder),
      userBubble: mix(userBubble, other.userBubble),
      onUserBubble: mix(onUserBubble, other.onUserBubble),
    );
  }
}

/// Applies the DSH-EDU Academic Studio visual overlay onto [base].
///
/// Preserves all [DshColors], [DshSurfaces], and [DshThemeStyle] extensions
/// (as well as any additional custom extensions on [base]) so every existing
/// widget continues working without modification while gaining warm ivory paper
/// / deep chalk-slate surfaces, scholarly accents, crisp hairlines, and calm
/// editorial typography.
ThemeData applyEduStudioTheme(
  ThemeData base, {
  EduDeskTheme variant = EduDeskTheme.neon,
  EduPaper paper = EduPaper.amber,
}) {
  final isDark = base.brightness == Brightness.dark;
  final palette = EduStudioPalette.resolve(base.brightness, variant, paper: paper);
  final classic = variant == EduDeskTheme.classic;
  final bamboo = variant == EduDeskTheme.bamboo;
  final soft = variant == EduDeskTheme.soft;

  final scheme = base.colorScheme.copyWith(
    brightness: palette.brightness,
    primary: palette.accent,
    onPrimary: palette.onAccent,
    primaryContainer: palette.accentContainer,
    onPrimaryContainer: palette.onAccentContainer,
    secondary: isDark ? const Color(0xFFC0C7C3) : palette.mastery,
    onSecondary: isDark ? const Color(0xFF14211C) : palette.card,
    secondaryContainer: isDark ? palette.surfaceHigh : palette.accentContainer,
    onSecondaryContainer: palette.ink,
    tertiary: palette.mastery,
    onTertiary: palette.onMastery,
    tertiaryContainer: palette.masteryContainer,
    onTertiaryContainer: palette.onMasteryContainer,
    error: palette.teacherRed,
    onError: palette.onTeacherRed,
    errorContainer: palette.teacherRedContainer,
    onErrorContainer: palette.onTeacherRedContainer,
    surface: palette.canvas,
    onSurface: palette.ink,
    onSurfaceVariant: palette.inkSecondary,
    surfaceDim: isDark ? palette.canvasBottom : palette.surfaceHighest,
    surfaceBright: isDark ? palette.surfaceHighest : palette.card,
    surfaceContainerLowest: isDark ? palette.codeWellBg : palette.card,
    surfaceContainerLow: palette.surfaceLow,
    surfaceContainer: palette.surfaceContainer,
    surfaceContainerHigh: palette.surfaceHigh,
    surfaceContainerHighest: palette.surfaceHighest,
    surfaceTint: Colors.transparent,
    inverseSurface: isDark ? const Color(0xFFEBF2ED) : palette.ink,
    onInverseSurface: isDark ? const Color(0xFF071820) : palette.card,
    inversePrimary: isDark ? EduStudioPalette.light.accent : palette.accentContainer,
    outline: palette.outline,
    outlineVariant: palette.hairline,
    shadow: isDark ? const Color(0xFF010813) : const Color(0xFF1C2329),
    scrim: isDark ? const Color(0xFF000000) : const Color(0xFF141B21),
  );

  final existingColors = base.extension<DshColors>() ?? (isDark ? DshColors.dark : DshColors.light);
  final studioColors = existingColors.copyWith(
    textTertiary: palette.inkTertiary,
    textDisabled: palette.inkDisabled,
    success: palette.mastery,
    onSuccess: palette.onMastery,
    successContainer: palette.masteryContainer,
    onSuccessContainer: palette.onMasteryContainer,
    warning: palette.amber,
    onWarning: palette.onAmber,
    warningContainer: palette.amberContainer,
    onWarningContainer: palette.onAmberContainer,
    danger: palette.teacherRed,
    onDanger: palette.onTeacherRed,
    dangerContainer: palette.teacherRedContainer,
    onDangerContainer: palette.onTeacherRedContainer,
    info: isDark ? palette.accent : palette.mastery,
    infoContainer: palette.accentContainer,
    onInfoContainer: palette.onAccentContainer,
    diffHunkFg: palette.inkSecondary,
    codeWellBg: palette.codeWellBg,
    codeWellHeader: palette.codeWellHeader,
    codeWellFg: palette.ink,
    codeWellBorder: palette.codeWellBorder,
    lineNumberFg: palette.inkDisabled,
  );

  final existingSurfaces = base.extension<DshSurfaces>();
  final accentPreset = existingSurfaces?.accent ?? AppAccent.mist;
  final blurEnabled = existingSurfaces?.blurEnabled ?? true;
  final baseSurfaces =
      existingSurfaces ??
      (isDark
          ? DshSurfaces.dark(accentPreset, blurEnabled: blurEnabled)
          : DshSurfaces.light(accentPreset, blurEnabled: blurEnabled));
  final shadowInk = isDark ? const Color(0xFF010813) : const Color(0xFF1B232A);
  final rim = isDark ? palette.ink.withValues(alpha: 0.05) : Colors.white.withValues(alpha: 0.88);
  final studioSurfaces = baseSurfaces.copyWith(
    backdropTop: palette.canvas,
    backdropBottom: palette.canvasBottom,
    glowPrimary: !isDark
        ? Colors.transparent
        : classic
        ? palette.accent.withValues(alpha: 0.10)
        : bamboo
        ? const Color(0x594D9853)
        : soft
        ? const Color(0x454281AA)
        : const Color(0x501B697B),
    glowSecondary: !isDark
        ? Colors.transparent
        : classic
        ? palette.amber.withValues(alpha: 0.07)
        : bamboo
        ? const Color(0x43297752)
        : soft
        ? const Color(0x393B858A)
        : const Color(0x45149472),
    userBubble: palette.userBubble,
    onUserBubble: palette.onUserBubble,
    scrim: shadowInk.withValues(alpha: isDark ? 0.50 : 0.28),
    chrome: GlassStyle(
      fill: (isDark ? palette.surfaceContainer : palette.card).withValues(alpha: isDark ? 0.66 : 0.88),
      fallbackFill: isDark ? palette.surfaceContainer : palette.card,
      hairline: palette.hairline,
      hairlineWidth: 0.75,
      rim: rim,
      blurSigma: 16,
      saturation: 1.08,
      shadows: [
        BoxShadow(
          color: shadowInk.withValues(alpha: isDark ? 0.025 : 0.03),
          blurRadius: 3,
          offset: const Offset(0, 1),
        ),
      ],
    ),
    sheet: GlassStyle(
      fill: (isDark ? palette.card : palette.canvas).withValues(alpha: isDark ? 0.94 : 0.95),
      fallbackFill: isDark ? palette.card : palette.canvas,
      hairline: palette.hairline,
      hairlineWidth: 0.75,
      rim: rim,
      blurSigma: 20,
      saturation: 1.08,
      shadows: [
        BoxShadow(
          color: shadowInk.withValues(alpha: isDark ? 0.36 : 0.08),
          blurRadius: 24,
          offset: const Offset(0, 8),
        ),
      ],
    ),
    card: GlassStyle(
      fill: isDark ? palette.card : palette.card.withValues(alpha: 0.92),
      fallbackFill: palette.card,
      hairline: palette.hairline,
      hairlineWidth: 0.75,
      rim: rim.withValues(alpha: isDark ? 0.04 : 0.75),
    ),
    pill: GlassStyle(
      fill: isDark ? palette.surfaceContainer : palette.surfaceLow,
      fallbackFill: isDark ? palette.surfaceContainer : palette.surfaceLow,
      hairline: palette.hairline,
      hairlineWidth: 0.75,
      rim: rim.withValues(alpha: isDark ? 0.04 : 0.70),
    ),
  );

  final existingStyle = base.extension<DshThemeStyle>() ?? const DshThemeStyle();
  final studioStyle = existingStyle.copyWith(
    animateGlow: isDark && !classic && ui.ImageFilter.isShaderFilterSupported,
    bambooLight: isDark && !classic
        ? (bamboo
              ? const Color(0xFFC8F2A5)
              : soft
              ? const Color(0xFFA2D6FF)
              : const Color(0xFF80F3B5))
        : null,
    backdropGrain: isDark && !classic ? const Color(0x07C4E9FF) : null,
    link: isDark ? palette.accent : palette.mastery,
    heading: palette.ink,
    rule: palette.hairline,
    composerFill: isDark ? palette.card.withValues(alpha: 0.76) : palette.card,
    composerBorder: palette.hairline,
    sendButton: palette.accent,
    onSendButton: palette.onAccent,
    inlineCodeBg: palette.codeWellBg,
    inlineCodeFg: palette.ink,
  );

  // Calm editorial typography: comfortable reading line-height and warm ink.
  // Outfit covers Latin only. Retain the host platform's CJK and emoji families.
  TextTheme withOutfit(TextTheme text) => text.apply(
    fontFamily: 'Outfit',
    fontFamilyFallback: [?text.bodyMedium?.fontFamily, ...?text.bodyMedium?.fontFamilyFallback],
  );
  final baseText = withOutfit(base.textTheme);
  final studioText = baseText
      .copyWith(
        displaySmall: baseText.displaySmall?.copyWith(height: 1.32, letterSpacing: -0.2),
        headlineMedium: baseText.headlineMedium?.copyWith(height: 1.32, letterSpacing: -0.15),
        headlineSmall: baseText.headlineSmall?.copyWith(height: 1.36),
        titleLarge: baseText.titleLarge?.copyWith(height: 1.42),
        titleMedium: baseText.titleMedium?.copyWith(height: 1.48),
        bodyLarge: baseText.bodyLarge?.copyWith(height: 1.70),
        bodyMedium: baseText.bodyMedium?.copyWith(height: 1.58),
        bodySmall: baseText.bodySmall?.copyWith(height: 1.52),
      )
      .apply(bodyColor: palette.ink, displayColor: palette.ink);

  final lightKnob = isDark ? scheme.onSurface : palette.inkSecondary;
  final knobBlends = contrastRatio(lightKnob, scheme.primary) < 2.2;
  final onKnob = !isDark
      ? (paper == EduPaper.amber || paper == EduPaper.lilac ? palette.canvas : palette.ink)
      : knobBlends
      ? scheme.onPrimary
      : lightKnob;
  final checkOn = !isDark
      ? (onKnob == palette.canvas ? palette.mastery : palette.canvas)
      : knobBlends
      ? scheme.primary
      : scheme.inversePrimary;
  final popupFill = isDark ? palette.surfaceHigh : palette.card;

  return base.copyWith(
    brightness: palette.brightness,
    colorScheme: scheme,
    primaryColor: isDark ? base.primaryColor : palette.accent,
    // Leave FilledButton's colors to Material so tonal and disabled variants
    // use their own roles instead of inheriting a solid primary fill.
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        elevation: 0,
        backgroundColor: palette.card,
        foregroundColor: palette.ink,
        shape: const RoundedRectangleBorder(borderRadius: AppShape.radiusMd),
      ).merge(base.elevatedButtonTheme.style),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: palette.ink,
        side: BorderSide(color: palette.hairline),
        shape: const RoundedRectangleBorder(borderRadius: AppShape.radiusMd),
      ).merge(base.outlinedButtonTheme.style),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: isDark ? palette.accent : palette.mastery,
        shape: const RoundedRectangleBorder(borderRadius: AppShape.radiusMd),
      ).merge(base.textButtonTheme.style),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: palette.inkSecondary).merge(base.iconButtonTheme.style),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        backgroundColor: palette.surfaceLow,
        foregroundColor: palette.inkSecondary,
        selectedBackgroundColor: palette.accentContainer,
        selectedForegroundColor: palette.onAccentContainer,
        side: BorderSide.none,
        shape: const RoundedRectangleBorder(borderRadius: AppShape.radiusMd),
      ).merge(base.segmentedButtonTheme.style),
    ),
    searchBarTheme: base.searchBarTheme.copyWith(
      backgroundColor: WidgetStatePropertyAll(palette.card),
      shape: const WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: AppShape.radiusMd)),
      hintStyle: WidgetStatePropertyAll(studioText.bodyMedium?.copyWith(color: palette.inkTertiary)),
    ),
    badgeTheme: base.badgeTheme.copyWith(backgroundColor: palette.accent, textColor: palette.onAccent),
    expansionTileTheme: base.expansionTileTheme.copyWith(
      iconColor: palette.inkSecondary,
      collapsedIconColor: palette.inkSecondary,
    ),
    scaffoldBackgroundColor: palette.canvas,
    canvasColor: palette.canvas,
    dividerColor: palette.hairline,
    textTheme: studioText,
    primaryTextTheme: withOutfit(base.primaryTextTheme),
    iconTheme: IconThemeData(color: palette.inkSecondary, size: 22),
    splashColor: palette.accent.withValues(alpha: 0.08),
    highlightColor: palette.accent.withValues(alpha: 0.04),
    hoverColor: palette.ink.withValues(alpha: 0.04),
    focusColor: palette.accent.withValues(alpha: isDark ? 0.20 : 0.12),
    appBarTheme: base.appBarTheme.copyWith(
      backgroundColor: Colors.transparent,
      foregroundColor: palette.ink,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: studioText.titleMedium?.copyWith(fontSize: 17, color: palette.ink),
      systemOverlayStyle: dshSystemOverlay(palette.brightness),
    ),
    cardTheme: base.cardTheme.copyWith(
      color: studioSurfaces.card.fill,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: AppShape.outlined(palette.hairline, radius: AppShape.md, width: 0.75),
    ),
    dividerTheme: DividerThemeData(color: palette.hairline, thickness: 0.5, space: 1),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      filled: true,
      fillColor: palette.card,
      border: OutlineInputBorder(
        borderRadius: AppShape.radiusMd,
        borderSide: BorderSide(color: palette.outline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: AppShape.radiusMd,
        borderSide: BorderSide(color: palette.hairline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: AppShape.radiusMd,
        borderSide: BorderSide(color: palette.accent, width: 1.5),
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: AppShape.radiusMd,
        borderSide: BorderSide(color: palette.hairline),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: AppShape.radiusMd,
        borderSide: BorderSide(color: palette.teacherRed),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: AppShape.radiusMd,
        borderSide: BorderSide(color: palette.teacherRed, width: 1.5),
      ),
      hintStyle: TextStyle(color: palette.inkTertiary),
      labelStyle: TextStyle(color: palette.inkSecondary),
      floatingLabelStyle: TextStyle(color: isDark ? palette.accent : palette.mastery),
      helperStyle: TextStyle(color: palette.inkTertiary),
      prefixIconColor: palette.inkSecondary,
      suffixIconColor: palette.inkSecondary,
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: studioSurfaces.pill.fill,
      selectedColor: palette.accentContainer,
      checkmarkColor: palette.onAccentContainer,
      side: BorderSide.none,
      shape: const RoundedRectangleBorder(borderRadius: AppShape.radiusMd),
      labelStyle: studioText.labelMedium?.copyWith(color: palette.ink),
      secondaryLabelStyle: studioText.labelMedium?.copyWith(color: palette.onAccentContainer),
    ),
    dialogTheme: base.dialogTheme.copyWith(
      backgroundColor: popupFill,
      surfaceTintColor: Colors.transparent,
      barrierColor: studioSurfaces.scrim,
      shape: AppShape.outlined(palette.hairline, radius: AppShape.xl, width: 0.75),
      titleTextStyle: studioText.headlineSmall,
      contentTextStyle: studioText.bodyMedium?.copyWith(color: palette.inkSecondary),
    ),
    bottomSheetTheme: base.bottomSheetTheme.copyWith(
      backgroundColor: studioSurfaces.sheet.fallbackFill,
      modalBackgroundColor: studioSurfaces.sheet.fallbackFill,
      surfaceTintColor: Colors.transparent,
      modalBarrierColor: studioSurfaces.scrim,
      dragHandleColor: palette.inkSecondary.withValues(alpha: 0.35),
    ),
    snackBarTheme: base.snackBarTheme.copyWith(
      backgroundColor: scheme.inverseSurface,
      contentTextStyle: studioText.bodyMedium?.copyWith(color: scheme.onInverseSurface),
      actionTextColor: scheme.inversePrimary,
    ),
    progressIndicatorTheme: base.progressIndicatorTheme.copyWith(
      color: palette.accent,
      linearTrackColor: palette.accent.withValues(alpha: 0.16),
      circularTrackColor: palette.accent.withValues(alpha: 0.16),
      stopIndicatorColor: palette.accent,
    ),
    switchTheme: SwitchThemeData(
      thumbIcon: WidgetStateProperty.resolveWith(
        (states) => Icon(
          AppIcons.selected,
          size: 14,
          color: states.contains(WidgetState.selected)
              ? checkOn.withValues(alpha: states.contains(WidgetState.disabled) ? 0.5 : 1)
              : Colors.transparent,
        ),
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      trackColor: WidgetStateProperty.resolveWith((states) {
        final disabled = states.contains(WidgetState.disabled);
        if (states.contains(WidgetState.selected)) {
          return (isDark ? scheme.primary : paper.accent).withValues(alpha: disabled ? 0.38 : 1);
        }
        return scheme.onSurface.withValues(alpha: disabled ? 0.09 : 0.22);
      }),
      thumbColor: WidgetStateProperty.resolveWith((states) {
        final knob = states.contains(WidgetState.selected) ? onKnob : lightKnob;
        if (!states.contains(WidgetState.disabled)) return knob;
        return knob.withValues(alpha: isDark ? 0.5 : 0.8);
      }),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: palette.accent,
      selectionColor: palette.accent.withValues(alpha: isDark ? 0.30 : 0.22),
      selectionHandleColor: palette.accent,
    ),
    extensions: [
      for (final ext in base.extensions.values)
        if (ext is! DshColors && ext is! DshSurfaces && ext is! DshThemeStyle && ext is! EduStudioPalette) ext,
      studioColors,
      studioSurfaces,
      studioStyle,
      palette,
    ],
  );
}
