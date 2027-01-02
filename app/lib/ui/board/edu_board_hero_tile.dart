// Tactile whiteboard hero tile & shared surface-matched rail skin for DSH-EDU:
// - Home empty-state large interactive whiteboard desk tile with live CustomPainter
//   teacher demonstration (progressive math handwriting -> crimson laser sweep
//   -> hand-drawn red circle with moving pen tip), respecting disableAnimations.
// - Shared chalkboard / warm ivory whiteboard / engineering grid paper tile palette
//   reused by inline chat EduBoardBlock cards.
// - Surface-matched right-hand 30% chat rail ThemeData builder eliminating any
//   dark chalkboard + blue chat clash.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../board/edu_board_ink.dart';
import '../../feel/feel.dart';
import '../../state/attachments.dart' show DraftAttachment;
import '../../state/edu_board_split_state.dart';
import '../common/pressable.dart';
import '../edu/edu_desk_glass.dart';
import '../edu/edu_studio_tokens.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_board_followup_box.dart' show EduBoardFollowUpHandler;
import 'edu_board_stroke_font.dart';

/// Announces to descendant widgets (such as inline [EduBoardBlock] cards)
/// whether an ancestor [ChatScreen] can host the 70/30 split whiteboard and
/// accepts cropped handwriting snapshots for ink-to-vision submission.
class EduBoardSplitHostScope extends InheritedWidget {
  const EduBoardSplitHostScope({
    super.key,
    required this.canSplit,
    this.onSubmitInkVision,
    this.onFollowUp,
    required super.child,
  });

  final bool canSplit;
  final void Function(DraftAttachment snapshot, String prompt)? onSubmitInkVision;
  final EduBoardFollowUpHandler? onFollowUp;

  static EduBoardSplitHostScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<EduBoardSplitHostScope>();

  static bool canSplitOf(BuildContext context) => maybeOf(context)?.canSplit ?? false;

  @override
  bool updateShouldNotify(EduBoardSplitHostScope oldWidget) =>
      oldWidget.canSplit != canSplit ||
      oldWidget.onSubmitInkVision != onSubmitInkVision ||
      oldWidget.onFollowUp != onFollowUp;
}

/// Visual tokens for a whiteboard/chalkboard desk tile across all 3 board surfaces.
@immutable
class EduBoardTilePalette {
  const EduBoardTilePalette({
    required this.surface,
    required this.boardBg,
    required this.stageBg,
    required this.gridColor,
    required this.frameBorder,
    required this.trayBase,
    required this.trayHighlight,
    required this.trayBorder,
    required this.inkPrimary,
    required this.inkSecondary,
    required this.inkMuted,
    required this.accent,
    required this.onAccent,
    required this.accentSoft,
    required this.onAccentSoft,
    required this.redCue,
    required this.laserCore,
    required this.pillBg,
    required this.pillBorder,
    required this.secondaryBtnBg,
    required this.secondaryBtnBorder,
  });

  final EduBoardSurface surface;
  final Color boardBg;
  final Color stageBg;
  final Color gridColor;
  final Color frameBorder;
  final Color trayBase;
  final Color trayHighlight;
  final Color trayBorder;
  final Color inkPrimary;
  final Color inkSecondary;
  final Color inkMuted;
  final Color accent;
  final Color onAccent;
  final Color accentSoft;
  final Color onAccentSoft;
  final Color redCue;
  final Color laserCore;
  final Color pillBg;
  final Color pillBorder;
  final Color secondaryBtnBg;
  final Color secondaryBtnBorder;

  bool get isDark => surface.isDarkBoard;

  static EduBoardTilePalette of(EduBoardSurface surface) => switch (surface) {
    EduBoardSurface.chalkboard => const EduBoardTilePalette(
      surface: EduBoardSurface.chalkboard,
      boardBg: Color(0xFF172A24),
      stageBg: Color(0xFF13241F),
      gridColor: Color(0xFF2B463D),
      frameBorder: Color(0xFF2D4C41),
      trayBase: Color(0xFF4A3525),
      trayHighlight: Color(0xFF6B4E37),
      trayBorder: Color(0xFF332318),
      inkPrimary: Color(0xFFECF4EF),
      inkSecondary: Color(0xFFBBD3C7),
      inkMuted: Color(0xFF8CAE9E),
      accent: Color(0xFF7CD9A6),
      onAccent: Color(0xFF0E221A),
      accentSoft: Color(0xFF214236),
      onAccentSoft: Color(0xFFD4F5E3),
      redCue: Color(0xFFFF7A6B),
      laserCore: Color(0xFFFF4D4F),
      pillBg: Color(0xFF213A31),
      pillBorder: Color(0xFF325447),
      secondaryBtnBg: Color(0xFF1E362D),
      secondaryBtnBorder: Color(0xFF36594C),
    ),
    EduBoardSurface.whiteboard => const EduBoardTilePalette(
      surface: EduBoardSurface.whiteboard,
      boardBg: Color(0xFFFAF6EE),
      stageBg: Color(0xFFFFFDF8),
      gridColor: Color(0xFFDDD4C3),
      frameBorder: Color(0xFFE0D6C4),
      trayBase: Color(0xFFD9C9B0),
      trayHighlight: Color(0xFFEDE2CF),
      trayBorder: Color(0xFFC7B598),
      inkPrimary: Color(0xFF1F242B),
      inkSecondary: Color(0xFF49525E),
      inkMuted: Color(0xFF6F7680),
      accent: Color(0xFF2563EB),
      onAccent: Color(0xFFFFFFFF),
      accentSoft: Color(0xFFE5EEFF),
      onAccentSoft: Color(0xFF1F4298),
      redCue: Color(0xFFDC352E),
      laserCore: Color(0xFFEF3B39),
      pillBg: Color(0xFFF1EADC),
      pillBorder: Color(0xFFDDD2BE),
      secondaryBtnBg: Color(0xFFF4EFE4),
      secondaryBtnBorder: Color(0xFFD8CEBC),
    ),
    EduBoardSurface.gridPaper => const EduBoardTilePalette(
      surface: EduBoardSurface.gridPaper,
      boardBg: Color(0xFFF2F7FE),
      stageBg: Color(0xFFFFFFFF),
      gridColor: Color(0xFFD2E1F3),
      frameBorder: Color(0xFFCEDCF0),
      trayBase: Color(0xFFC9D6E6),
      trayHighlight: Color(0xFFE3ECF7),
      trayBorder: Color(0xFFB5C5DA),
      inkPrimary: Color(0xFF1A2233),
      inkSecondary: Color(0xFF46546B),
      inkMuted: Color(0xFF647289),
      accent: Color(0xFF2563EB),
      onAccent: Color(0xFFFFFFFF),
      accentSoft: Color(0xFFDCE9FF),
      onAccentSoft: Color(0xFF1F4298),
      redCue: Color(0xFFDC352E),
      laserCore: Color(0xFFEF3B39),
      pillBg: Color(0xFFE6EFFB),
      pillBorder: Color(0xFFCCDBEF),
      secondaryBtnBg: Color(0xFFEBF2FC),
      secondaryBtnBorder: Color(0xFFCADAEF),
    ),
  };

