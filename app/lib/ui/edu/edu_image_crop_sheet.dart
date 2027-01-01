// Cross-platform interactive box-crop and 90° rotation studio for DSH-EDU.
//
// Uses header-only inspection (`inspectEduCropImage`) and Flutter `ResizeImage`
// so preview rendering stays bounded to viewport resolution without allocating
// full-resolution RGBA buffers in the Dart heap. Actual cropping executes in a
// background isolate via `cropEduImage`.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../edu/edu_image_crop.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// Resolves which interactive crop handle [pos] targets for pixel-space [rect].
///
/// Scales corner and edge hit radii down proportionally on small crop boxes
/// (e.g. short edge `<= 16 px`) so an interior center grab zone for
/// [EduCropHandle.move] always remains reachable.
@visibleForTesting
EduCropHandle? hitTestEduCropHandle(Offset pos, Rect rect) {
  final minSide = math.min(rect.width, rect.height);
  if (minSide <= 0) return null;
  // A fixed minimum radius can consume the whole selection on a panorama.
  // Keep outside grabs generous without covering the interior move target.
  final inside = pos.dx >= rect.left && pos.dx <= rect.right && pos.dy >= rect.top && pos.dy <= rect.bottom;
  final minimum = inside ? 0.0 : 2.0;
  final cornerHitRadius = (minSide * 0.32).clamp(minimum, 28.0);
  final edgeHitRadius = (minSide * 0.24).clamp(minimum, 24.0);

  final corners = <(EduCropHandle, Offset)>[
    (EduCropHandle.topLeft, rect.topLeft),
    (EduCropHandle.topRight, rect.topRight),
    (EduCropHandle.bottomRight, rect.bottomRight),
    (EduCropHandle.bottomLeft, rect.bottomLeft),
  ];
  EduCropHandle? bestCorner;
  var bestCornerDist = cornerHitRadius;
  for (final (handle, point) in corners) {
    final dist = (pos - point).distance;
    if (dist <= bestCornerDist) {
      bestCornerDist = dist;
      bestCorner = handle;
    }
  }
  if (bestCorner != null) return bestCorner;

  final edges = <(EduCropHandle, double, bool)>[
    (
      EduCropHandle.top,
      (pos.dy - rect.top).abs(),
      pos.dx >= rect.left - edgeHitRadius && pos.dx <= rect.right + edgeHitRadius,
    ),
    (
      EduCropHandle.bottom,
      (pos.dy - rect.bottom).abs(),
      pos.dx >= rect.left - edgeHitRadius && pos.dx <= rect.right + edgeHitRadius,
    ),
    (
      EduCropHandle.left,
      (pos.dx - rect.left).abs(),
      pos.dy >= rect.top - edgeHitRadius && pos.dy <= rect.bottom + edgeHitRadius,
    ),
    (
      EduCropHandle.right,
      (pos.dx - rect.right).abs(),
      pos.dy >= rect.top - edgeHitRadius && pos.dy <= rect.bottom + edgeHitRadius,
    ),
  ];
  EduCropHandle? bestEdge;
  var bestEdgeDist = edgeHitRadius;
  for (final (handle, dist, withinSpan) in edges) {
    if (withinSpan && dist <= bestEdgeDist) {
      bestEdgeDist = dist;
      bestEdge = handle;
    }
  }
  if (bestEdge != null) return bestEdge;

  if (rect.contains(pos)) return EduCropHandle.move;
  return null;
}

