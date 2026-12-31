// Compact live minimap of the infinite whiteboard showing all placed columns,
// active step indicator, and the live camera viewport rectangle.

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../board/edu_board_ink.dart';
import '../../board/edu_board_layout.dart';
import '../theme/theme.dart';

class EduBoardMinimap extends StatelessWidget {
  const EduBoardMinimap({
    super.key,
    required this.layout,
    required this.camera,
    required this.viewport,
    required this.activeStepId,
    required this.onTap,
    this.compact = false,
    this.surface = EduBoardSurface.whiteboard,
    this.cameraListenable,
    this.onWorldTap,
  });

  final EduBoardLayout layout;
  final EduBoardCamera camera;
  final Size viewport;
  final String? activeStepId;
  final VoidCallback onTap;
  final bool compact;
  final EduBoardSurface surface;

  /// Optional live camera listenable (e.g. `EduBoardCameraNotifier`) so the
  /// minimap repaints directly on pan/zoom/glide without parent rebuilds.
  final ValueListenable<EduBoardCamera>? cameraListenable;

  /// Optional tap-to-jump handler receiving the tapped world-space coordinate.
  /// When provided, tapping inside the minimap invokes [onWorldTap] instead of [onTap].
  final ValueChanged<Offset>? onWorldTap;

  static const double _borderWidth = 1.0;
  static const double _innerPadding = 3.5;
  static const double _totalInset = _borderWidth + _innerPadding;