  static EduBoardTilePalette forContext(BuildContext context, [EduBoardSurface? explicit]) {
    final theme = Theme.of(context);
    final studio = theme.extension<EduStudioPalette>();
    final base = of(resolveEduBoardSurface(explicit, theme.brightness));
    return studio != null && studio.isDark == base.isDark
        ? EduBoardTilePalette(
            surface: base.surface,
            boardBg: studio.boardPaper,
            stageBg: studio.isDark ? studio.canvasBottom : Color.lerp(studio.card, Colors.white, 0.24)!,
            gridColor: studio.boardGrid,
            frameBorder: studio.hairline,
            trayBase: studio.surfaceHigh,
            trayHighlight: studio.canvas,
            trayBorder: studio.hairline,
            inkPrimary: studio.ink,
            inkSecondary: studio.inkSecondary,
            inkMuted: studio.inkTertiary,
            accent: studio.accent,
            onAccent: studio.onAccent,
            accentSoft: studio.accentContainer,
            onAccentSoft: studio.onAccentContainer,
            redCue: studio.teacherRed,
            laserCore: studio.isDark ? base.laserCore : studio.accent,
            pillBg: studio.surfaceLow,
            pillBorder: studio.hairline,
            secondaryBtnBg: studio.accentContainer,
            secondaryBtnBorder: studio.hairline,
          )
        : base;
  }
}

/// Canvas background color matching [EduBoardPage] for smooth split expansion.
Color eduBoardSurfaceCanvasColor(EduBoardSurface surface) => switch (surface) {
  EduBoardSurface.chalkboard => const Color(0xFF182822),
  EduBoardSurface.whiteboard => const Color(0xFFFAF9F5),
  EduBoardSurface.gridPaper => const Color(0xFFF6F9FC),
};

/// Hairline color for the 1/dpr divider separating left board and right chat rail.
Color eduBoardSurfaceHairline(EduBoardSurface surface) => switch (surface) {
  EduBoardSurface.chalkboard => const Color(0xFF2B483E),
  EduBoardSurface.whiteboard => const Color(0xFFE2DAC8),
  EduBoardSurface.gridPaper => const Color(0xFFD4DFEE),
};

