// DSH-EDU Academic Studio visual identity tokens and theme overlay.
//
// Shifts the shell from a developer chat aesthetic into a calm, warm,
// high-contrast personal study studio (ivory paper / ink slate in light mode,
// deep chalk-slate / sage in dark mode) while preserving all upstream
// DshColors, DshSurfaces, and DshThemeStyle extensions.

import 'package:flutter/material.dart';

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

  /// Deep chalk-slate & sage studio palette for late-night study.
  static const dark = EduStudioPalette(
    brightness: Brightness.dark,
    canvas: Color(0xFF141D1A),
    canvasBottom: Color(0xFF101815),
    card: Color(0xFF1B2823),
    surfaceLow: Color(0xFF18241F),
    surfaceContainer: Color(0xFF202F29),
    surfaceHigh: Color(0xFF273932),
    surfaceHighest: Color(0xFF2F443C),
    ink: Color(0xFFECF3EE),
    inkSecondary: Color(0xFFB7C7BE),
    inkTertiary: Color(0xFF92A89C),
    inkDisabled: Color(0xFF5B7166),
    accent: Color(0xFF78CFA3),
    onAccent: Color(0xFF0E291D),
    accentContainer: Color(0xFF1F4033),
    onAccentContainer: Color(0xFFCBEFD9),
    mastery: Color(0xFF78CFA3),
    onMastery: Color(0xFF0E291D),
    masteryContainer: Color(0xFF1E3E30),
    onMasteryContainer: Color(0xFFC9F0DB),
    teacherRed: Color(0xFFFF7A6B),
    onTeacherRed: Color(0xFF3A0E0A),
    teacherRedContainer: Color(0xFF4E2421),
    onTeacherRedContainer: Color(0xFFFFD8D3),
    amber: Color(0xFFE9B462),
    onAmber: Color(0xFF2D1B04),
    amberContainer: Color(0xFF46351A),
    onAmberContainer: Color(0xFFFBE3B8),
    hairline: Color(0xFF2D4038),
    outline: Color(0xFF6A8076),
    codeWellBg: Color(0xFF0F1714),
    codeWellHeader: Color(0xFF15201C),
    codeWellBorder: Color(0xFF2A3B34),
    userBubble: Color(0xFF1F3930),
    onUserBubble: Color(0xFFECF3EE),
  );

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
ThemeData applyEduStudioTheme(ThemeData base) {
  final isDark = base.brightness == Brightness.dark;
  final palette = EduStudioPalette.forBrightness(base.brightness);

  final scheme = base.colorScheme.copyWith(
    brightness: palette.brightness,
    primary: palette.accent,
    onPrimary: palette.onAccent,
    primaryContainer: palette.accentContainer,
    onPrimaryContainer: palette.onAccentContainer,
    secondary: isDark ? const Color(0xFFA9BFB3) : const Color(0xFF4F606D),
    onSecondary: isDark ? const Color(0xFF14211C) : const Color(0xFFFFFFFF),
    secondaryContainer: isDark ? const Color(0xFF23352E) : const Color(0xFFE7E2D6),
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
    inverseSurface: isDark ? const Color(0xFFEBF2ED) : const Color(0xFF212930),
    onInverseSurface: isDark ? const Color(0xFF141D1A) : const Color(0xFFFAF8F3),
    inversePrimary: isDark ? EduStudioPalette.light.accent : EduStudioPalette.dark.accent,
    outline: palette.outline,
    outlineVariant: palette.hairline,
    shadow: isDark ? const Color(0xFF040A08) : const Color(0xFF1C2329),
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
    // Keep light warning ink readable on warm ivory while exposing exact #C77D1A in EduStudioPalette.amber.
    warning: isDark ? palette.amber : const Color(0xFF9E610E),
    onWarning: palette.onAmber,
    warningContainer: palette.amberContainer,
    onWarningContainer: palette.onAmberContainer,
    danger: palette.teacherRed,
    onDanger: palette.onTeacherRed,
    dangerContainer: palette.teacherRedContainer,
    onDangerContainer: palette.onTeacherRedContainer,
    info: palette.accent,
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
  final shadowInk = isDark ? const Color(0xFF040A08) : const Color(0xFF1B232A);
  final rim = isDark ? palette.accent.withValues(alpha: 0.12) : Colors.white.withValues(alpha: 0.88);
  final studioSurfaces = baseSurfaces.copyWith(
    backdropTop: palette.canvas,
    backdropBottom: palette.canvasBottom,
    glowPrimary: palette.accent.withValues(alpha: isDark ? 0.10 : 0.08),
    glowSecondary: palette.amber.withValues(alpha: isDark ? 0.07 : 0.07),
    userBubble: palette.userBubble,
    onUserBubble: palette.onUserBubble,
    scrim: shadowInk.withValues(alpha: isDark ? 0.50 : 0.28),
    chrome: GlassStyle(
      fill: (isDark ? palette.surfaceContainer : palette.card).withValues(alpha: isDark ? 0.86 : 0.88),
      fallbackFill: isDark ? palette.surfaceContainer : palette.card,
      hairline: palette.hairline,
      hairlineWidth: 0.75,
      rim: rim,
      blurSigma: 16,
      saturation: 1.08,
      shadows: [
        BoxShadow(
          color: shadowInk.withValues(alpha: isDark ? 0.30 : 0.06),
          blurRadius: 18,
          offset: const Offset(0, 6),
        ),
        BoxShadow(
          color: shadowInk.withValues(alpha: isDark ? 0.18 : 0.03),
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
      rim: rim.withValues(alpha: isDark ? 0.08 : 0.75),
    ),
    pill: GlassStyle(
      fill: isDark ? palette.surfaceContainer : palette.surfaceLow,
      fallbackFill: isDark ? palette.surfaceContainer : palette.surfaceLow,
      hairline: palette.hairline,
      hairlineWidth: 0.75,
      rim: rim.withValues(alpha: isDark ? 0.08 : 0.70),
    ),
  );

  final existingStyle = base.extension<DshThemeStyle>() ?? const DshThemeStyle();
  final studioStyle = existingStyle.copyWith(
    link: palette.accent,
    heading: palette.ink,
    rule: palette.hairline,
    composerFill: palette.card,
    composerBorder: palette.hairline,
    sendButton: palette.accent,
    onSendButton: palette.onAccent,
    inlineCodeBg: palette.codeWellBg,
    inlineCodeFg: palette.ink,
  );

  // Calm editorial typography: comfortable reading line-height and warm ink.
  final baseText = base.textTheme;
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

  final lightKnob = isDark ? scheme.onSurface : Colors.white;
  final knobBlends = contrastRatio(lightKnob, scheme.primary) < 2.2;
  final onKnob = knobBlends ? scheme.onPrimary : lightKnob;
  final checkOn = knobBlends ? scheme.primary : (isDark ? scheme.inversePrimary : scheme.primary);
  final popupFill = isDark ? palette.surfaceHigh : palette.card;

  return base.copyWith(
    brightness: palette.brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: palette.canvas,
    canvasColor: palette.canvas,
    dividerColor: palette.hairline,
    textTheme: studioText,
    iconTheme: IconThemeData(color: palette.inkSecondary, size: 22),
    splashColor: palette.accent.withValues(alpha: 0.08),
    highlightColor: palette.accent.withValues(alpha: 0.04),
    hoverColor: palette.ink.withValues(alpha: 0.04),
    focusColor: palette.accent.withValues(alpha: 0.12),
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
      floatingLabelStyle: TextStyle(color: palette.accent),
      helperStyle: TextStyle(color: palette.inkTertiary),
      prefixIconColor: palette.inkSecondary,
      suffixIconColor: palette.inkSecondary,
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: studioSurfaces.pill.fill,
      selectedColor: palette.accentContainer,
      checkmarkColor: palette.onAccentContainer,
      side: BorderSide(color: palette.hairline, width: 0.75),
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
          return scheme.primary.withValues(alpha: disabled ? 0.38 : 1);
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