/// Opens the interactive image crop & rotation studio and returns the cropped
/// image payload, or `null` when cancelled (preserving the original image).
Future<({String name, Uint8List bytes})?> showEduImageCropSheet(
  BuildContext context, {
  required String name,
  required Uint8List bytes,
}) {
  final size = MediaQuery.sizeOf(context);
  final reduced = AppMotion.reduced(context);
  final wide = size.width >= 760;
  final barrierLabel = MaterialLocalizations.of(context).modalBarrierDismissLabel;

  return showGeneralDialog<({String name, Uint8List bytes})>(
    context: context,
    useRootNavigator: false,
    barrierDismissible: false,
    barrierLabel: barrierLabel,
    barrierColor: Colors.black.withValues(alpha: wide ? 0.62 : 0.94),
    transitionDuration: reduced ? Duration.zero : AppMotion.standard,
    pageBuilder: (dialogContext, _, _) {
      if (wide) {
        final dialogWidth = math.min(760.0, size.width - 48);
        final dialogHeight = math.min(740.0, size.height - 48);
        return Center(
          child: SizedBox(
            width: dialogWidth,
            height: dialogHeight,
            child: EduImageCropSheet(name: name, bytes: bytes, isDialog: true),
          ),
        );
      }
      return SizedBox.expand(
        child: EduImageCropSheet(name: name, bytes: bytes, isDialog: false),
      );
    },
    transitionBuilder: (dialogContext, animation, _, child) {
      if (reduced) return child;
      final curved = CurvedAnimation(parent: animation, curve: AppMotion.enter, reverseCurve: AppMotion.exit);
      return FadeTransition(
        opacity: curved,
        child: wide
            ? ScaleTransition(scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved), child: child)
            : child,
      );
    },
  );
}

/// Interactive crop & rotation sheet/dialog widget.
class EduImageCropSheet extends StatefulWidget {
  const EduImageCropSheet({
    super.key,
    required this.name,
    required this.bytes,
    this.isDialog = false,
  });

  final String name;
  final Uint8List bytes;
  final bool isDialog;

  @override
  State<EduImageCropSheet> createState() => _EduImageCropSheetState();
}

class _EduImageCropSheetState extends State<EduImageCropSheet> {
  static const double _stagePadding = 22.0;

  late EduCropImageInfo _imageInfo;
  late MemoryImage _sourceImage;
  ImageProvider? _previewProvider;
  int _previewDecodeSide = 0;

  EduCropRect _cropRect = EduCropRect.full;
  int _quarterTurns = 0;
  bool _applying = false;
  bool _previewBroken = false;
  String? _applyError;

  EduCropHandle? _activeHandle;
  Offset _dragStartLocal = Offset.zero;
  EduCropRect _dragStartRect = EduCropRect.full;
  MouseCursor _hoverCursor = SystemMouseCursors.basic;

  @override
  void initState() {
    super.initState();
    _imageInfo = inspectEduCropImage(widget.bytes);
    _sourceImage = MemoryImage(widget.bytes);
  }

  @override
  void dispose() {
    _evictPreview();
    super.dispose();
  }

  void _evictPreview() {
    final provider = _previewProvider;
    if (provider == null) return;
    unawaited(provider.obtainKey(ImageConfiguration.empty).then((key) => imageCache.evict(key, includeLive: false)));
  }