/// Builds a surface-harmonized [ThemeData] (ColorScheme, scaffoldBackgroundColor,
/// dividerColor, textTheme, iconTheme, [DshColors], [DshSurfaces], [DshThemeStyle])
/// for the right-hand 30% live chat rail in split whiteboard mode.
ThemeData eduBoardRailTheme(ThemeData base, EduBoardSurface surface) {
  final studio = base.extension<EduStudioPalette>();
  if (studio != null && surface.isDarkBoard == studio.isDark) {
    return base;
  }
  final isChalk = surface == EduBoardSurface.chalkboard;
  final isWhite = surface == EduBoardSurface.whiteboard;

  final bg = isChalk
      ? const Color(0xFF12211C)
      : isWhite
      ? const Color(0xFFF6F1E6)
      : const Color(0xFFF0F5FC);
  final surfaceLowest = isChalk
      ? const Color(0xFF0E1B17)
      : isWhite
      ? const Color(0xFFFFFEFA)
      : const Color(0xFFFFFFFF);
  final surfaceLow = isChalk
      ? const Color(0xFF182C25)
      : isWhite
      ? const Color(0xFFFFFDF8)
      : const Color(0xFFFFFFFF);
  final surfaceMid = isChalk
      ? const Color(0xFF1D342C)
      : isWhite
      ? const Color(0xFFFBF7EE)
      : const Color(0xFFF6F9FE);
  final surfaceHigh = isChalk
      ? const Color(0xFF244036)
      : isWhite
      ? const Color(0xFFEFE8D8)
      : const Color(0xFFE7EFFA);
  final surfaceHighest = isChalk
      ? const Color(0xFF2C4D41)
      : isWhite
      ? const Color(0xFFE6DEC9)
      : const Color(0xFFDCE7F7);
  final hairline = eduBoardSurfaceHairline(surface);
  final outline = isChalk
      ? const Color(0xFF395D50)
      : isWhite
      ? const Color(0xFFCFC4AE)
      : const Color(0xFFBCCCE2);
  final primary = isChalk ? const Color(0xFF7CD9A6) : const Color(0xFF2563EB);
  final onPrimary = isChalk ? const Color(0xFF0E221A) : const Color(0xFFFFFFFF);
  final primaryContainer = isChalk
      ? const Color(0xFF214236)
      : isWhite
      ? const Color(0xFFE3ECFF)
      : const Color(0xFFDCE9FF);
  final onPrimaryContainer = isChalk
      ? const Color(0xFFD4F5E3)
      : isWhite
      ? const Color(0xFF14357A)
      : const Color(0xFF143475);
  final onSurface = isChalk
      ? const Color(0xFFECF4EF)
      : isWhite
      ? const Color(0xFF1F242B)
      : const Color(0xFF1A2233);
  final onSurfaceVariant = isChalk
      ? const Color(0xFFA7C2B6)
      : isWhite
      ? const Color(0xFF5B6470)
      : const Color(0xFF546175);
  final textTertiary = isChalk
      ? const Color(0xFF8CAE9E)
      : isWhite
      ? const Color(0xFF6B737E)
      : const Color(0xFF616F84);
  final textDisabled = isChalk
      ? const Color(0xFF5A786B)
      : isWhite
      ? const Color(0xFFA79F90)
      : const Color(0xFF98A7BC);

  final scheme = (isChalk ? const ColorScheme.dark() : const ColorScheme.light()).copyWith(
    primary: primary,
    onPrimary: onPrimary,
    primaryContainer: primaryContainer,
    onPrimaryContainer: onPrimaryContainer,
    secondary: primary,
    onSecondary: onPrimary,
    secondaryContainer: surfaceHigh,
    onSecondaryContainer: onSurface,
    tertiary: isChalk ? const Color(0xFFF4C97A) : const Color(0xFF1E7E5A),
    onTertiary: isChalk ? const Color(0xFF281A04) : const Color(0xFFFFFFFF),
    surface: bg,
    onSurface: onSurface,
    onSurfaceVariant: onSurfaceVariant,
    surfaceContainerLowest: surfaceLowest,
    surfaceContainerLow: surfaceLow,
    surfaceContainer: surfaceMid,
    surfaceContainerHigh: surfaceHigh,
    surfaceContainerHighest: surfaceHighest,
    outline: outline,
    outlineVariant: hairline,
    inverseSurface: isChalk ? const Color(0xFFE7F0EA) : const Color(0xFF1F262E),
    onInverseSurface: isChalk ? const Color(0xFF13221D) : const Color(0xFFF7F5F0),
    inversePrimary: isChalk ? const Color(0xFF2A7A53) : const Color(0xFF93B8FF),
    error: isChalk ? const Color(0xFFF28B82) : const Color(0xFFC63D38),
    onError: isChalk ? const Color(0xFF33110E) : const Color(0xFFFFFFFF),
    errorContainer: isChalk ? const Color(0xFF522522) : const Color(0xFFFFE4E2),
    onErrorContainer: isChalk ? const Color(0xFFFFDAD6) : const Color(0xFF6B1D1A),
    surfaceTint: Colors.transparent,
  );

  final baseColors = isChalk ? DshColors.dark : DshColors.light;
  final railColors = baseColors.copyWith(
    textTertiary: textTertiary,
    textDisabled: textDisabled,
    diffHunkFg: onSurfaceVariant,
    codeWellBg: isChalk
        ? const Color(0xFF0D1A15)
        : isWhite
        ? const Color(0xFFEDE6D7)
        : const Color(0xFFE5EDF9),
    codeWellHeader: isChalk
        ? const Color(0xFF14251F)
        : isWhite
        ? const Color(0xFFE6DEC9)
        : const Color(0xFFDCE7F6),
    codeWellFg: onSurface,
    codeWellBorder: hairline,
    lineNumberFg: textDisabled,
  );

  final existingSurfaces = base.extension<DshSurfaces>();
  final blurEnabled = existingSurfaces?.blurEnabled ?? true;
  final baseSurfaces = isChalk
      ? DshSurfaces.dark(existingSurfaces?.accent ?? AppAccent.mist, blurEnabled: blurEnabled)
      : DshSurfaces.light(existingSurfaces?.accent ?? AppAccent.mist, blurEnabled: blurEnabled);
  final rimColor = isChalk ? const Color(0xFF7CD9A6).withValues(alpha: 0.14) : Colors.white.withValues(alpha: 0.85);
  final shadowColor = isChalk ? const Color(0xFF050B09) : const Color(0xFF1E232A);
  final railSurfaces = baseSurfaces.copyWith(
    backdropTop: bg,
    backdropBottom: bg,
    glowPrimary: Colors.transparent,
    glowSecondary: Colors.transparent,
    userBubble: isChalk
        ? const Color(0xFF214236)
        : isWhite
        ? const Color(0xFFEAE2D2)
        : const Color(0xFFDDEAFD),
    onUserBubble: onSurface,
    scrim: shadowColor.withValues(alpha: isChalk ? 0.52 : 0.30),
    hasWallpaper: false,
    wallpaperGuarded: false,
    chrome: GlassStyle(
      fill: surfaceMid.withValues(alpha: isChalk ? 0.90 : 0.92),
      fallbackFill: surfaceMid,
      hairline: hairline,
      hairlineWidth: 0.75,
      rim: rimColor,
      blurSigma: 14,
      saturation: 1.05,
      shadows: [
        BoxShadow(
          color: shadowColor.withValues(alpha: isChalk ? 0.28 : 0.06),
          blurRadius: 16,
          offset: const Offset(0, 6),
        ),
      ],
    ),
    sheet: GlassStyle(
      fill: surfaceLow.withValues(alpha: 0.95),
      fallbackFill: surfaceLow,
      hairline: hairline,
      hairlineWidth: 0.75,
      rim: rimColor,
      blurSigma: 18,
      saturation: 1.05,
      shadows: [
        BoxShadow(
          color: shadowColor.withValues(alpha: isChalk ? 0.34 : 0.08),
          blurRadius: 22,
          offset: const Offset(0, 8),
        ),
      ],
    ),
    card: GlassStyle(
      fill: surfaceLow,
      fallbackFill: surfaceLow,
      hairline: hairline,
      hairlineWidth: 0.75,
      rim: rimColor.withValues(alpha: isChalk ? 0.08 : 0.65),
    ),
    pill: GlassStyle(
      fill: surfaceHigh,
      fallbackFill: surfaceHigh,
      hairline: hairline,
      hairlineWidth: 0.75,
      rim: rimColor.withValues(alpha: isChalk ? 0.08 : 0.65),
    ),
  );

  final existingStyle = base.extension<DshThemeStyle>();
  final railStyle = DshThemeStyle(loadedFonts: existingStyle?.loadedFonts ?? const {});

  final railTextTheme = base.textTheme.apply(bodyColor: onSurface, displayColor: onSurface);

  return base.copyWith(
    brightness: scheme.brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    canvasColor: bg,
    dividerColor: hairline,
    textTheme: railTextTheme,
    iconTheme: IconThemeData(color: onSurfaceVariant, size: 22),
    dividerTheme: DividerThemeData(color: hairline, thickness: 0.5, space: 1),
    splashColor: primary.withValues(alpha: 0.08),
    highlightColor: primary.withValues(alpha: 0.04),
    hoverColor: onSurface.withValues(alpha: 0.04),
    focusColor: primary.withValues(alpha: 0.12),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: primary,
      selectionColor: primary.withValues(alpha: isChalk ? 0.30 : 0.22),
      selectionHandleColor: primary,
    ),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      fillColor: surfaceLow,
      hintStyle: TextStyle(color: textTertiary),
      labelStyle: TextStyle(color: onSurfaceVariant),
      helperStyle: TextStyle(color: textTertiary),
      prefixIconColor: onSurfaceVariant,
      suffixIconColor: onSurfaceVariant,
    ),
    dialogTheme: base.dialogTheme.copyWith(
      backgroundColor: surfaceLow,
      surfaceTintColor: Colors.transparent,
      barrierColor: railSurfaces.scrim,
      shape: AppShape.outlined(hairline, radius: AppShape.xl, width: 0.75),
      titleTextStyle: (base.dialogTheme.titleTextStyle ?? const TextStyle()).copyWith(color: onSurface),
      contentTextStyle: (base.dialogTheme.contentTextStyle ?? const TextStyle()).copyWith(color: onSurfaceVariant),
    ),
    bottomSheetTheme: base.bottomSheetTheme.copyWith(
      backgroundColor: surfaceLow,
      modalBackgroundColor: surfaceLow,
      surfaceTintColor: Colors.transparent,
      modalBarrierColor: railSurfaces.scrim,
      dragHandleColor: onSurfaceVariant.withValues(alpha: 0.35),
      shape: AppShape.sheet,
    ),
    snackBarTheme: base.snackBarTheme.copyWith(
      backgroundColor: scheme.inverseSurface,
      contentTextStyle: (base.snackBarTheme.contentTextStyle ?? const TextStyle()).copyWith(
        color: scheme.onInverseSurface,
      ),
      actionTextColor: scheme.inversePrimary,
      shape: AppShape.outlined(hairline, radius: AppShape.md, width: 0.75),
    ),
    popupMenuTheme: base.popupMenuTheme.copyWith(
      color: surfaceLow,
      surfaceTintColor: Colors.transparent,
      shadowColor: shadowColor.withValues(alpha: isChalk ? 0.50 : 0.16),
      shape: AppShape.outlined(hairline, radius: AppShape.md, width: 0.75),
      textStyle: (base.popupMenuTheme.textStyle ?? const TextStyle()).copyWith(color: onSurface),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(surfaceLow),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(2),
        shadowColor: WidgetStatePropertyAll(shadowColor.withValues(alpha: isChalk ? 0.50 : 0.16)),
        shape: WidgetStatePropertyAll(AppShape.outlined(hairline, radius: AppShape.md, width: 0.75)),
      ),
    ),
    listTileTheme: base.listTileTheme.copyWith(
      iconColor: onSurfaceVariant,
      titleTextStyle: (base.listTileTheme.titleTextStyle ?? const TextStyle()).copyWith(color: onSurface),
      subtitleTextStyle: (base.listTileTheme.subtitleTextStyle ?? const TextStyle()).copyWith(color: onSurfaceVariant),
      selectedColor: onPrimaryContainer,
      selectedTileColor: primaryContainer,
    ),
    tooltipTheme: base.tooltipTheme.copyWith(
      decoration: BoxDecoration(color: scheme.inverseSurface, borderRadius: AppShape.radiusSm),
      textStyle: (base.tooltipTheme.textStyle ?? const TextStyle()).copyWith(color: scheme.onInverseSurface),
    ),
    extensions: [
      for (final ext in base.extensions.values)
        if (ext is! DshColors && ext is! DshSurfaces && ext is! DshThemeStyle && ext is! EduStudioPalette) ext,
      railColors,
      railSurfaces,
      railStyle,
    ],
  );
}

