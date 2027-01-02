import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../desktop/platform.dart';
import '../../state/edu_desk_theme.dart';
import '../theme/glow_motion.dart';
import '../theme/theme.dart';
import 'edu_studio_tokens.dart';

/// Frosted study panels. Keep the strongest light clear of the controls.
class EduDeskGlass extends StatefulWidget {
  const EduDeskGlass({super.key, required this.child, this.board = false});

  final Widget child;
  final bool board;

  static bool classic(ThemeData theme) => theme.extension<EduStudioPalette>()?.variant == EduDeskTheme.classic;

  static bool simplified(ThemeData theme) =>
      theme.brightness == Brightness.dark || theme.extension<EduStudioPalette>() != null;

  static LinearGradient actionGradient(ThemeData theme) {
    final accent = theme.colorScheme.primary;
    final vivid =
        theme.extension<EduStudioPalette>()?.variant == EduDeskTheme.neon && theme.brightness == Brightness.dark;
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: vivid
          ? [const Color(0xFF67FFD0), accent, const Color(0xFF00F857)]
          : [
              Color.lerp(accent, theme.colorScheme.onSurface, 0.07)!,
              accent,
              Color.lerp(accent, theme.colorScheme.surface, 0.09)!,
            ],
      stops: const [0, 0.46, 1],
    );
  }

  static Widget action(BuildContext context, Set<WidgetState> states, Widget? child) {
    if (states.contains(WidgetState.disabled)) return child ?? const SizedBox.shrink();
    return Ink(
      decoration: ShapeDecoration(
        gradient: actionGradient(Theme.of(context)),
        shape: const RoundedRectangleBorder(borderRadius: AppShape.radiusMd),
      ),
      child: child,
    );
  }

  @override
  State<EduDeskGlass> createState() => _EduDeskGlassState();
}

class _EduDeskGlassState extends State<EduDeskGlass> with SingleTickerProviderStateMixin {
  static final ui.ImageFilter _blurFilter = ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14);

  late final _motion = GlowMotion(vsync: this, seconds: widget.board ? 9 : 11, ambientDrift: false);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled =
        Theme.of(context).extension<EduStudioPalette>() != null &&
        !AppMotion.reduced(context) &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled &&
        !EduDeskGlass.classic(Theme.of(context));
    final ambientDrift = isDesktop && ui.ImageFilter.isShaderFilterSupported;
    _motion.setActive(enabled, ambientDrift: ambientDrift);
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (EduDeskGlass.classic(theme)) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainer,
          borderRadius: AppShape.radiusMd,
          border: Border.all(color: theme.colorScheme.outlineVariant),
        ),
        child: ClipRRect(borderRadius: AppShape.radiusMd, child: widget.child),
      );
    }
    final surfaces = DshSurfaces.maybeOf(context);
    // Avoid live sigma=14 BackdropFilter FBO passes on Skia backends
    // (Android Skia OpenGL / desktop Skia); render the rich opaque frosted
    // gradient card fill directly instead.
    final blur =
        ui.ImageFilter.isShaderFilterSupported &&
        surfaces?.blurEnabled == true &&
        !MediaQuery.highContrastOf(context);
    Widget panel = CustomPaint(
      painter: _DeskGlassPainter(
        board: widget.board,
        motion: _motion,
        enabled: _motion.isEnabled,
        variant: theme.extension<EduStudioPalette>()?.variant,
        density: MediaQuery.devicePixelRatioOf(context),
        base: theme.colorScheme.surfaceContainer.withValues(alpha: blur ? 0.62 : 1),
        accent: theme.colorScheme.primary,
      ),
      child: GlowMotion.track(_motion.isEnabled ? _motion : null, RepaintBoundary(child: widget.child)),
    );
    if (ui.ImageFilter.isShaderFilterSupported) {
      panel = BackdropFilter(enabled: blur, filter: _blurFilter, child: panel);
    }
    return ClipRRect(borderRadius: AppShape.radiusMd, child: panel);
  }
}

class _DeskGlassPainter extends CustomPainter {
  _DeskGlassPainter({
    required this.board,
    required this.density,
    required this.base,
    required this.accent,
    required this.motion,
    required this.enabled,
    required this.variant,
  }) : super(repaint: motion.clock);

  final GlowMotion motion;
  final bool enabled;
  final EduDeskTheme? variant;
  bool get soft => variant != EduDeskTheme.neon;

  final bool board;
  final double density;
  final Color base;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final angle = motion.clock.value * math.pi * 2;
    final path = Offset(
      size.width * (board ? 0.71 + 0.24 * math.cos(angle) : 0.5 + 0.40 * math.cos(angle)),
      size.height * ((board ? 1.01 : 0.0) + 0.045 * math.sin(angle)),
    );
    // Pull horizontally towards the pointer but keep the bright core near
    // the outer edge, away from the headings and button labels.
    final target = motion.follow(path, size, 0.78);
    final center = Offset(target.dx, ui.lerpDouble(path.dy, target.dy, board ? 0.44 : 0.29)!);
    final focal = Alignment(2 * center.dx / size.width - 1, 2 * center.dy / size.height - 1);
    final paint = Paint();
    void layer(Gradient gradient) => canvas.drawRect(rect, paint..shader = gradient.createShader(rect));
    layer(
      LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          base,
          variant == EduDeskTheme.bamboo
              ? const Color(0xE00B241C)
              : soft
              ? const Color(0xDF162838)
              : board
              ? const Color(0xD908252D)
              : const Color(0xD80E2734),
        ],
      ),
    );
    layer(
      RadialGradient(
        center: focal,
        radius: board ? 1.35 : 0.97,
        colors: variant == EduDeskTheme.bamboo
            ? const [Color(0xBD75AC60), Color(0x884B8B52), Color(0x42396C45), Color(0x00122E21)]
            : soft
            ? const [Color(0xBD458D9B), Color(0x7A386B82), Color(0x39375978), Color(0x00192D43)]
            : const [Color(0xEC08E9C6), Color(0xA4009577), Color(0x49157664), Color(0x000C414B)],
        stops: const [0, 0.36, 0.67, 1],
      ),
    );
    layer(
      RadialGradient(
        center: focal,
        radius: board ? 0.52 : 0.48,
        colors: [
          accent.withValues(alpha: soft ? 0.52 : 1),
          accent.withValues(alpha: 0),
        ],
      ),
    );
    final clear = base.withValues(alpha: 0);
    layer(
      LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [clear, base.withValues(alpha: 0.44), clear],
        stops: const [0.1, 0.38, 0.78],
      ),
    );
    paintSurfaceGrain(canvas, rect, density, const Color(0x10DAF9FF));
    final border = RRect.fromRectAndRadius(rect.deflate(0.5), const Radius.circular(AppShape.md - 0.5));
    canvas.drawRRect(
      border,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [const Color(0x6897D6E1), const Color(0x224AA1AB), accent.withValues(alpha: 0.42)],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_DeskGlassPainter old) =>
      variant != old.variant ||
      board != old.board ||
      enabled != old.enabled ||
      base != old.base ||
      accent != old.accent ||
      density != old.density;
}