  @override
  Widget build(BuildContext context) {
    final baseTheme = Theme.of(context);
    final chalk = surface == EduBoardSurface.chalkboard;
    final theme = !chalk && baseTheme.brightness == Brightness.dark ? _lightMinimapTheme() : baseTheme;
    final colors = theme.extension<DshColors>() ?? DshColors.of(context);
    final bg = chalk
        ? const Color(0xFF233830).withValues(alpha: 0.90)
        : theme.colorScheme.surfaceContainerHigh.withValues(alpha: 0.80);
    final border = chalk ? const Color(0xFF45665A) : theme.colorScheme.outlineVariant;
    final activeColor = chalk ? const Color(0xFF7CC4FF) : theme.colorScheme.primary;
    final cardColor = chalk ? const Color(0xFF9BB8AC) : colors.textTertiary;

    final outerWidth = compact ? 50.0 : 80.0;
    final outerHeight = compact ? 32.0 : 36.0;

    return Tooltip(
      message: '全览白板',
      child: Semantics(
        button: true,
        label: '全览白板缩略图',
        child: Builder(
          builder: (tapContext) => InkWell(
            onTap: onWorldTap == null ? onTap : () {},
            onTapUp: onWorldTap == null
                ? null
                : (details) {
                    final box = tapContext.findRenderObject() as RenderBox?;
                    final outerSize = box?.hasSize == true ? box!.size : Size(outerWidth, outerHeight);
                    final paintSize = Size(
                      math.max(1.0, outerSize.width - _totalInset * 2),
                      math.max(1.0, outerSize.height - _totalInset * 2),
                    );
                    final localPaintPos = Offset(
                      (details.localPosition.dx - _totalInset).clamp(0.0, paintSize.width),
                      (details.localPosition.dy - _totalInset).clamp(0.0, paintSize.height),
                    );
                    final liveCamera = cameraListenable?.value ?? camera;
                    final transform = _MinimapTransform.compute(
                      layout: layout,
                      camera: liveCamera,
                      viewport: viewport,
                      size: paintSize,
                    );
                    if (transform != null) {
                      onWorldTap!(transform.localToWorld(localPaintPos));
                    } else {
                      onTap();
                    }
                  },
            borderRadius: BorderRadius.circular(10),
            child: Container(
              width: outerWidth,
              height: outerHeight,
              padding: const EdgeInsets.all(_innerPadding),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: border, width: _borderWidth),
              ),
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _MinimapPainter(
                    layout: layout,
                    camera: camera,
                    viewport: viewport,
                    activeStepId: activeStepId,
                    cardColor: cardColor,
                    activeColor: activeColor,
                    cameraListenable: cameraListenable,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

ThemeData? _cachedLightMinimapTheme;
ThemeData _lightMinimapTheme() => _cachedLightMinimapTheme ??= buildLightTheme();

final class _MinimapTransform {
  const _MinimapTransform({
    required this.visibleWorld,
    required this.scale,
    required this.ox,
    required this.oy,
  });

  final Rect visibleWorld;
  final double scale;
  final double ox;
  final double oy;

  static _MinimapTransform? compute({
    required EduBoardLayout layout,
    required EduBoardCamera camera,
    required Size viewport,
    required Size size,
  }) {
    if (layout.steps.isEmpty || size.width <= 0 || size.height <= 0) return null;
    final vis = viewport.width > 0 && viewport.height > 0 ? camera.visibleWorldRect(viewport) : layout.bounds;
    final world = layout.bounds.expandToInclude(vis).inflate(40);
    final scale = math.min(size.width / math.max(1.0, world.width), size.height / math.max(1.0, world.height));
    if (!scale.isFinite || scale <= 0) return null;
    final ox = (size.width - world.width * scale) / 2 - world.left * scale;
    final oy = (size.height - world.height * scale) / 2 - world.top * scale;
    return _MinimapTransform(visibleWorld: vis, scale: scale, ox: ox, oy: oy);
  }

  Rect mapRect(Rect r) => Rect.fromLTWH(
    r.left * scale + ox,
    r.top * scale + oy,
    math.max(2.0, r.width * scale),
    math.max(2.0, r.height * scale),
  );

  Offset localToWorld(Offset local) => Offset((local.dx - ox) / scale, (local.dy - oy) / scale);
}

class _MinimapPainter extends CustomPainter {
  _MinimapPainter({
    required this.layout,
    required this.camera,
    required this.viewport,
    required this.activeStepId,
    required this.cardColor,
    required this.activeColor,
    this.cameraListenable,
  })  : _snapshotCamera = cameraListenable?.value ?? camera,
        super(repaint: cameraListenable);

  final EduBoardLayout layout;
  final EduBoardCamera camera;
  final Size viewport;
  final String? activeStepId;
  final Color cardColor;
  final Color activeColor;
  final ValueListenable<EduBoardCamera>? cameraListenable;
  final EduBoardCamera _snapshotCamera;

  @override
  void paint(Canvas canvas, Size size) {
    final activeCamera = cameraListenable?.value ?? camera;
    final transform = _MinimapTransform.compute(
      layout: layout,
      camera: activeCamera,
      viewport: viewport,
      size: size,
    );
    if (transform == null) return;

    for (final placed in layout.steps.values) {
      final active = placed.step.id == activeStepId;
      canvas.drawRRect(
        RRect.fromRectAndRadius(transform.mapRect(placed.rect), const Radius.circular(1.5)),
        Paint()..color = active ? activeColor : cardColor.withValues(alpha: 0.45),
      );
    }

    if (viewport.width > 0 && viewport.height > 0) {
      final vr = transform.mapRect(transform.visibleWorld);
      canvas.drawRRect(
        RRect.fromRectAndRadius(vr, const Radius.circular(2)),
        Paint()..color = activeColor.withValues(alpha: 0.16),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(vr, const Radius.circular(2)),
        Paint()
          ..color = activeColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1,
      );
    }
  }

  @override
  bool shouldRepaint(_MinimapPainter old) =>
      old.camera.x != camera.x ||
      old.camera.y != camera.y ||
      old.camera.zoom != camera.zoom ||
      old._snapshotCamera.x != _snapshotCamera.x ||
      old._snapshotCamera.y != _snapshotCamera.y ||
      old._snapshotCamera.zoom != _snapshotCamera.zoom ||
      old.cameraListenable != cameraListenable ||
      old.viewport != viewport ||
      old.activeStepId != activeStepId ||
      old.cardColor != cardColor ||
      old.activeColor != activeColor ||
      old.layout.bounds != layout.bounds ||
      old.layout.steps.length != layout.steps.length;
}
