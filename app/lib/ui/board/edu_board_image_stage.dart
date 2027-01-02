// Aspect-ratio-reserving whiteboard image stage with letterbox-free normalized
// spotlight highlighting and graceful missing-asset fallback.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../board/edu_board_image_asset.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// Displays an offline host-allocated [EduBoardImageAsset] with deterministic
/// aspect-ratio reservation, optional lecture-driven normalized spotlight, and
/// a bounded placeholder whenever local bytes are unavailable.
class EduBoardImageStage extends StatelessWidget {
  const EduBoardImageStage({
    super.key,
    required this.asset,
    this.imageBytes,
    this.imageProvider,
    this.activeSpotlight,
    this.spotlightProgress = 1.0,
    this.chalk = false,
  });

  final EduBoardImageAsset asset;
  final Uint8List? imageBytes;
  final ImageProvider? imageProvider;
  final EduBoardImageSpotlight? activeSpotlight;
  final double spotlightProgress;
  final bool chalk;

  ImageProvider? get _resolvedProvider {
    if (imageProvider != null) return imageProvider;
    if (imageBytes != null && imageBytes!.isNotEmpty) return MemoryImage(imageBytes!);
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final progress = reducedMotion ? 1.0 : spotlightProgress.clamp(0.0, 1.0);
    final provider = _resolvedProvider;

    final frameBg = chalk ? const Color(0xFF1A2D26) : scheme.surfaceContainerLow.withValues(alpha: 0.72);
    final frameBorder = chalk
        ? Colors.white.withValues(alpha: 0.16)
        : scheme.outlineVariant.withValues(alpha: 0.65);

    final captionText = asset.caption?.trim();
    final sourceText = asset.sourceLabel?.trim();
    final hasFooter =
        (captionText != null && captionText.isNotEmpty) || (sourceText != null && sourceText.isNotEmpty);

    return Semantics(
      image: true,
      label: asset.altText ?? captionText ?? sourceText ?? '白板配图',
      child: Container(
        decoration: BoxDecoration(
          color: frameBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: frameBorder, width: 1.0),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: asset.displayAspectRatio,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final size = Size(constraints.maxWidth, constraints.maxHeight);
                  if (provider == null) {
                    return _MissingAssetPlaceholder(
                      asset: asset,
                      chalk: chalk,
                    );
                  }
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      Image(
                        key: ValueKey('edu-board-image-${asset.assetId}'),
                        image: provider,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
                          if (wasSynchronouslyLoaded || frame != null) return child;
                          return _LoadingImagePlaceholder(chalk: chalk);
                        },
                        errorBuilder: (_, _, _) => _MissingAssetPlaceholder(
                          asset: asset,
                          chalk: chalk,
                        ),
                      ),
                      if (activeSpotlight case final spotlight? when progress > 0.001 && !size.isEmpty)
                        IgnorePointer(
                          child: CustomPaint(
                            key: ValueKey('edu-board-image-spotlight-${asset.assetId}'),
                            painter: EduBoardImageSpotlightPainter(
                              asset: asset,
                              spotlight: spotlight,
                              progress: progress,
                              chalk: chalk,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
            if (hasFooter)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 7),
                child: Row(
                  children: [
                    if (captionText != null && captionText.isNotEmpty)
                      Expanded(
                        child: Text(
                          captionText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: chalk ? Colors.white.withValues(alpha: 0.84) : scheme.onSurfaceVariant,
                            height: 1.3,
                          ),
                        ),
                      ),
                    if (sourceText != null && sourceText.isNotEmpty) ...[
                      if (captionText != null && captionText.isNotEmpty) const SizedBox(width: 8),
                      Flexible(
                        flex: captionText != null && captionText.isNotEmpty ? 0 : 1,
                        child: Text(
                          sourceText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: chalk ? Colors.white.withValues(alpha: 0.62) : colors.textTertiary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _LoadingImagePlaceholder extends StatelessWidget {
  const _LoadingImagePlaceholder({required this.chalk});

  final bool chalk;

  @override
  Widget build(BuildContext context) => Center(
    child: SizedBox(
      width: 20,
      height: 20,
      child: CircularProgressIndicator(
        strokeWidth: 2,
        color: chalk ? Colors.white.withValues(alpha: 0.55) : Theme.of(context).colorScheme.primary,
      ),
    ),
  );
}

class _MissingAssetPlaceholder extends StatelessWidget {
  const _MissingAssetPlaceholder({required this.asset, required this.chalk});

  final EduBoardImageAsset asset;
  final bool chalk;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = chalk ? Colors.white.withValues(alpha: 0.72) : DshColors.of(context).textTertiary;
    return Center(
      key: ValueKey('edu-board-image-missing-${asset.assetId}'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(AppIcons.imageBroken, size: 24, color: fg),
            const SizedBox(height: 6),
            Text(
              '本地配图暂不可用',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(color: fg, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}

/// Paints a letterbox-free dimmed veil + highlight ring + bounded label around
/// [spotlight] projected onto the exact fitted image pixels.
class EduBoardImageSpotlightPainter extends CustomPainter {
  const EduBoardImageSpotlightPainter({
    required this.asset,
    required this.spotlight,
    required this.progress,
    required this.chalk,
  });

  final EduBoardImageAsset asset;
  final EduBoardImageSpotlight spotlight;
  final double progress;
  final bool chalk;

  Color _accentColor() => switch (spotlight.color.trim().toLowerCase()) {
    'red' => const Color(0xFFEF4444),
    'blue' => const Color(0xFF3B82F6),
    'green' => const Color(0xFF10B981),
    'purple' => const Color(0xFFA855F7),
    _ => chalk ? const Color(0xFFFCD34D) : const Color(0xFFD97706),
  };

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || progress <= 0.001) return;
    final container = Offset.zero & size;
    final fitted = computeFittedImageRect(
      containerRect: container,
      imageWidth: asset.width.toDouble(),
      imageHeight: asset.height.toDouble(),
    );
    if (fitted.isEmpty) return;

    final target = resolveImageSpotlightRect(
      containerRect: container,
      imageWidth: asset.width.toDouble(),
      imageHeight: asset.height.toDouble(),
      spotlight: spotlight,
    );
    if (target.isEmpty) return;

    final t = Curves.easeOutCubic.transform(progress.clamp(0.0, 1.0));
    final accent = _accentColor();
    final radius = Radius.circular(math.min(8.0, math.min(target.width, target.height) * 0.25));

    // Dim only the fitted image content outside the spotlight hole.
    final veil = Path.combine(
      PathOperation.difference,
      Path()..addRect(fitted),
      Path()..addRRect(RRect.fromRectAndRadius(target, radius)),
    );
    canvas.drawPath(
      veil,
      Paint()..color = Colors.black.withValues(alpha: (chalk ? 0.50 : 0.42) * t),
    );

    canvas.drawRRect(
      RRect.fromRectAndRadius(target, radius),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..color = accent.withValues(alpha: 0.95 * t),
    );

    final label = spotlight.label?.trim();
    if (label != null && label.isNotEmpty && t > 0.35) {
      final labelAlpha = ((t - 0.35) / 0.65).clamp(0.0, 1.0);
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: labelAlpha),
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            height: 1.2,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: math.max(24.0, fitted.width - 16.0));

      const padX = 7.0;
      const padY = 3.0;
      final pillW = tp.width + padX * 2;
      final pillH = tp.height + padY * 2;
      final left = target.left
          .clamp(fitted.left + 4.0, math.max(fitted.left + 4.0, fitted.right - pillW - 4.0))
          .toDouble();
      final aboveTop = target.top - pillH - 4.0;
      final top = aboveTop >= fitted.top + 4.0
          ? aboveTop
          : math.min(fitted.bottom - pillH - 4.0, target.bottom + 4.0);
      final pillRect = Rect.fromLTWH(left, top, pillW, pillH);

      canvas.drawRRect(
        RRect.fromRectAndRadius(pillRect, const Radius.circular(6)),
        Paint()..color = accent.withValues(alpha: 0.92 * labelAlpha),
      );
      tp.paint(canvas, Offset(pillRect.left + padX, pillRect.top + padY));
    }
  }

  @override
  bool shouldRepaint(EduBoardImageSpotlightPainter old) =>
      old.asset != asset || old.spotlight != spotlight || old.progress != progress || old.chalk != chalk;
}
