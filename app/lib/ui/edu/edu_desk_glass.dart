import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../state/edu_desk_theme.dart';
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
  late final AnimationController _phase = AnimationController(
    vsync: this,
    duration: Duration(seconds: widget.board ? 15 : 19),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animate =
        Theme.of(context).extension<EduStudioPalette>() != null &&
        !AppMotion.reduced(context) &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled &&
        !EduDeskGlass.classic(Theme.of(context));
    if (animate && !_phase.isAnimating) {
      _phase.repeat();
    } else if (!animate && _phase.isAnimating) {
      _phase.stop();
    }
  }

  @override
  void dispose() {
    _phase.dispose();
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
    final blur = surfaces?.blurEnabled == true && !MediaQuery.highContrastOf(context);
    return ClipRRect(
      borderRadius: AppShape.radiusMd,
      child: BackdropFilter(
        enabled: blur,
        filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: CustomPaint(
          painter: _DeskGlassPainter(
            board: widget.board,
            phase: _phase,
            soft: theme.extension<EduStudioPalette>()?.variant != EduDeskTheme.neon,
            density: MediaQuery.devicePixelRatioOf(context),
            base: theme.colorScheme.surfaceContainer.withValues(alpha: blur ? 0.62 : 1),
            accent: theme.colorScheme.primary,
          ),
          child: RepaintBoundary(child: widget.child),
        ),
      ),
    );
  }
}

class _DeskGlassPainter extends CustomPainter {
  _DeskGlassPainter({
    required this.board,
    required this.density,
    required this.base,
    required this.accent,
    required this.phase,
    required this.soft,
  }) : super(repaint: phase);

  final Animation<double> phase;
  final bool soft;

  final bool board;
  final double density;
  final Color base;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final angle = phase.value * math.pi * 2;
    final x = (board ? 0.59 : 0.42) + (board ? 0.32 : 0.46) * math.cos(angle);
    final y = (board ? 1.1 : -1.12) + 0.12 * math.sin(angle);
    final paint = Paint();
    void layer(Gradient gradient) => canvas.drawRect(rect, paint..shader = gradient.createShader(rect));
    layer(
      LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          base,
          soft
              ? const Color(0xDF162838)
              : board
              ? const Color(0xD908252D)
              : const Color(0xD80E2734),
        ],
      ),
    );
    layer(
      RadialGradient(
        center: Alignment(x, y),
        radius: board ? 1.35 : 0.97,
        colors: soft
            ? const [Color(0xBD458D9B), Color(0x7A386B82), Color(0x39375978), Color(0x00192D43)]
            : const [Color(0xEC08E9C6), Color(0xA4009577), Color(0x49157664), Color(0x000C414B)],
        stops: const [0, 0.36, 0.67, 1],
      ),
    );
    layer(
      RadialGradient(
        center: Alignment(x, y),
        radius: board ? 0.52 : 0.48,
        colors: [
          accent.withValues(alpha: soft ? 0.52 : 1),
          accent.withValues(alpha: 0),
        ],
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
      soft != old.soft || board != old.board || base != old.base || accent != old.accent || density != old.density;
}
