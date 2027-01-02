// Aspect-ratio-reserving whiteboard image stage with interactive pan/zoom,
// automatic spotlight focusing on newly written annotations, fullscreen
// lightbox viewing, letterbox-free spotlight highlighting, and graceful
// missing-asset fallback.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../board/edu_board_image_asset.dart';
import '../../board/edu_board_visual_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_board_interaction.dart';

const Duration _kAutoFocusDuration = Duration(milliseconds: 280);
const double _kDoubleTapZoomScale = 2.4;
const double _kZoomStepFactor = 1.35;

/// Displays an offline host-allocated [EduBoardImageAsset] with deterministic
/// aspect-ratio reservation, interactive pan/zoom, automatic re-framing onto
/// newly written spotlights, optional fullscreen lightbox inspection, and a
/// bounded placeholder whenever local bytes are unavailable.
class EduBoardImageStage extends StatefulWidget {
  const EduBoardImageStage({
    super.key,
    required this.asset,
    this.imageBytes,
    this.imageProvider,
    this.activeSpotlight,
    this.spotlightProgress = 1.0,
    this.chalk = false,
    this.enableInteractiveZoom = true,
    this.autoFocusSpotlight = true,
    this.maxZoom = 5.0,
    this.autoFocusMaxZoom = 3.2,
  });

  final EduBoardImageAsset asset;
  final Uint8List? imageBytes;
  final ImageProvider? imageProvider;
  final EduBoardImageSpotlight? activeSpotlight;
  final double spotlightProgress;
  final bool chalk;

  /// Enables inline pan/zoom, double-tap focal zoom, floating zoom controls,
  /// and the fullscreen lightbox.
  final bool enableInteractiveZoom;

  /// When true, automatically zooms and centers onto [activeSpotlight] when a
  /// new spotlight or asset arrives, unless the user has manually panned/zoomed.
  final bool autoFocusSpotlight;

  /// Maximum interactive zoom factor (inline & fullscreen lightbox).
  final double maxZoom;

  /// Maximum automatic zoom factor when framing [activeSpotlight] so context
  /// lines remain readable without over-magnifying tiny phrases.
  final double autoFocusMaxZoom;

  @override
  State<EduBoardImageStage> createState() => _EduBoardImageStageState();
}

class _EduBoardImageStageState extends State<EduBoardImageStage> with SingleTickerProviderStateMixin {
  final TransformationController _transformController = TransformationController();
  late final AnimationController _animController = AnimationController(
    vsync: this,
    duration: _kAutoFocusDuration,
  )..addListener(_onAnimationTick);

  EduBoardImageViewportTransform _animFrom = EduBoardImageViewportTransform.identity;
  EduBoardImageViewportTransform _animTo = EduBoardImageViewportTransform.identity;

  Uint8List? _cachedBytes;
  MemoryImage? _cachedMemoryImage;
  Size _viewportSize = Size.zero;
  double _currentScale = 1.0;
  bool _decodeFailed = false;
  bool _userDetached = false;
  bool _pendingNewFocusWhileDetached = false;
  bool _appliedInitialFocus = false;
  Offset? _doubleTapDownLocal;
  RawDialogRoute<void>? _lightbox;

  ImageProvider? get _resolvedProvider {
    if (widget.imageProvider != null) return widget.imageProvider;
    final bytes = widget.imageBytes;
    if (bytes != null && bytes.isNotEmpty) {
      if (!identical(_cachedBytes, bytes) || _cachedMemoryImage == null) {
        _cachedBytes = bytes;
        _cachedMemoryImage = MemoryImage(bytes);
      }
      return _cachedMemoryImage;
    }
    return null;
  }

  bool get _isZoomed => _currentScale > 1.01;

  EduBoardImageViewportTransform get _currentTransform => _transformFromMatrix(_transformController.value);

  @override
  void initState() {
    super.initState();
    _transformController.addListener(_onTransformChanged);
  }