/// Large tactile whiteboard desk hero tile displayed in the tablet home empty state.
///
/// Features a live [CustomPainter] animated teacher demonstration that
/// progressively handwrites `f(x) = x²` → `f'(x) = 2x` → `f'(1) = 2`, sweeps a
/// glowing crimson laser pointer across the derivation, and draws a hand-drawn
/// red circle around `f'(1) = 2` with a moving marker tip.
///
/// Respects [MediaQuery.disableAnimationsOf] by freezing on a crisp static
/// completed frame with zero infinite ticker.
class EduBoardHeroTile extends StatefulWidget {
  const EduBoardHeroTile({
    super.key,
    required this.onOpen,
    required this.onStartLecture,
    this.onDismissTutorial,
    this.surface,
    this.enabled = true,
    this.badgeLabel = '交互白板教程',
  });

  /// Expands the whiteboard desk without forcing auto-lecture.
  final VoidCallback onOpen;

  /// Expands the whiteboard desk and triggers the choreographed lecture walkthrough.
  final VoidCallback onStartLecture;

  /// Optional shortcut on first visit to skip the tutorial and enter the blank whiteboard.
  final VoidCallback? onDismissTutorial;

  /// Optional active board surface; null follows current app brightness.
  final EduBoardSurface? surface;
  final bool enabled;