  @override
  void didUpdateWidget(EduImageCropSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.bytes, widget.bytes)) {
      _evictPreview();
      _imageInfo = inspectEduCropImage(widget.bytes);
      _sourceImage = MemoryImage(widget.bytes);
      _previewProvider = null;
      _previewDecodeSide = 0;
      _cropRect = EduCropRect.full;
      _quarterTurns = 0;
      _previewBroken = false;
      _applyError = null;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_imageInfo.supported) return;
    final media = MediaQuery.of(context);
    final side = (math.max(media.size.width, media.size.height) * media.devicePixelRatio).round().clamp(320, 1600);
    if (_previewProvider == null || _previewDecodeSide != side) {
      _previewDecodeSide = side;
      _previewProvider = ResizeImage(
        _sourceImage,
        width: side,
        height: side,
        policy: ResizeImagePolicy.fit,
      );
    }
  }

  bool get _canCrop => _imageInfo.supported && !_previewBroken;

  bool get _isModified => _quarterTurns != 0 || !_cropRect.isFull;

  int get _orientedWidth => _quarterTurns.isOdd ? (_imageInfo.height ?? 1) : (_imageInfo.width ?? 1);

  int get _orientedHeight => _quarterTurns.isOdd ? (_imageInfo.width ?? 1) : (_imageInfo.height ?? 1);

  void _rotateClockwise() {
    if (!_canCrop || _applying) return;
    setState(() {
      _quarterTurns = (_quarterTurns + 1) % 4;
      _cropRect = _cropRect.rotateClockwise();
      _applyError = null;
    });
  }

  void _reset() {
    if (_applying) return;
    setState(() {
      _quarterTurns = 0;
      _cropRect = EduCropRect.full;
      _applyError = null;
    });
  }

  Future<void> _applyCrop() async {
    if (!_canCrop || _applying) return;
    setState(() {
      _applying = true;
      _applyError = null;
    });
    final result = await cropEduImage(
      bytes: widget.bytes,
      name: widget.name,
      rect: _cropRect,
      quarterTurns: _quarterTurns,
    );
    if (!mounted) return;
    if (result.ok && result.bytes != null && result.suggestedName != null) {
      Navigator.of(context).pop((name: result.suggestedName!, bytes: result.bytes!));
      return;
    }
    setState(() {
      _applying = false;
      _applyError = result.errorMessage ?? '裁剪失败，可保留原图直接使用。';
    });
  }

  Rect _computeImageRect(Size stageSize) {
    final availW = math.max(1.0, stageSize.width - _stagePadding * 2);
    final availH = math.max(1.0, stageSize.height - _stagePadding * 2);
    final aspect = _orientedWidth / math.max(1, _orientedHeight);
    double w = availW;
    double h = w / aspect;
    if (h > availH) {
      h = availH;
      w = h * aspect;
    }
    final left = (stageSize.width - w) * 0.5;
    final top = (stageSize.height - h) * 0.5;
    return Rect.fromLTWH(left, top, w, h);
  }

  Rect _cropPixelRect(Rect imageRect) => Rect.fromLTRB(
    imageRect.left + _cropRect.left * imageRect.width,
    imageRect.top + _cropRect.top * imageRect.height,
    imageRect.left + _cropRect.right * imageRect.width,
    imageRect.top + _cropRect.bottom * imageRect.height,
  );

  EduCropHandle? _hitTestHandle(Offset pos, Rect rect) => hitTestEduCropHandle(pos, rect);

  MouseCursor _cursorForHandle(EduCropHandle? handle) => switch (handle) {
    EduCropHandle.topLeft || EduCropHandle.bottomRight => SystemMouseCursors.resizeUpLeftDownRight,
    EduCropHandle.topRight || EduCropHandle.bottomLeft => SystemMouseCursors.resizeUpRightDownLeft,
    EduCropHandle.top || EduCropHandle.bottom => SystemMouseCursors.resizeUpDown,
    EduCropHandle.left || EduCropHandle.right => SystemMouseCursors.resizeLeftRight,
    EduCropHandle.move => SystemMouseCursors.grab,
    null => SystemMouseCursors.basic,
  };

  String _dimensionSummary() {
    if (!_canCrop) {
      if (_imageInfo.isAnimated) return '动图格式 · 暂不支持裁剪';
      if (_imageInfo.failureReason == EduCropFailureReason.imageTooLarge) return '分辨率超限 · 暂不支持裁剪';
      return '当前图片暂不支持裁剪';
    }
    final ow = _orientedWidth;
    final oh = _orientedHeight;
    final px = _cropRect.toPixelRect(ow, oh);
    final pctW = (_cropRect.width * 100).round().clamp(1, 100);
    final pctH = (_cropRect.height * 100).round().clamp(1, 100);
    final parts = <String>[
      '原图 ${_imageInfo.width}×${_imageInfo.height}',
      '裁切 ${px.width}×${px.height} ($pctW%×$pctH%)',
      if (_quarterTurns != 0) '旋转 ${_quarterTurns * 90}°',
    ];
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final baseTheme = Theme.of(context);
    final darkTheme = buildDarkTheme(
      accent: baseTheme.extension<DshSurfaces>()?.accent ?? AppAccent.mist,
      glassBlur: false,
    );
    const canvasBg = Color(0xFF14171A);
    const chromeBg = Color(0xFF1C2024);
    const hairline = Color(0xFF2D3339);
    final accent = darkTheme.colorScheme.primary;

    final content = PopScope<Object?>(
      canPop: !_applying,
      child: Theme(
        data: darkTheme,
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.light.copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: chromeBg,
          ),
          child: Material(
            color: canvasBg,
            shape: widget.isDialog
                ? AppShape.outlined(hairline, radius: AppShape.xl)
                : const RoundedRectangleBorder(),
            clipBehavior: Clip.antiAlias,
            child: SafeArea(
              top: !widget.isDialog,
              bottom: !widget.isDialog,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(darkTheme, chromeBg, hairline),
                  const Divider(height: 1, thickness: 1, color: hairline),
                  Expanded(
                    child: _canCrop
                        ? _buildCropStage(accent)
                        : _buildUnsupportedState(darkTheme, chromeBg, hairline),
                  ),
                  if (_applyError != null)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.sm),
                      color: darkTheme.colorScheme.errorContainer,
                      child: Row(
                        children: [
                          Icon(AppIcons.warning, size: 15, color: darkTheme.colorScheme.onErrorContainer),
                          const SizedBox(width: AppSpace.sm),
                          Expanded(
                            child: Text(
                              _applyError!,
                              style: darkTheme.textTheme.bodySmall?.copyWith(
                                color: darkTheme.colorScheme.onErrorContainer,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  const Divider(height: 1, thickness: 1, color: hairline),
                  _buildFooter(darkTheme, chromeBg, hairline, accent),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    return content;
  }

  Widget _buildHeader(ThemeData theme, Color bg, Color hairline) {
    return Container(
      color: bg,
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.sm, AppSpace.sm),
      child: Row(
        children: [
          Icon(AppIcons.fullscreen, size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '裁剪题目图片',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (widget.name.trim().isNotEmpty)
                  Text(
                    widget.name.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(color: Colors.white60),
                  ),
              ],
            ),
          ),
          IconButton(
            key: const ValueKey('edu_crop_close'),
            tooltip: '关闭',
            onPressed: _applying ? null : () => Navigator.of(context).pop(),
            icon: const Icon(AppIcons.close, size: 18, color: Colors.white70),
          ),
        ],
      ),
    );
  }

  Widget _buildCropStage(Color accent) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final stageSize = Size(constraints.maxWidth, constraints.maxHeight);
        if (stageSize.width <= 2 || stageSize.height <= 2) {
          return const SizedBox.shrink();
        }
        final imageRect = _computeImageRect(stageSize);
        final cropPxRect = _cropPixelRect(imageRect);

        return MouseRegion(
          cursor: _applying ? SystemMouseCursors.wait : _hoverCursor,
          onHover: (event) {
            if (_applying || _activeHandle != null) return;
            final nextCursor = _cursorForHandle(_hitTestHandle(event.localPosition, cropPxRect));
            if (nextCursor != _hoverCursor) {
              setState(() => _hoverCursor = nextCursor);
            }
          },
          onExit: (_) {
            if (_hoverCursor != SystemMouseCursors.basic) {
              setState(() => _hoverCursor = SystemMouseCursors.basic);
            }
          },
          child: GestureDetector(
            key: const ValueKey('edu_crop_stage'),
            behavior: HitTestBehavior.opaque,
            onPanStart: _applying
                ? null
                : (details) {
                    final handle = _hitTestHandle(details.localPosition, cropPxRect);
                    if (handle == null) return;
                    setState(() {
                      _activeHandle = handle;
                      _dragStartLocal = details.localPosition;
                      _dragStartRect = _cropRect;
                      _applyError = null;
                    });
                  },
            onPanUpdate: _applying
                ? null
                : (details) {
                    final handle = _activeHandle;
                    if (handle == null || imageRect.width <= 0 || imageRect.height <= 0) return;
                    final dx = (details.localPosition.dx - _dragStartLocal.dx) / imageRect.width;
                    final dy = (details.localPosition.dy - _dragStartLocal.dy) / imageRect.height;
                    final next = _dragStartRect.resize(handle, dx, dy, minSide: kEduCropMinSide);
                    if (next != _cropRect) {
                      setState(() => _cropRect = next);
                    }
                  },
            onPanEnd: (_) {
              if (_activeHandle != null) setState(() => _activeHandle = null);
            },
            onPanCancel: () {
              if (_activeHandle != null) setState(() => _activeHandle = null);
            },
            child: Stack(
              children: [
                Positioned.fromRect(
                  rect: imageRect,
                  child: RotatedBox(
                    quarterTurns: _quarterTurns,
                    child: Image(
                      key: const ValueKey('edu_crop_preview_image'),
                      image: _previewProvider ?? _sourceImage,
                      fit: BoxFit.fill,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) {
                        if (!_previewBroken) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted && !_previewBroken) {
                              setState(() => _previewBroken = true);
                            }
                          });
                        }
                        return const ColoredBox(
                          color: Color(0xFF1F2429),
                          child: Center(
                            child: Icon(AppIcons.imageBroken, size: 32, color: Colors.white54),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _EduCropOverlayPainter(
                        imageRect: imageRect,
                        cropRect: cropPxRect,
                        accent: accent,
                        dragging: _activeHandle != null,
                      ),
                    ),
                  ),
                ),
                if (_applying)
                  Positioned.fill(
                    child: ColoredBox(
                      color: Colors.black.withValues(alpha: 0.45),
                      child: const Center(
                        child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildUnsupportedState(ThemeData theme, Color cardBg, Color hairline) {
    final message = _previewBroken
        ? '无法预览或解析该图片内容，可保留原图直接使用。'
        : (_imageInfo.errorMessage ?? '当前图片暂不支持裁剪，可保留原图直接使用。');
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.xl),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 360),
          padding: const EdgeInsets.all(AppSpace.lg),
          decoration: ShapeDecoration(
            color: cardBg,
            shape: AppShape.outlined(hairline, radius: AppShape.lg),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _imageInfo.isAnimated ? AppIcons.warning : AppIcons.imageBroken,
                size: 32,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(height: AppSpace.md),
              Text(
                _imageInfo.isAnimated ? '暂不支持裁剪动图' : '暂不支持裁剪该图片',
                style: theme.textTheme.titleSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: AppSpace.sm),
              Text(
                message,
                key: const ValueKey('edu_crop_unsupported_message'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: Colors.white70, height: 1.5),
              ),
              const SizedBox(height: AppSpace.lg),
              FilledButton(
                key: const ValueKey('edu_crop_keep_original'),
                onPressed: () => Navigator.of(context).pop(),
                style: FilledButton.styleFrom(
                  shape: const SquircleBorder(borderRadius: AppShape.radiusMd),
                ),
                child: const Text('保留原图'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFooter(ThemeData theme, Color bg, Color hairline, Color accent) {
    return Container(
      color: bg,
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _dimensionSummary(),
                  key: const ValueKey('edu_crop_summary'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.tabular(
                    (theme.textTheme.labelSmall ?? const TextStyle(fontSize: 12)).copyWith(color: Colors.white70),
                  ),
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              TextButton.icon(
                key: const ValueKey('edu_crop_rotate'),
                onPressed: _canCrop && !_applying ? _rotateClockwise : null,
                icon: const Icon(AppIcons.refresh, size: 15),
                label: const Text('旋转'),
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                ),
              ),
              TextButton.icon(
                key: const ValueKey('edu_crop_reset'),
                onPressed: _canCrop && _isModified && !_applying ? _reset : null,
                icon: const Icon(AppIcons.restart, size: 15),
                label: const Text('重置'),
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white70,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const ValueKey('edu_crop_cancel'),
                  onPressed: _applying ? null : () => Navigator.of(context).pop(),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: BorderSide(color: hairline),
                    shape: const SquircleBorder(borderRadius: AppShape.radiusMd),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                  ),
                  child: Text(_canCrop ? '取消' : '保留原图'),
                ),
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                flex: 2,
                child: FilledButton(
                  key: const ValueKey('edu_crop_apply'),
                  onPressed: _canCrop && !_applying ? _applyCrop : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: theme.colorScheme.onPrimary,
                    shape: const SquircleBorder(borderRadius: AppShape.radiusMd),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                  ),
                  child: _applying
                      ? const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            ),
                            SizedBox(width: 8),
                            Text('裁剪中…'),
                          ],
                        )
                      : const Text('应用裁剪'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EduCropOverlayPainter extends CustomPainter {
  const _EduCropOverlayPainter({
    required this.imageRect,
    required this.cropRect,
    required this.accent,
    required this.dragging,
  });

  final Rect imageRect;
  final Rect cropRect;
  final Color accent;
  final bool dragging;

  @override
  void paint(Canvas canvas, Size size) {
    final scrimPaint = Paint()..color = Colors.black.withValues(alpha: 0.58);
    // Paint 4 surrounding rectangles instead of Path.combine so scrim rendering
    // stays fast and identical across Skia, Impeller, and headless test backends.
    if (cropRect.top > imageRect.top) {
      canvas.drawRect(Rect.fromLTRB(imageRect.left, imageRect.top, imageRect.right, cropRect.top), scrimPaint);
    }
    if (cropRect.bottom < imageRect.bottom) {
      canvas.drawRect(Rect.fromLTRB(imageRect.left, cropRect.bottom, imageRect.right, imageRect.bottom), scrimPaint);
    }
    if (cropRect.left > imageRect.left) {
      canvas.drawRect(Rect.fromLTRB(imageRect.left, cropRect.top, cropRect.left, cropRect.bottom), scrimPaint);
    }
    if (cropRect.right < imageRect.right) {
      canvas.drawRect(Rect.fromLTRB(cropRect.right, cropRect.top, imageRect.right, cropRect.bottom), scrimPaint);
    }

    // Rule-of-thirds guide lines.
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: dragging ? 0.42 : 0.24)
      ..strokeWidth = 0.8;
    for (var i = 1; i <= 2; i++) {
      final gx = cropRect.left + cropRect.width * i / 3;
      final gy = cropRect.top + cropRect.height * i / 3;
      canvas.drawLine(Offset(gx, cropRect.top), Offset(gx, cropRect.bottom), gridPaint);
      canvas.drawLine(Offset(cropRect.left, gy), Offset(cropRect.right, gy), gridPaint);
    }

    // Selection frame border.
    final borderPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.92)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    canvas.drawRect(cropRect, borderPaint);

    // 4 L-shaped corner handles + 4 centered edge handles.
    final handlePaint = Paint()
      ..color = dragging ? accent : Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round;

    final cornerArm = math.min(20.0, math.min(cropRect.width, cropRect.height) * 0.28);
    // Top-left
    canvas.drawLine(cropRect.topLeft, cropRect.topLeft + Offset(cornerArm, 0), handlePaint);
    canvas.drawLine(cropRect.topLeft, cropRect.topLeft + Offset(0, cornerArm), handlePaint);
    // Top-right
    canvas.drawLine(cropRect.topRight, cropRect.topRight + Offset(-cornerArm, 0), handlePaint);
    canvas.drawLine(cropRect.topRight, cropRect.topRight + Offset(0, cornerArm), handlePaint);
    // Bottom-left
    canvas.drawLine(cropRect.bottomLeft, cropRect.bottomLeft + Offset(cornerArm, 0), handlePaint);
    canvas.drawLine(cropRect.bottomLeft, cropRect.bottomLeft + Offset(0, -cornerArm), handlePaint);
    // Bottom-right
    canvas.drawLine(cropRect.bottomRight, cropRect.bottomRight + Offset(-cornerArm, 0), handlePaint);
    canvas.drawLine(cropRect.bottomRight, cropRect.bottomRight + Offset(0, -cornerArm), handlePaint);

    final edgeArmX = math.min(12.0, cropRect.width * 0.16);
    final edgeArmY = math.min(12.0, cropRect.height * 0.16);
    // Top & bottom edge center bars
    canvas.drawLine(
      Offset(cropRect.center.dx - edgeArmX, cropRect.top),
      Offset(cropRect.center.dx + edgeArmX, cropRect.top),
      handlePaint,
    );
    canvas.drawLine(
      Offset(cropRect.center.dx - edgeArmX, cropRect.bottom),
      Offset(cropRect.center.dx + edgeArmX, cropRect.bottom),
      handlePaint,
    );
    // Left & right edge center bars
    canvas.drawLine(
      Offset(cropRect.left, cropRect.center.dy - edgeArmY),
      Offset(cropRect.left, cropRect.center.dy + edgeArmY),
      handlePaint,
    );
    canvas.drawLine(
      Offset(cropRect.right, cropRect.center.dy - edgeArmY),
      Offset(cropRect.right, cropRect.center.dy + edgeArmY),
      handlePaint,
    );
  }

  @override
  bool shouldRepaint(_EduCropOverlayPainter oldDelegate) =>
      oldDelegate.imageRect != imageRect ||
      oldDelegate.cropRect != cropRect ||
      oldDelegate.accent != accent ||
      oldDelegate.dragging != dragging;
}