  @override
  void didUpdateWidget(EduBoardImageStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final providerChanged =
        oldWidget.imageProvider != widget.imageProvider || !identical(oldWidget.imageBytes, widget.imageBytes);
    final assetChanged = oldWidget.asset.assetId != widget.asset.assetId;
    if (providerChanged || assetChanged) {
      _decodeFailed = false;
      if (assetChanged || _resolvedProvider != _lightboxProvider) _retireLightbox();
    }

    if (assetChanged) {
      _animController.stop();
      _userDetached = false;
      _pendingNewFocusWhileDetached = false;
      _appliedInitialFocus = false;
      // A placeholder has no image to focus. Let the first real layout apply it even at the same size.
      if (_viewportSize.width > 0 && _viewportSize.height > 0 && _resolvedProvider != null) {
        _appliedInitialFocus = true;
        final target = widget.autoFocusSpotlight
            ? _autoFocusTargetFor(widget.activeSpotlight, _viewportSize)
            : EduBoardImageViewportTransform.identity;
        _setTransformImmediate(target, notify: false);
      } else {
        _setTransformImmediate(EduBoardImageViewportTransform.identity, notify: false);
      }
      return;
    }

    final spotlightChanged = oldWidget.activeSpotlight != widget.activeSpotlight;
    final autoFocusEnabledNow = !oldWidget.autoFocusSpotlight && widget.autoFocusSpotlight;
    if ((spotlightChanged || autoFocusEnabledNow) && widget.autoFocusSpotlight) {
      if (_userDetached) {
        _pendingNewFocusWhileDetached = widget.activeSpotlight != null;
      } else if (_viewportSize.width > 0 && _viewportSize.height > 0) {
        final target = _autoFocusTargetFor(widget.activeSpotlight, _viewportSize);
        _animateTo(target, animate: true);
      }
    } else if (!widget.autoFocusSpotlight && _pendingNewFocusWhileDetached) {
      _pendingNewFocusWhileDetached = false;
    }
  }

  @override
  void dispose() {
    _retireLightbox();
    _transformController.removeListener(_onTransformChanged);
    _transformController.dispose();
    _animController.removeListener(_onAnimationTick);
    _animController.dispose();
    super.dispose();
  }

  void _onTransformChanged() {
    final nextScale = _transformFromMatrix(_transformController.value).scale;
    if ((nextScale - _currentScale).abs() > 0.005) {
      if (mounted) {
        setState(() => _currentScale = nextScale);
      } else {
        _currentScale = nextScale;
      }
    }
  }

  void _onAnimationTick() {
    final t = Curves.easeOutCubic.transform(_animController.value);
    final frame = EduBoardImageViewportTransform.lerp(_animFrom, _animTo, t);
    _transformController.value = _matrixFromTransform(frame);
  }

  EduBoardImageViewportTransform _autoFocusTargetFor(EduBoardImageSpotlight? spotlight, Size viewport) {
    if (spotlight == null || _resolvedProvider == null || _decodeFailed) {
      return EduBoardImageViewportTransform.identity;
    }
    return computeEduImageAutoFocusTransform(
      viewportSize: viewport,
      imageWidth: widget.asset.width.toDouble(),
      imageHeight: widget.asset.height.toDouble(),
      spotlight: spotlight,
      minScale: 1.0,
      maxScale: math.min(widget.maxZoom, widget.autoFocusMaxZoom),
    );
  }

  void _setTransformImmediate(EduBoardImageViewportTransform target, {bool notify = true}) {
    _animController.stop();
    final clamped = _viewportSize.width > 0 && _viewportSize.height > 0
        ? clampEduImageViewportTransform(
            viewportSize: _viewportSize,
            scale: target.scale,
            translation: target.translation,
            minScale: 1.0,
            maxScale: widget.maxZoom,
          )
        : target;
    final scaleChanged = (clamped.scale - _currentScale).abs() > 0.005;
    _currentScale = clamped.scale;
    _transformController.value = _matrixFromTransform(clamped);
    if (notify && scaleChanged && mounted) {
      setState(() {});
    }
  }