  /// Subtle eyebrow badge shown on the hero tile (also matched by tablet empty-state tests).
  final String badgeLabel;

  @override
  State<EduBoardHeroTile> createState() => _EduBoardHeroTileState();
}

class _EduBoardHeroTileState extends State<EduBoardHeroTile> with SingleTickerProviderStateMixin {
  // Play the example once, leaving the result available to read.
  late final AnimationController _demo = AnimationController(vsync: this, duration: const Duration(milliseconds: 3200));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _demo.value = 1;
    } else if (_demo.isDismissed && !_demo.isAnimating) {
      _demo.forward();
    }
  }

  @override
  void dispose() {
    _demo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = EduBoardTilePalette.forContext(context, widget.surface);
    final dark = theme.brightness == Brightness.dark;
    final tapOpen = widget.enabled
        ? () {
            Feel.tick();
            widget.onOpen();
          }
        : null;
    final tapLecture = widget.enabled
        ? () {
            Feel.tick();
            widget.onStartLecture();
          }
        : null;

    final content = Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: tapOpen,
        // Keyboard and assistive technology use the two named actions below.
        canRequestFocus: false,
        excludeFromSemantics: true,
        borderRadius: AppShape.radiusMd,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final horizontal = constraints.maxWidth >= 500 && MediaQuery.textScalerOf(context).scale(14) <= 18;
                if (!horizontal) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(height: 176, child: _buildDemoStage(palette, dark)),
                        const SizedBox(height: 14),
                        _buildCopyAndActions(theme, palette, tapOpen, tapLecture),
                      ],
                    ),
                  );
                }
                return IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        flex: 11,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 16, 10, 14),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 196),
                            child: _buildDemoStage(palette, dark),
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 12,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(8, 16, 18, 14),
                          child: _buildCopyAndActions(theme, palette, tapOpen, tapLecture),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            EduBoardDeskTrayRail(palette: palette),
          ],
        ),
      ),
    );

    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Pressable(
        enabled: widget.enabled,
        child: dark && palette.isDark && !EduDeskGlass.classic(theme)
            ? EduDeskGlass(board: true, child: content)
            : Container(
                decoration: BoxDecoration(
                  color: palette.boardBg,
                  borderRadius: AppShape.radiusMd,
                  border: dark ? Border.all(color: palette.frameBorder) : null,
                ),
                clipBehavior: Clip.antiAlias,
                child: content,
              ),
      ),
    );
  }

  Widget _buildDemoStage(EduBoardTilePalette palette, bool dark) => RepaintBoundary(
    child: Container(
      decoration: BoxDecoration(
        color: dark && palette.isDark && !EduDeskGlass.classic(Theme.of(context))
            ? palette.stageBg.withValues(alpha: 0.82)
            : palette.stageBg,
        borderRadius: AppShape.radiusMd,
        border: Border.all(color: palette.frameBorder.withValues(alpha: 0.85)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedBuilder(
            animation: _demo,
            builder: (context, _) => CustomPaint(
              painter: _HeroBoardDemoPainter(
                progress: _demo.value,
                palette: palette,
                dark: EduDeskGlass.simplified(Theme.of(context)),
              ),
            ),
          ),
          if (!EduDeskGlass.simplified(Theme.of(context)))
            PositionedDirectional(
              start: 14,
              end: 14,
              top: 10,
              child: Text(
                '示例 · 求切线斜率',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(color: palette.inkSecondary, fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
        ],
      ),
    ),
  );

  Widget _buildCopyAndActions(
    ThemeData theme,
    EduBoardTilePalette palette,
    VoidCallback? tapOpen,
    VoidCallback? tapLecture,
  ) => Column(
    mainAxisSize: MainAxisSize.min,
    mainAxisAlignment: EduDeskGlass.simplified(theme) ? MainAxisAlignment.center : MainAxisAlignment.spaceBetween,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!EduDeskGlass.simplified(theme)) ...[
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: palette.pillBg,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: palette.pillBorder),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(color: palette.accent, shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        widget.badgeLabel,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: palette.inkSecondary,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.1,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    palette.isDark ? '深色黑板' : '暖白纸面',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(color: palette.inkMuted),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          Text(
            widget.onDismissTutorial != null && EduDeskGlass.simplified(theme) ? widget.badgeLabel : '互动白板',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleLarge?.copyWith(
              color: palette.inkPrimary,
              fontWeight: FontWeight.w700,
              fontSize: 20,
              height: 1.3,
              letterSpacing: 0,
            ),
          ),
          if (!EduDeskGlass.simplified(theme)) ...[
            const SizedBox(height: 6),
            Text(
              '跟着板书一步步推导，也可以自己动笔验算，随时提问。',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(color: palette.inkSecondary, height: 1.55),
            ),
          ],
        ],
      ),
      const SizedBox(height: 14),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          FilledButton.icon(
            key: const ValueKey('edu-board-hero-start-lecture'),
            onPressed: tapLecture,
            style: FilledButton.styleFrom(
              backgroundColor: theme.colorScheme.primary,
              backgroundBuilder: theme.brightness == Brightness.dark && !EduDeskGlass.classic(theme)
                  ? EduDeskGlass.action
                  : null,
              foregroundColor: theme.colorScheme.onPrimary,
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
              shape: const RoundedRectangleBorder(borderRadius: AppShape.radiusMd),
              textStyle: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700, fontSize: 14),
            ),
            icon: const Icon(AppIcons.play, size: 15),
            label: const Text('播放讲解'),
          ),
          OutlinedButton.icon(
            key: const ValueKey('edu-board-hero-open'),
            onPressed: tapOpen,
            style: OutlinedButton.styleFrom(
              backgroundColor: theme.brightness == Brightness.dark
                  ? theme.colorScheme.surface
                  : theme.colorScheme.primaryContainer,
              foregroundColor: theme.brightness == Brightness.dark
                  ? theme.colorScheme.onSurface
                  : theme.colorScheme.onPrimaryContainer,
              side: BorderSide(color: theme.colorScheme.primary.withValues(alpha: 0.32)),
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
              shape: const RoundedRectangleBorder(borderRadius: AppShape.radiusMd),
              textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600, fontSize: 14),
            ),
            icon: const Icon(AppIcons.fullscreen, size: 14),
            label: const Text('打开白板'),
          ),
          if (widget.onDismissTutorial != null)
            TextButton(
              key: const ValueKey('edu-board-hero-skip-tutorial'),
              onPressed: widget.enabled
                  ? () {
                      Feel.tick();
                      widget.onDismissTutorial!();
                    }
                  : null,
              style: TextButton.styleFrom(
                foregroundColor: palette.inkMuted,
                minimumSize: const Size(0, 34),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                shape: const StadiumBorder(),
                textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600, fontSize: 12.5),
              ),
              child: const Text('跳过'),
            ),
        ],
      ),
    ],
  );
}

/// Subtle tactile wood / marker-tray ledge along the bottom of whiteboard tiles.
class EduBoardDeskTrayRail extends StatelessWidget {
  const EduBoardDeskTrayRail({super.key, required this.palette, this.compact = false});

  final EduBoardTilePalette palette;
  final bool compact;

  @override
  Widget build(BuildContext context) => Container(
    height: compact ? 8 : 11,
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors:
            Theme.of(context).brightness == Brightness.dark &&
                palette.isDark &&
                !EduDeskGlass.classic(Theme.of(context))
            ? [Theme.of(context).colorScheme.primary.withValues(alpha: 0.09), const Color(0x49021520)]
            : [palette.trayHighlight, palette.trayBase],
      ),
      border: Border(
        top: BorderSide(
          color: Theme.of(context).brightness == Brightness.dark && palette.isDark
              ? const Color(0x337DDACC)
              : palette.trayBorder,
          width: 0.9,
        ),
      ),
    ),
    padding: EdgeInsets.symmetric(horizontal: compact ? 14 : 20),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.end,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _TrayStick(
          width: compact ? 18 : 24,
          height: compact ? 3.2 : 4.2,
          color: palette.isDark ? const Color(0xFFF3F6F4) : palette.accent.withValues(alpha: 0.55),
        ),
        const SizedBox(width: 6),
        _TrayStick(width: compact ? 15 : 20, height: compact ? 3.2 : 4.2, color: palette.redCue),
        if (!compact) ...[
          const SizedBox(width: 6),
          _TrayStick(width: 18, height: 4.2, color: palette.isDark ? const Color(0xFFF5D06F) : palette.accentSoft),
          const SizedBox(width: 12),
          Container(
            width: 22,
            height: 5.5,
            decoration: BoxDecoration(
              color: palette.isDark ? const Color(0xFF273933) : palette.inkPrimary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ],
      ],
    ),
  );
}

class _TrayStick extends StatelessWidget {
  const _TrayStick({required this.width, required this.height, required this.color});

  final double width;
  final double height;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(color: color.withValues(alpha: 0.92), borderRadius: BorderRadius.circular(999)),
  );
}

/// Live animated teacher demonstration painter inside [EduBoardHeroTile]:
/// 1. Tactile dot-grid surface + mini parabola `y = x²` tangent sketch
/// 2. Progressive left-to-right handwriting: `f(x) = x²` -> `f'(x) = 2x` -> `f'(1) = 2`
/// 3. Glowing crimson laser pointer sweeping across the derivation
/// 4. Hand-drawn red circle tracing around `f'(1) = 2` with a moving pen tip
class _HeroBoardDemoPainter extends CustomPainter {
  _HeroBoardDemoPainter({required this.progress, required this.palette, required this.dark});

  final bool dark;

  final double progress;
  final EduBoardTilePalette palette;