  void _animateTo(EduBoardImageViewportTransform target, {required bool animate}) {
    if (_viewportSize.width <= 0 || _viewportSize.height <= 0) return;
    final clamped = clampEduImageViewportTransform(
      viewportSize: _viewportSize,
      scale: target.scale,
      translation: target.translation,
      minScale: 1.0,
      maxScale: widget.maxZoom,
    );
    final reducedMotion = mounted && (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    final current = _currentTransform;
    final alreadyThere =
        (current.scale - clamped.scale).abs() < 0.005 && (current.translation - clamped.translation).distance < 0.5;
    if (!animate || reducedMotion || alreadyThere) {
      _setTransformImmediate(clamped);
      return;
    }
    _animFrom = current;
    _animTo = clamped;
    _animController.forward(from: 0.0);
  }

  void _handleViewportMeasured(Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final firstMeasure = !_appliedInitialFocus;
    final sizeChanged = (size.width - _viewportSize.width).abs() > 0.5 || (size.height - _viewportSize.height).abs() > 0.5;
    if (!firstMeasure && !sizeChanged) return;
    _viewportSize = size;
    _appliedInitialFocus = true;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_userDetached && widget.autoFocusSpotlight && widget.activeSpotlight != null) {
        _setTransformImmediate(_autoFocusTargetFor(widget.activeSpotlight, _viewportSize));
      } else if (sizeChanged && _isZoomed) {
        final cur = _currentTransform;
        _setTransformImmediate(
          clampEduImageViewportTransform(
            viewportSize: _viewportSize,
            scale: cur.scale,
            translation: cur.translation,
            minScale: 1.0,
            maxScale: widget.maxZoom,
          ),
        );
      }
    });
  }

  void _onInteractionStart(ScaleStartDetails _) {
    _animController.stop();
    if (!_userDetached) {
      setState(() => _userDetached = true);
    }
    EduBoardGestureLock.edited(context, componentId: 'image');
  }

  void _zoomByFactor(double factor) {
    if (_viewportSize.width <= 0 || _viewportSize.height <= 0) return;
    final cur = _currentTransform;
    final targetScale = (cur.scale * factor).clamp(1.0, widget.maxZoom).toDouble();
    final next = computeEduImageFocalZoomTransform(
      viewportSize: _viewportSize,
      current: cur,
      targetScale: targetScale,
      focalPoint: Offset(_viewportSize.width * 0.5, _viewportSize.height * 0.5),
      minScale: 1.0,
      maxScale: widget.maxZoom,
    );
    setState(() => _userDetached = true);
    EduBoardGestureLock.edited(context, componentId: 'image');
    _animateTo(next, animate: true);
  }

  void _resetToFullPage() {
    setState(() => _userDetached = widget.activeSpotlight != null);
    EduBoardGestureLock.edited(context, componentId: 'image');
    _animateTo(EduBoardImageViewportTransform.identity, animate: true);
  }

  void _refocusActiveSpotlight() {
    setState(() {
      _userDetached = false;
      _pendingNewFocusWhileDetached = false;
    });
    EduBoardGestureLock.edited(context, componentId: 'image');
    _animateTo(_autoFocusTargetFor(widget.activeSpotlight, _viewportSize), animate: true);
  }

  void _handleDoubleTap() {
    if (!widget.enableInteractiveZoom || _viewportSize.width <= 0 || _viewportSize.height <= 0) return;
    final focal = _doubleTapDownLocal ?? Offset(_viewportSize.width * 0.5, _viewportSize.height * 0.5);
    setState(() => _userDetached = true);
    EduBoardGestureLock.edited(context, componentId: 'image');
    if (_currentScale > 1.15) {
      _animateTo(EduBoardImageViewportTransform.identity, animate: true);
      return;
    }
    final next = computeEduImageFocalZoomTransform(
      viewportSize: _viewportSize,
      current: _currentTransform,
      targetScale: math.min(widget.maxZoom, _kDoubleTapZoomScale),
      focalPoint: focal,
      minScale: 1.0,
      maxScale: widget.maxZoom,
    );
    _animateTo(next, animate: true);
  }

  ImageProvider? _lightboxProvider;

  void _retireLightbox() {
    final route = _lightbox;
    if (route == null) return;
    _lightbox = null;
    _lightboxProvider = null;
    // Widget updates and disposal can run while the navigator is building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final navigator = route.navigator;
      if (navigator != null && navigator.mounted && route.isActive) navigator.removeRoute(route);
    });
  }

  Future<void> _openLightbox(ImageProvider provider) async {
    if (_lightbox != null) return;
    EduBoardGestureLock.edited(context, componentId: 'image');
    final route = _imageLightboxRoute(
      context,
      asset: widget.asset,
      imageProvider: provider,
      activeSpotlight: widget.activeSpotlight,
      spotlightProgress: widget.spotlightProgress,
      chalk: widget.chalk,
      autoFocusSpotlight: widget.autoFocusSpotlight && !_userDetached,
      maxZoom: widget.maxZoom,
      autoFocusMaxZoom: widget.autoFocusMaxZoom,
    );
    _lightbox = route;
    _lightboxProvider = provider;
    try {
      await Navigator.of(context).push(route);
    } finally {
      if (identical(_lightbox, route)) {
        _lightbox = null;
        _lightboxProvider = null;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final progress = reducedMotion ? 1.0 : widget.spotlightProgress.clamp(0.0, 1.0);
    final provider = _resolvedProvider;
    final inBoardCanvas = EduBoardGestureLock.maybeOf(context) != null;

    final frameBg = widget.chalk ? const Color(0xFF1A2D26) : scheme.surfaceContainerLow.withValues(alpha: 0.72);
    final frameBorder = widget.chalk ? Colors.white.withValues(alpha: 0.16) : scheme.outlineVariant.withValues(alpha: 0.65);

    final captionText = widget.asset.caption?.trim();
    final sourceText = widget.asset.sourceLabel?.trim();
    final hasFooter = (captionText != null && captionText.isNotEmpty) || (sourceText != null && sourceText.isNotEmpty);
    final showZoomControls = widget.enableInteractiveZoom && provider != null && !_decodeFailed;
    final showRefocusPill =
        showZoomControls && widget.autoFocusSpotlight && widget.activeSpotlight != null && _userDetached;

    return Semantics(
      image: true,
      label: widget.asset.altText ?? captionText ?? sourceText ?? '白板配图',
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
              aspectRatio: widget.asset.displayAspectRatio,
              child: provider == null
                  ? _MissingAssetPlaceholder(asset: widget.asset, chalk: widget.chalk)
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        final viewport = constraints.biggest;
                        _handleViewportMeasured(viewport);
                        final imageWidget = Image(
                          key: ValueKey('edu-board-image-${widget.asset.assetId}'),
                          image: provider,
                          fit: BoxFit.contain,
                          frameBuilder: (context, child, frame, _) {
                            if (frame == null) return _LoadingImagePlaceholder(chalk: widget.chalk);
                            final spotlight = widget.activeSpotlight;
                            if (spotlight == null || progress <= 0.001) return child;
                            return CustomPaint(
                              key: ValueKey('edu-board-image-spotlight-${widget.asset.assetId}'),
                              foregroundPainter: EduBoardImageSpotlightPainter(
                                asset: widget.asset,
                                spotlight: spotlight,
                                progress: progress,
                                chalk: widget.chalk,
                                viewportScale: _currentScale,
                              ),
                              child: child,
                            );
                          },
                          errorBuilder: (_, _, _) {
                            if (!_decodeFailed) {
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (mounted && !_decodeFailed) {
                                  setState(() => _decodeFailed = true);
                                }
                              });
                            }
                            return _MissingAssetPlaceholder(asset: widget.asset, chalk: widget.chalk);
                          },
                        );

                        final Widget interactiveBody;
                        if (!widget.enableInteractiveZoom || _decodeFailed) {
                          interactiveBody = imageWidget;
                        } else {
                          interactiveBody = _ConditionalBoardGestureLock(
                            active: _isZoomed,
                            componentId: 'image',
                            child: GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onDoubleTapDown: (details) => _doubleTapDownLocal = details.localPosition,
                              onDoubleTap: _handleDoubleTap,
                              child: InteractiveViewer(
                                key: ValueKey('edu-board-image-viewer-${widget.asset.assetId}'),
                                transformationController: _transformController,
                                minScale: 1.0,
                                maxScale: widget.maxZoom,
                                panEnabled: !inBoardCanvas || _isZoomed,
                                scaleEnabled: true,
                                boundaryMargin: EdgeInsets.zero,
                                onInteractionStart: _onInteractionStart,
                                child: SizedBox(
                                  width: viewport.width,
                                  height: viewport.height,
                                  child: imageWidget,
                                ),
                              ),
                            ),
                          );
                        }

                        final compactBar = viewport.width < 220 || viewport.height < 84;
                        return Stack(
                          fit: StackFit.expand,
                          children: [
                            interactiveBody,
                            if (showRefocusPill && !compactBar)
                              Positioned(
                                top: 6,
                                right: 6,
                                child: EduBoardInteractiveZone(
                                  componentId: 'image_controls',
                                  child: _ImageOverlayPillButton(
                                    key: ValueKey('edu-board-image-refocus-${widget.asset.assetId}'),
                                    label: _pendingNewFocusWhileDetached ? '聚焦新内容' : '回到聚焦',
                                    icon: AppIcons.search,
                                    highlighted: _pendingNewFocusWhileDetached,
                                    chalk: widget.chalk,
                                    onTap: _refocusActiveSpotlight,
                                  ),
                                ),
                              ),
                            if (showZoomControls)
                              Positioned(
                                left: 6,
                                right: 6,
                                bottom: 6,
                                child: Align(
                                  alignment: Alignment.bottomRight,
                                  child: EduBoardInteractiveZone(
                                    componentId: 'image_controls',
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment: Alignment.bottomRight,
                                      child: _ImageZoomToolbar(
                                        assetId: widget.asset.assetId,
                                        scale: _currentScale,
                                        maxZoom: widget.maxZoom,
                                        compact: compactBar,
                                        chalk: widget.chalk,
                                        showInlineRefocus: showRefocusPill && compactBar,
                                        onRefocus: _refocusActiveSpotlight,
                                        onZoomOut: _currentScale > 1.01 ? () => _zoomByFactor(1 / _kZoomStepFactor) : null,
                                        onReset: _isZoomed ? _resetToFullPage : null,
                                        onZoomIn: _currentScale < widget.maxZoom - 0.01
                                            ? () => _zoomByFactor(_kZoomStepFactor)
                                            : null,
                                        onFullscreen: () => _openLightbox(provider),
                                      ),
                                    ),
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
                            color: widget.chalk ? Colors.white.withValues(alpha: 0.84) : scheme.onSurfaceVariant,
                            height: 1.3,
                          ),
                        ),
                      ),
                    if (sourceText != null && sourceText.isNotEmpty) ...[
                      if (captionText != null && captionText.isNotEmpty) const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          sourceText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: widget.chalk ? Colors.white.withValues(alpha: 0.62) : colors.textTertiary,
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

/// Opens a fullscreen interactive `1.0x–5.0x` lightbox for inspecting dense
/// textbook/PDF pages and whiteboard diagrams with synchronized spotlights.
Future<void> showEduBoardImageLightbox(
  BuildContext context, {
  required EduBoardImageAsset asset,
  required ImageProvider imageProvider,
  EduBoardImageSpotlight? activeSpotlight,
  double spotlightProgress = 1.0,
  bool chalk = false,
  bool autoFocusSpotlight = true,
  double maxZoom = 5.0,
  double autoFocusMaxZoom = 3.2,
}) => Navigator.of(context).push(_imageLightboxRoute(
  context,
  asset: asset,
  imageProvider: imageProvider,
  activeSpotlight: activeSpotlight,
  spotlightProgress: spotlightProgress,
  chalk: chalk,
  autoFocusSpotlight: autoFocusSpotlight,
  maxZoom: maxZoom,
  autoFocusMaxZoom: autoFocusMaxZoom,
));

RawDialogRoute<void> _imageLightboxRoute(
  BuildContext context, {
  required EduBoardImageAsset asset,
  required ImageProvider imageProvider,
  required EduBoardImageSpotlight? activeSpotlight,
  required double spotlightProgress,
  required bool chalk,
  required bool autoFocusSpotlight,
  required double maxZoom,
  required double autoFocusMaxZoom,
}) {
  final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  final barrierLabel = MaterialLocalizations.of(context).modalBarrierDismissLabel;
  return RawDialogRoute<void>(
    barrierDismissible: true,
    barrierLabel: barrierLabel,
    barrierColor: Colors.black.withValues(alpha: 0.82),
    transitionDuration: reduced ? Duration.zero : const Duration(milliseconds: 200),
    pageBuilder: (dialogContext, _, _) => _EduBoardImageLightboxDialog(
      asset: asset,
      imageProvider: imageProvider,
      activeSpotlight: activeSpotlight,
      spotlightProgress: spotlightProgress,
      chalk: chalk,
      autoFocusSpotlight: autoFocusSpotlight,
      maxZoom: maxZoom,
      autoFocusMaxZoom: autoFocusMaxZoom,
    ),
    transitionBuilder: (dialogContext, animation, _, child) {
      if (reduced) return child;
      return FadeTransition(opacity: animation.drive(CurveTween(curve: Curves.easeOutCubic)), child: child);
    },
  );
}

class _EduBoardImageLightboxDialog extends StatefulWidget {
  const _EduBoardImageLightboxDialog({
    required this.asset,
    required this.imageProvider,
    required this.activeSpotlight,
    required this.spotlightProgress,
    required this.chalk,
    required this.autoFocusSpotlight,
    required this.maxZoom,
    required this.autoFocusMaxZoom,
  });

  final EduBoardImageAsset asset;
  final ImageProvider imageProvider;
  final EduBoardImageSpotlight? activeSpotlight;
  final double spotlightProgress;
  final bool chalk;
  final bool autoFocusSpotlight;
  final double maxZoom;
  final double autoFocusMaxZoom;

  @override
  State<_EduBoardImageLightboxDialog> createState() => _EduBoardImageLightboxDialogState();
}

class _EduBoardImageLightboxDialogState extends State<_EduBoardImageLightboxDialog>
    with SingleTickerProviderStateMixin {
  final TransformationController _controller = TransformationController();
  late final AnimationController _animController = AnimationController(
    vsync: this,
    duration: _kAutoFocusDuration,
  )..addListener(_onAnimTick);

  EduBoardImageViewportTransform _animFrom = EduBoardImageViewportTransform.identity;
  EduBoardImageViewportTransform _animTo = EduBoardImageViewportTransform.identity;
  Size _viewportSize = Size.zero;
  double _currentScale = 1.0;
  bool _appliedInitialFocus = false;
  Offset? _doubleTapDownLocal;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTransformChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onTransformChanged);
    _controller.dispose();
    _animController.removeListener(_onAnimTick);
    _animController.dispose();
    super.dispose();
  }

  void _onTransformChanged() {
    final nextScale = _transformFromMatrix(_controller.value).scale;
    if ((nextScale - _currentScale).abs() > 0.005 && mounted) {
      setState(() => _currentScale = nextScale);
    }
  }

  void _onAnimTick() {
    final t = Curves.easeOutCubic.transform(_animController.value);
    _controller.value = _matrixFromTransform(EduBoardImageViewportTransform.lerp(_animFrom, _animTo, t));
  }

  void _animateTo(EduBoardImageViewportTransform target, {bool animate = true}) {
    if (_viewportSize.width <= 0 || _viewportSize.height <= 0) return;
    final clamped = clampEduImageViewportTransform(
      viewportSize: _viewportSize,
      scale: target.scale,
      translation: target.translation,
      minScale: 1.0,
      maxScale: widget.maxZoom,
    );
    final reduced = mounted && (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (!animate || reduced) {
      _animController.stop();
      _controller.value = _matrixFromTransform(clamped);
      return;
    }
    _animFrom = _transformFromMatrix(_controller.value);
    _animTo = clamped;
    _animController.forward(from: 0.0);
  }

  void _zoomByFactor(double factor) {
    if (_viewportSize.width <= 0 || _viewportSize.height <= 0) return;
    final cur = _transformFromMatrix(_controller.value);
    final next = computeEduImageFocalZoomTransform(
      viewportSize: _viewportSize,
      current: cur,
      targetScale: (cur.scale * factor).clamp(1.0, widget.maxZoom).toDouble(),
      focalPoint: Offset(_viewportSize.width * 0.5, _viewportSize.height * 0.5),
      minScale: 1.0,
      maxScale: widget.maxZoom,
    );
    _animateTo(next);
  }

  void _focusSpotlight({bool animate = true}) {
    final target = computeEduImageAutoFocusTransform(
      viewportSize: _viewportSize,
      imageWidth: widget.asset.width.toDouble(),
      imageHeight: widget.asset.height.toDouble(),
      spotlight: widget.activeSpotlight,
      minScale: 1.0,
      maxScale: math.min(widget.maxZoom, widget.autoFocusMaxZoom),
    );
    _animateTo(target, animate: animate);
  }

  void _handleDoubleTap() {
    if (_viewportSize.width <= 0 || _viewportSize.height <= 0) return;
    if (_currentScale > 1.15) {
      _animateTo(EduBoardImageViewportTransform.identity);
      return;
    }
    final focal = _doubleTapDownLocal ?? Offset(_viewportSize.width * 0.5, _viewportSize.height * 0.5);
    final next = computeEduImageFocalZoomTransform(
      viewportSize: _viewportSize,
      current: _transformFromMatrix(_controller.value),
      targetScale: math.min(widget.maxZoom, 2.5),
      focalPoint: focal,
      minScale: 1.0,
      maxScale: widget.maxZoom,
    );
    _animateTo(next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = widget.asset.caption?.trim().isNotEmpty == true
        ? widget.asset.caption!.trim()
        : (widget.asset.sourceLabel?.trim().isNotEmpty == true ? widget.asset.sourceLabel!.trim() : '原图预览');
    final progress = (MediaQuery.maybeDisableAnimationsOf(context) ?? false)
        ? 1.0
        : widget.spotlightProgress.clamp(0.0, 1.0);

    return Scaffold(
      key: ValueKey('edu-board-lightbox-${widget.asset.assetId}'),
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (widget.activeSpotlight != null) ...[
                    const SizedBox(width: 8),
                    _ImageOverlayPillButton(
                      key: const ValueKey('edu-board-lightbox-refocus'),
                      label: '聚焦高亮',
                      icon: AppIcons.search,
                      highlighted: false,
                      chalk: true,
                      onTap: _focusSpotlight,
                    ),
                  ],
                  const SizedBox(width: 8),
                  IconButton(
                    key: const ValueKey('edu-board-lightbox-close'),
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(AppIcons.close, color: Colors.white, size: 20),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final size = constraints.biggest;
                    if (size.width > 0 && size.height > 0) {
                      final first = !_appliedInitialFocus;
                      _viewportSize = size;
                      if (first) {
                        _appliedInitialFocus = true;
                        if (widget.autoFocusSpotlight && widget.activeSpotlight != null) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted) _focusSpotlight(animate: false);
                          });
                        }
                      }
                    }
                    final image = Image(
                      image: widget.imageProvider,
                      fit: BoxFit.contain,
                      frameBuilder: (context, child, frame, _) {
                        if (frame == null) return const _LoadingImagePlaceholder(chalk: true);
                        final spotlight = widget.activeSpotlight;
                        if (spotlight == null || progress <= 0.001) return child;
                        return CustomPaint(
                          foregroundPainter: EduBoardImageSpotlightPainter(
                            asset: widget.asset,
                            spotlight: spotlight,
                            progress: progress,
                            chalk: true,
                            viewportScale: _currentScale,
                          ),
                          child: child,
                        );
                      },
                      errorBuilder: (_, _, _) => _MissingAssetPlaceholder(asset: widget.asset, chalk: true),
                    );
                    return GestureDetector(
                      onDoubleTapDown: (details) => _doubleTapDownLocal = details.localPosition,
                      onDoubleTap: _handleDoubleTap,
                      child: InteractiveViewer(
                        key: const ValueKey('edu-board-lightbox-viewer'),
                        transformationController: _controller,
                        minScale: 1.0,
                        maxScale: widget.maxZoom,
                        onInteractionStart: (_) => _animController.stop(),
                        child: SizedBox(width: size.width, height: size.height, child: image),
                      ),
                    );
                  },
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              child: Material(
                color: Colors.black.withValues(alpha: 0.62),
                shape: StadiumBorder(side: BorderSide(color: Colors.white.withValues(alpha: 0.16))),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _ToolbarIconTap(
                        key: const ValueKey('edu-board-lightbox-zoom-out'),
                        icon: AppIcons.decrement,
                        tooltip: '缩小',
                        fg: Colors.white,
                        onTap: _currentScale > 1.01 ? () => _zoomByFactor(1 / _kZoomStepFactor) : null,
                      ),
                      const SizedBox(width: 4),
                      InkWell(
                        key: const ValueKey('edu-board-lightbox-reset'),
                        borderRadius: BorderRadius.circular(999),
                        onTap: _currentScale > 1.01 ? () => _animateTo(EduBoardImageViewportTransform.identity) : null,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          child: Text(
                            '${(_currentScale * 100).round()}%',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      _ToolbarIconTap(
                        key: const ValueKey('edu-board-lightbox-zoom-in'),
                        icon: AppIcons.increment,
                        tooltip: '放大',
                        fg: Colors.white,
                        onTap: _currentScale < widget.maxZoom - 0.01 ? () => _zoomByFactor(_kZoomStepFactor) : null,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Engages [EduBoardGestureLock] only while [active] is true (e.g. when the
/// image is zoomed in beyond `1.0x`), without reparenting or remounting
/// [child] so ongoing gestures and decoded image state stay intact.
class _ConditionalBoardGestureLock extends StatefulWidget {
  const _ConditionalBoardGestureLock({
    required this.active,
    required this.componentId,
    required this.child,
  });

  final bool active;
  final String componentId;
  final Widget child;

  @override
  State<_ConditionalBoardGestureLock> createState() => _ConditionalBoardGestureLockState();
}

class _ConditionalBoardGestureLockState extends State<_ConditionalBoardGestureLock> {
  final _pointers = <int, EduBoardInteractionContact>{};
  EduBoardGestureLock? _lock;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = context.dependOnInheritedWidgetOfExactType<EduBoardGestureLock>();
    if (_lock?.stepId != next?.stepId) _cancelAll();
    _lock = next;
  }

  void _onDown(PointerDownEvent event) {
    if (!widget.active) return;
    final lock = _lock;
    if (lock == null || lock.acceptsPointer?.call(event) == false) return;
    final contact = EduBoardInteractionContact(
      stepId: lock.stepId ?? '',
      componentId: widget.componentId,
      pointerId: event.pointer,
    );
    _pointers[event.pointer] = contact;
    if (_pointers.length == 1) lock.onLockChanged(true);
    lock.onContact?.call(contact, EduBoardContactPhase.down);
  }

  void _onEnd(int pointer, EduBoardContactPhase phase) {
    final contact = _pointers.remove(pointer);
    if (contact == null) return;
    _lock?.onContact?.call(contact, phase);
    if (_pointers.isEmpty) _lock?.onLockChanged(false);
  }

  void _cancelAll() {
    for (final pointer in _pointers.keys.toList()) {
      _onEnd(pointer, EduBoardContactPhase.cancel);
    }
  }

  @override
  void dispose() {
    _cancelAll();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: _onDown,
    onPointerUp: (e) => _onEnd(e.pointer, EduBoardContactPhase.up),
    onPointerCancel: (e) => _onEnd(e.pointer, EduBoardContactPhase.cancel),
    child: widget.child,
  );
}

class _ImageZoomToolbar extends StatelessWidget {
  const _ImageZoomToolbar({
    required this.assetId,
    required this.scale,
    required this.maxZoom,
    required this.compact,
    required this.chalk,
    required this.showInlineRefocus,
    required this.onRefocus,
    required this.onZoomOut,
    required this.onReset,
    required this.onZoomIn,
    required this.onFullscreen,
  });

  final String assetId;
  final double scale;
  final double maxZoom;
  final bool compact;
  final bool chalk;
  final bool showInlineRefocus;
  final VoidCallback onRefocus;
  final VoidCallback? onZoomOut;
  final VoidCallback? onReset;
  final VoidCallback? onZoomIn;
  final VoidCallback onFullscreen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bg = chalk ? Colors.black.withValues(alpha: 0.62) : Colors.black.withValues(alpha: 0.58);
    final border = Colors.white.withValues(alpha: 0.16);
    final percentText = '${(scale * 100).round()}%';

    return Material(
      color: bg,
      shape: StadiumBorder(side: BorderSide(color: border)),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: compact ? 4 : 6, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showInlineRefocus) ...[
              _ToolbarIconTap(
                key: ValueKey('edu-board-image-refocus-$assetId'),
                icon: AppIcons.search,
                tooltip: '回到聚焦',
                fg: const Color(0xFFFCD34D),
                onTap: onRefocus,
              ),
              const SizedBox(width: 2),
            ],
            if (!compact) ...[
              _ToolbarIconTap(
                key: ValueKey('edu-board-image-zoom-out-$assetId'),
                icon: AppIcons.decrement,
                tooltip: '缩小',
                fg: Colors.white,
                onTap: onZoomOut,
              ),
              InkWell(
                key: ValueKey('edu-board-image-zoom-reset-$assetId'),
                borderRadius: BorderRadius.circular(999),
                onTap: onReset,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                  child: Text(
                    percentText,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              _ToolbarIconTap(
                key: ValueKey('edu-board-image-zoom-in-$assetId'),
                icon: AppIcons.increment,
                tooltip: '放大',
                fg: Colors.white,
                onTap: onZoomIn,
              ),
              Container(
                width: 1,
                height: 12,
                margin: const EdgeInsets.symmetric(horizontal: 3),
                color: Colors.white.withValues(alpha: 0.22),
              ),
            ],
            _ToolbarIconTap(
              key: ValueKey('edu-board-image-fullscreen-$assetId'),
              icon: AppIcons.fullscreen,
              tooltip: '全屏缩放查看',
              fg: Colors.white,
              onTap: onFullscreen,
            ),
          ],
        ),
      ),
    );
  }
}

class _ImageOverlayPillButton extends StatelessWidget {
  const _ImageOverlayPillButton({
    super.key,
    required this.label,
    required this.icon,
    required this.highlighted,
    required this.chalk,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool highlighted;
  final bool chalk;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = highlighted
        ? const Color(0xFFD97706).withValues(alpha: 0.94)
        : Colors.black.withValues(alpha: chalk ? 0.68 : 0.60);
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(999),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 12, color: Colors.white),
              const SizedBox(width: 4),
              Text(
                label,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ToolbarIconTap extends StatelessWidget {
  const _ToolbarIconTap({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.fg,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final Color fg;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(icon, size: 14, color: onTap == null ? fg.withValues(alpha: 0.34) : fg),
        ),
      ),
    );
  }
}

Matrix4 _matrixFromTransform(EduBoardImageViewportTransform t) {
  final m = Matrix4.identity();
  m.storage[0] = t.scale;
  m.storage[5] = t.scale;
  m.storage[12] = t.translation.dx;
  m.storage[13] = t.translation.dy;
  return m;
}

EduBoardImageViewportTransform _transformFromMatrix(Matrix4 m) {
  final scale = m.getMaxScaleOnAxis();
  return EduBoardImageViewportTransform(
    scale: scale.isFinite && scale > 0 ? scale : 1.0,
    translation: Offset(
      m.storage[12].isFinite ? m.storage[12] : 0.0,
      m.storage[13].isFinite ? m.storage[13] : 0.0,
    ),
  );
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
        child: FittedBox(
          fit: BoxFit.scaleDown,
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
    this.viewportScale = 1.0,
  });

  final EduBoardImageAsset asset;
  final EduBoardImageSpotlight spotlight;
  final double progress;
  final bool chalk;
  final double viewportScale;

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
    final strokeScale = math.sqrt(viewportScale.isFinite ? viewportScale.clamp(1.0, 5.0) : 1.0);

    canvas.save();
    canvas.clipRect(fitted);
    // Dim only the fitted image content outside the spotlight hole.
    final veil = Path.combine(
      PathOperation.difference,
      Path()..addRect(fitted),
      Path()..addRRect(RRect.fromRectAndRadius(target, radius)),
    );
    canvas.drawPath(veil, Paint()..color = Colors.black.withValues(alpha: (chalk ? 0.50 : 0.42) * t));

    canvas.drawRRect(
      RRect.fromRectAndRadius(target, radius),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2 / strokeScale
        ..color = accent.withValues(alpha: 0.95 * t),
    );

    final label = spotlight.label?.trim();
    if (label != null && label.isNotEmpty && t > 0.35 && fitted.width >= 46 && fitted.height >= 28) {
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
      )..layout(maxWidth: fitted.width - 22.0);

      const padX = 7.0;
      const padY = 3.0;
      final pillW = tp.width + padX * 2;
      final pillH = tp.height + padY * 2;
      final left = target.left
          .clamp(fitted.left + 4.0, math.max(fitted.left + 4.0, fitted.right - pillW - 4.0))
          .toDouble();
      final aboveTop = target.top - pillH - 4.0;
      final top = aboveTop >= fitted.top + 4.0 ? aboveTop : math.min(fitted.bottom - pillH - 4.0, target.bottom + 4.0);
      final pillRect = Rect.fromLTWH(left, top, pillW, pillH);

      canvas.drawRRect(
        RRect.fromRectAndRadius(pillRect, const Radius.circular(6)),
        Paint()..color = accent.withValues(alpha: 0.92 * labelAlpha),
      );
      tp.paint(canvas, Offset(pillRect.left + padX, pillRect.top + padY));
      tp.dispose();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(EduBoardImageSpotlightPainter old) =>
      old.asset != asset ||
      old.spotlight != spotlight ||
      old.progress != progress ||
      old.chalk != chalk ||
      (old.viewportScale - viewportScale).abs() > 0.02;
}