  double _seg(double start, double end) {
    if (progress <= start) return 0.0;
    if (progress >= end) return 1.0;
    return Curves.easeOutCubic.transform((progress - start) / (end - start));
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    _paintSurfaceGrid(canvas, size);
    // Leave room for the circled result on compact boards.
    if (size.width >= 232 && size.height >= 160) {
      _paintMiniParabola(canvas, size);
    }

    final padLeft = 16.0;
    final baseY = dark ? size.height * 0.19 : math.max(36.0, size.height * 0.24);
    final lineGap = math.min(44.0, (size.height - baseY - 22) / 2.25);

    final p1 = _seg(0.02, 0.24);
    final p2 = _seg(0.24, 0.48);
    final p3 = _seg(0.48, 0.68);
    final laserT = _seg(0.64, 0.80);
    final circleT = _seg(0.76, 0.92);

    final eq1Rect = _paintHandwrittenLine(
      canvas,
      text: 'f(x) = x²',
      origin: Offset(padLeft, baseY),
      progress: p1,
      style: TextStyle(
        fontSize: 16.5,
        fontWeight: FontWeight.w600,
        color: palette.inkPrimary,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
      maxWidth: size.width - padLeft - 16,
    );

    final eq2Origin = Offset(padLeft + 8, baseY + lineGap);
    if (p2 > 0.01) {
      _paintStepArrow(canvas, Offset(padLeft + 2, eq1Rect.bottom + 2), Offset(eq2Origin.dx - 4, eq2Origin.dy + 10), p2);
    }
    final eq2Rect = _paintHandwrittenLine(
      canvas,
      text: "f'(x) = 2x",
      origin: eq2Origin,
      progress: p2,
      style: TextStyle(
        fontSize: 16.5,
        fontWeight: FontWeight.w600,
        color: palette.inkSecondary,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
      maxWidth: size.width - eq2Origin.dx - 16,
    );

    final eq3Origin = Offset(padLeft + 16, baseY + lineGap * 2.02);
    if (p3 > 0.01) {
      _paintStepArrow(
        canvas,
        Offset(eq2Origin.dx + 2, eq2Rect.bottom + 2),
        Offset(eq3Origin.dx - 4, eq3Origin.dy + 11),
        p3,
      );
    }
    final eq3Rect = _paintHandwrittenLine(
      canvas,
      text: "f'(1) = 2",
      origin: eq3Origin,
      progress: p3,
      style: TextStyle(
        fontSize: 18.0,
        fontWeight: FontWeight.w800,
        color: palette.inkPrimary,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
      maxWidth: size.width - eq3Origin.dx - 16,
    );

    // 3. Hand-drawn red circle around `f'(1) = 2` with moving red marker tip.
    if (circleT > 0.0 && !eq3Rect.isEmpty) {
      _paintHandDrawnCircle(canvas, eq3Rect.inflate(9), circleT);
    }

    // 4. Sweeping crimson laser pointer across `f'(x) = 2x` -> `f'(1) = 2`.
    if (laserT > 0.0 && laserT < 1.0 && !eq2Rect.isEmpty && !eq3Rect.isEmpty) {
      _paintLaserSweep(canvas, eq2Rect, eq3Rect, laserT);
    }
  }

  void _paintSurfaceGrid(Canvas canvas, Size size) {
    if (dark || palette.surface == EduBoardSurface.gridPaper) {
      final paint = Paint()
        ..color = palette.gridColor.withValues(alpha: dark ? 0.30 : 0.72)
        ..strokeWidth = 0.8;
      const step = 18.0;
      for (var x = step; x < size.width; x += step) {
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
      }
      for (var y = step; y < size.height; y += step) {
        canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
      }
      return;
    }
    final dotPaint = Paint()..color = palette.gridColor.withValues(alpha: palette.isDark ? 0.65 : 0.75);
    const step = 16.0;
    for (var x = 10.0; x < size.width; x += step) {
      for (var y = 10.0; y < size.height; y += step) {
        canvas.drawCircle(Offset(x, y), 0.9, dotPaint);
      }
    }
  }

  void _paintMiniParabola(Canvas canvas, Size size) {
    final graphRect = Rect.fromLTWH(size.width - 104, size.height - 96, 90, 82);
    final origin = Offset(graphRect.left + 32, graphRect.bottom - 18);
    final axisPaint = Paint()
      ..color = palette.inkMuted.withValues(alpha: 0.42)
      ..strokeWidth = 1.0;

    // X and Y axes.
    canvas.drawLine(Offset(graphRect.left + 4, origin.dy), Offset(graphRect.right - 4, origin.dy), axisPaint);
    canvas.drawLine(Offset(origin.dx, graphRect.top + 6), Offset(origin.dx, graphRect.bottom - 4), axisPaint);

    // Parabola y = x^2.
    final curve = Path();
    const scaleX = 24.0;
    const scaleY = 18.0;
    var started = false;
    for (var x = -1.35; x <= 1.95; x += 0.1) {
      final px = origin.dx + x * scaleX;
      final py = origin.dy - (x * x) * scaleY;
      if (py < graphRect.top + 2) continue;
      if (!started) {
        curve.moveTo(px, py);
        started = true;
      } else {
        curve.lineTo(px, py);
      }
    }
    canvas.drawPath(
      curve,
      Paint()
        ..color = palette.accent.withValues(alpha: 0.62)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.7
        ..strokeCap = StrokeCap.round,
    );

    // Tangent line at x = 1: y = 2x - 1.
    final pA = Offset(origin.dx + 0.15 * scaleX, origin.dy - (2 * 0.15 - 1) * scaleY);
    final pB = Offset(origin.dx + 1.85 * scaleX, origin.dy - (2 * 1.85 - 1) * scaleY);
    canvas.drawLine(
      pA,
      pB,
      Paint()
        ..color = palette.redCue.withValues(alpha: 0.72)
        ..strokeWidth = 1.35
        ..strokeCap = StrokeCap.round,
    );

    // Tangent point dot at (1, 1).
    final pt = Offset(origin.dx + 1.0 * scaleX, origin.dy - 1.0 * scaleY);
    canvas.drawCircle(pt, 3.6, Paint()..color = palette.redCue.withValues(alpha: 0.9));
    canvas.drawCircle(pt, 1.5, Paint()..color = Colors.white.withValues(alpha: 0.92));
  }

  Rect _paintHandwrittenLine(
    Canvas canvas, {
    required String text,
    required Offset origin,
    required double progress,
    required TextStyle style,
    required double maxWidth,
  }) {
    final fontSize = (style.fontSize ?? 16.5) * 1.18;
    final rawLayout = EduStrokeFormulaLayout.build(text, fontSize: fontSize);
    final availW = math.max(10.0, maxWidth);
    final scale = rawLayout.size.width > availW && rawLayout.size.width > 0 ? availW / rawLayout.size.width : 1.0;
    final layout = scale < 0.999 ? EduStrokeFormulaLayout.build(text, fontSize: fontSize * scale) : rawLayout;
    final strokeW = (style.fontWeight == FontWeight.w800 ? 2.25 : 1.9) * scale;
    return layout.paint(
      canvas,
      origin,
      progress: progress,
      color: style.color ?? palette.inkPrimary,
      strokeWidth: strokeW,
      chalk: palette.isDark,
      nibColor: palette.accent,
      showNib: progress > 0.01 && progress < 0.985,
    );
  }

  void _paintStepArrow(Canvas canvas, Offset from, Offset to, double progress) {
    final t = (progress * 2.2).clamp(0.0, 1.0);
    final mid = Offset(from.dx - 2, (from.dy + to.dy) * 0.55);
    final path = Path()
      ..moveTo(from.dx, from.dy)
      ..quadraticBezierTo(mid.dx, mid.dy, to.dx, to.dy);
    final paint = Paint()
      ..color = palette.inkMuted.withValues(alpha: 0.65)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.35
      ..strokeCap = StrokeCap.round;
    for (final metric in path.computeMetrics()) {
      canvas.drawPath(metric.extractPath(0, metric.length * t), paint);
    }
  }

  void _paintHandDrawnCircle(Canvas canvas, Rect box, double progress) {
    final cx = box.center.dx;
    final cy = box.center.dy;
    final rx = box.width * 0.56;
    final ry = box.height * 0.56;

    // Slightly organic hand-drawn oval starting top-left with slight overshoot.
    final path = Path();
    const steps = 42;
    const startAngle = -math.pi * 0.72;
    const sweep = math.pi * 2.10;
    for (var i = 0; i <= steps; i++) {
      final u = i / steps;
      final a = startAngle + sweep * u;
      final wobble = 1.0 + 0.045 * math.sin(a * 3.0) + 0.025 * math.cos(a * 2.0);
      final x = cx + rx * wobble * math.cos(a);
      final y = cy + ry * wobble * math.sin(a);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    final glowPaint = Paint()
      ..color = palette.redCue.withValues(alpha: palette.isDark ? 0.28 : 0.16)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6.2
      ..strokeCap = StrokeCap.round;
    final strokePaint = Paint()
      ..color = palette.redCue
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;

    Offset? tip;
    for (final metric in path.computeMetrics()) {
      final drawnLen = metric.length * progress;
      final sub = metric.extractPath(0, drawnLen);
      canvas.drawPath(sub, glowPaint);
      canvas.drawPath(sub, strokePaint);
      if (progress > 0.02 && progress < 0.99) {
        tip = metric.getTangentForOffset(drawnLen)?.position;
      }
    }

    if (tip != null) {
      canvas.drawCircle(tip, 6.8, Paint()..color = palette.redCue.withValues(alpha: 0.30));
      canvas.drawCircle(tip, 3.0, Paint()..color = palette.redCue);
      canvas.drawCircle(tip, 1.3, Paint()..color = Colors.white);
    }
  }

  void _paintLaserSweep(Canvas canvas, Rect eq2Rect, Rect eq3Rect, double t) {
    // Sweeps left-to-right across f'(x) = 2x and arcs down onto f'(1) = 2.
    final p0 = Offset(eq2Rect.left - 2, eq2Rect.center.dy);
    final p1 = Offset(eq2Rect.right + 10, eq2Rect.center.dy - 4);
    final p2 = Offset(eq3Rect.left + 8, eq3Rect.center.dy + 4);
    final p3 = Offset(eq3Rect.right + 4, eq3Rect.center.dy);

    final path = Path()
      ..moveTo(p0.dx, p0.dy)
      ..cubicTo(p1.dx, p1.dy, p2.dx, p2.dy, p3.dx, p3.dy);

    final metrics = path.computeMetrics().toList();
    if (metrics.isEmpty) return;
    final metric = metrics.first;
    final head = metric.length * t;
    final tail = math.max(0.0, head - metric.length * 0.26);

    // Luminous fading crimson laser trail.
    final trail = metric.extractPath(tail, head);
    canvas.drawPath(
      trail,
      Paint()
        ..color = palette.laserCore.withValues(alpha: 0.24)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 7.0
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawPath(
      trail,
      Paint()
        ..color = palette.laserCore.withValues(alpha: 0.72)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round,
    );

    final tip = metric.getTangentForOffset(head)?.position;
    if (tip != null) {
      canvas.drawCircle(tip, 11.0, Paint()..color = palette.laserCore.withValues(alpha: 0.20));
      canvas.drawCircle(tip, 6.2, Paint()..color = palette.laserCore.withValues(alpha: 0.45));
      canvas.drawCircle(tip, 3.2, Paint()..color = palette.laserCore);
      canvas.drawCircle(tip, 1.4, Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(_HeroBoardDemoPainter old) =>
      old.progress != progress || old.palette != palette || old.dark != dark;
}

/// Subtle tactile dot-grid + hand-drawn red accent underline used inside inline
/// [EduBoardBlock] preview cards (driven by a finite one-shot reveal so widget
/// tests using `pumpAndSettle()` always settle immediately).
class EduBoardMiniPreviewPainter extends CustomPainter {
  const EduBoardMiniPreviewPainter({required this.palette, required this.reveal});

  final EduBoardTilePalette palette;
  final double reveal;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final dotPaint = Paint()..color = palette.gridColor.withValues(alpha: palette.isDark ? 0.48 : 0.62);
    const step = 16.0;
    for (var x = 10.0; x < size.width; x += step) {
      for (var y = 10.0; y < size.height; y += step) {
        canvas.drawCircle(Offset(x, y), 0.8, dotPaint);
      }
    }

    // Hand-drawn wavy red emphasis stroke along the bottom-left of the preview well.
    final p = reveal.clamp(0.0, 1.0);
    if (p <= 0.01) return;
    final startX = 12.0;
    final endX = math.min(size.width - 14, math.max(startX + 42, size.width * 0.52));
    final y = size.height - 6.5;
    final wave = Path()..moveTo(startX, y);
    const segs = 12;
    for (var i = 1; i <= segs; i++) {
      final u = i / segs;
      final x = startX + (endX - startX) * u;
      final dy = math.sin(u * math.pi * 4) * 1.4;
      wave.lineTo(x, y + dy);
    }
    final paint = Paint()
      ..color = palette.redCue.withValues(alpha: palette.isDark ? 0.82 : 0.76)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round;
    for (final metric in wave.computeMetrics()) {
      final len = metric.length * p;
      canvas.drawPath(metric.extractPath(0, len), paint);
      if (p < 0.98) {
        final tip = metric.getTangentForOffset(len)?.position;
        if (tip != null) {
          canvas.drawCircle(tip, 4.4, Paint()..color = palette.redCue.withValues(alpha: 0.28));
          canvas.drawCircle(tip, 2.0, Paint()..color = palette.redCue);
        }
      }
    }
  }

  @override
  bool shouldRepaint(EduBoardMiniPreviewPainter old) => old.palette != palette || old.reveal != reveal;
}
