// Standalone aspect-ratio-reserving whiteboard image stage for offline
// pre-rasterized image assets (JPEG/PNG/WebP, including pre-rasterized
// textbook/PDF page bitmaps) with interactive pan/zoom, automatic spotlight
// focusing, fullscreen lightbox viewing, letterbox-free spotlight
// highlighting, and graceful missing-asset fallback.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;

import '../../board/edu_board_image_asset.dart';
import '../../board/edu_board_visual_frame.dart';
import '../../l10n/l10n.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_board_interaction.dart';
import 'edu_board_motion.dart';

part 'edu_board_image_lightbox.dart';

const double _kDoubleTapZoomScale = 2.4;
const double _kZoomStepFactor = 1.35;

double _sanitizeMaxZoom(double raw) => raw.isFinite && raw >= 1.0 ? raw : 1.0;

double _sanitizeAutoFocusMaxZoom(double raw, double safeMaxZoom) {
  final finite = raw.isFinite && raw >= 1.0 ? raw : 1.0;
  return math.min(safeMaxZoom, finite);
}

bool _isScaleZoomed(double scale) => EduBoardImageViewportTransform(scale: scale).isZoomed;

/// Standalone whiteboard image stage displaying an offline host-allocated
/// pre-rasterized [EduBoardImageAsset] (`image/jpeg`, `image/png`, `image/webp`)
/// with deterministic aspect-ratio reservation, interactive pan/zoom, automatic
/// re-framing onto newly written spotlights, optional fullscreen lightbox
/// inspection, and a bounded placeholder whenever local bytes are unavailable.
///
/// Raw PDF decoding is intentionally out of scope for this widget; callers
/// supply pre-rasterized page image bytes or an [ImageProvider].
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
  final ValueNotifier<double> _scaleNotifier = ValueNotifier<double>(1.0);
  late final AnimationController _animController = AnimationController(
    vsync: this,
    duration: EduBoardMotion.cueSpotlight,
  )..addListener(_onAnimationTick);

  EduBoardImageViewportTransform _animFrom = EduBoardImageViewportTransform.identity;
  EduBoardImageViewportTransform _animTo = EduBoardImageViewportTransform.identity;

  Uint8List? _cachedBytes;
  MemoryImage? _cachedMemoryImage;
  Size _viewportSize = Size.zero;
  bool _zoomed = false;
  bool _decodeFailed = false;
  bool _userDetached = false;
  bool _pendingNewFocusWhileDetached = false;
  bool _appliedInitialFocus = false;
  Offset? _doubleTapDownLocal;
  RawDialogRoute<void>? _lightbox;
  ImageProvider? _lightboxProvider;
  _LightboxSyncChannel? _lightboxLiveChannel;

  double get _safeMaxZoom => _sanitizeMaxZoom(widget.maxZoom);
  double get _safeAutoFocusMaxZoom => _sanitizeAutoFocusMaxZoom(widget.autoFocusMaxZoom, _safeMaxZoom);

  ImageProvider? get _resolvedProvider => widget.imageProvider ?? _cachedMemoryImage;

  EduBoardImageViewportTransform get _currentTransform => _transformFromMatrix(_transformController.value);

  void _syncCachedProvider() {
    final bytes = widget.imageBytes;
    if (widget.imageProvider != null || bytes == null || bytes.isEmpty) {
      _cachedBytes = null;
      _cachedMemoryImage = null;
      return;
    }
    if (!identical(_cachedBytes, bytes) || _cachedMemoryImage == null) {
      _cachedBytes = bytes;
      _cachedMemoryImage = MemoryImage(bytes);
    }
  }

  _LightboxLiveState _buildLightboxLiveState() => _LightboxLiveState(
    activeSpotlight: widget.activeSpotlight,
    spotlightProgress: widget.spotlightProgress,
    chalk: widget.chalk,
    autoFocusSpotlight: widget.autoFocusSpotlight,
    maxZoom: _safeMaxZoom,
    autoFocusMaxZoom: _safeAutoFocusMaxZoom,
  );

  void _scheduleLightboxSync() {
    final live = _lightboxLiveChannel;
    if (live == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_lightboxLiveChannel, live)) {
        live.update(_buildLightboxLiveState());
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _syncCachedProvider();
    _transformController.addListener(_onTransformChanged);
  }

  @override
  void didUpdateWidget(EduBoardImageStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldProvider = _resolvedProvider;
    final wasDecodeFailed = _decodeFailed;
    _syncCachedProvider();
    final newProvider = _resolvedProvider;

    final providerChanged =
        oldWidget.imageProvider != widget.imageProvider || !identical(oldWidget.imageBytes, widget.imageBytes);
    final assetChanged = oldWidget.asset.assetId != widget.asset.assetId;
    final dimsChanged = oldWidget.asset.width != widget.asset.width || oldWidget.asset.height != widget.asset.height;
    final hadUsableProvider = oldProvider != null && !wasDecodeFailed;

    if (providerChanged || assetChanged) {
      _decodeFailed = false;
      if (assetChanged || newProvider != _lightboxProvider) {
        _retireLightbox();
      }
    }

    if (!widget.enableInteractiveZoom) {
      _retireLightbox();
      if (oldWidget.enableInteractiveZoom) {
        _animController.stop();
        _userDetached = false;
        _pendingNewFocusWhileDetached = false;
        _setTransformImmediate(EduBoardImageViewportTransform.identity, notify: false);
      }
      if (assetChanged || dimsChanged || newProvider == null) {
        _viewportSize = Size.zero;
        _appliedInitialFocus = false;
      }
      return;
    }

    if (_lightboxLiveChannel != null) {
      _scheduleLightboxSync();
    }

    if (assetChanged) {
      _animController.stop();
      _userDetached = false;
      _pendingNewFocusWhileDetached = false;
      _appliedInitialFocus = false;
      // Clear cached viewport so LayoutBuilder measures the incoming asset's
      // true aspect-ratio bounds before applying initial auto-focus.
      _viewportSize = Size.zero;
      _setTransformImmediate(EduBoardImageViewportTransform.identity, notify: false);
      return;
    }

    if (newProvider == null) {
      _animController.stop();
      _appliedInitialFocus = false;
      _viewportSize = Size.zero;
      _setTransformImmediate(EduBoardImageViewportTransform.identity, notify: false);
      return;
    }

    if (dimsChanged || !hadUsableProvider) {
      _animController.stop();
      _appliedInitialFocus = false;
      _viewportSize = Size.zero;
      if (!hadUsableProvider) {
        _userDetached = false;
        _pendingNewFocusWhileDetached = false;
      }
      _setTransformImmediate(EduBoardImageViewportTransform.identity, notify: false);
      return;
    }

    if (oldWidget.maxZoom != widget.maxZoom && _viewportSize.width > 0 && _viewportSize.height > 0) {
      final clamped = clampEduImageViewportTransform(
        viewportSize: _viewportSize,
        scale: _currentTransform.scale,
        translation: _currentTransform.translation,
        minScale: 1.0,
        maxScale: _safeMaxZoom,
      );
      _setTransformImmediate(clamped, notify: false);
    }

    final spotlightChanged = oldWidget.activeSpotlight != widget.activeSpotlight;
    final autoFocusEnabledNow = !oldWidget.autoFocusSpotlight && widget.autoFocusSpotlight;
    final interactiveEnabledNow = !oldWidget.enableInteractiveZoom && widget.enableInteractiveZoom;
    if ((spotlightChanged || autoFocusEnabledNow || interactiveEnabledNow) && widget.autoFocusSpotlight) {
      if (_userDetached) {
        _pendingNewFocusWhileDetached = widget.activeSpotlight != null;
      } else if (_viewportSize.width > 0 && _viewportSize.height > 0) {
        final target = _autoFocusTargetFor(widget.activeSpotlight, _viewportSize);
        _animateTo(target, animate: !interactiveEnabledNow, notifyImmediate: false);
      }
    } else if (!widget.autoFocusSpotlight && _pendingNewFocusWhileDetached) {
      _pendingNewFocusWhileDetached = false;
    }
  }

  @override
  void dispose() {
    _retireLightbox();
    _cachedBytes = null;
    _cachedMemoryImage = null;
    _animController.removeListener(_onAnimationTick);
    _animController.dispose();
    _transformController.removeListener(_onTransformChanged);
    _transformController.dispose();
    _scaleNotifier.dispose();
    super.dispose();
  }

  void _onTransformChanged() {
    final next = _transformFromMatrix(_transformController.value);
    if ((next.scale - _scaleNotifier.value).abs() > 0.005) {
      _scaleNotifier.value = next.scale;
    }
    final nextZoomed = next.isZoomed;
    if (nextZoomed != _zoomed) {
      if (mounted) {
        setState(() => _zoomed = nextZoomed);
      } else {
        _zoomed = nextZoomed;
      }
    }
  }

  void _onAnimationTick() {
    final t = EduBoardMotion.cueDrawCurve.transform(_animController.value);
    final frame = EduBoardImageViewportTransform.lerp(_animFrom, _animTo, t);
    _transformController.value = _matrixFromTransform(frame);
  }

  EduBoardImageViewportTransform _autoFocusTargetFor(EduBoardImageSpotlight? spotlight, Size viewport) {
    if (!widget.enableInteractiveZoom || spotlight == null || _resolvedProvider == null || _decodeFailed) {
      return EduBoardImageViewportTransform.identity;
    }
    return computeEduImageAutoFocusTransform(
      viewportSize: viewport,
      imageWidth: widget.asset.width.toDouble(),
      imageHeight: widget.asset.height.toDouble(),
      spotlight: spotlight,
      minScale: 1.0,
      maxScale: _safeAutoFocusMaxZoom,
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
            maxScale: _safeMaxZoom,
          )
        : target;
    final nextZoomed = clamped.isZoomed;
    final zoomedChanged = nextZoomed != _zoomed;
    _zoomed = nextZoomed;
    if ((clamped.scale - _scaleNotifier.value).abs() > 0.005) {
      _scaleNotifier.value = clamped.scale;
    }
    _transformController.value = _matrixFromTransform(clamped);
    if (notify && zoomedChanged && mounted) {
      setState(() {});
    }
  }

  void _animateTo(EduBoardImageViewportTransform target, {required bool animate, bool notifyImmediate = true}) {
    if (!widget.enableInteractiveZoom || _viewportSize.width <= 0 || _viewportSize.height <= 0) return;
    final clamped = clampEduImageViewportTransform(
      viewportSize: _viewportSize,
      scale: target.scale,
      translation: target.translation,
      minScale: 1.0,
      maxScale: _safeMaxZoom,
    );
    final reducedMotion = mounted && EduBoardMotion.reduced(context);
    final current = _currentTransform;
    final alreadyThere =
        (current.scale - clamped.scale).abs() < 0.005 && (current.translation - clamped.translation).distance < 0.5;
    if (!animate || reducedMotion || alreadyThere) {
      _setTransformImmediate(clamped, notify: notifyImmediate);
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
      if (!mounted || !widget.enableInteractiveZoom || _decodeFailed || _resolvedProvider == null) return;
      if (!_userDetached && widget.autoFocusSpotlight && widget.activeSpotlight != null) {
        _setTransformImmediate(_autoFocusTargetFor(widget.activeSpotlight, _viewportSize));
      } else if (sizeChanged && _zoomed) {
        final cur = _currentTransform;
        _setTransformImmediate(
          clampEduImageViewportTransform(
            viewportSize: _viewportSize,
            scale: cur.scale,
            translation: cur.translation,
            minScale: 1.0,
            maxScale: _safeMaxZoom,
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
    if (!widget.enableInteractiveZoom || _viewportSize.width <= 0 || _viewportSize.height <= 0) return;
    final cur = _currentTransform;
    final targetScale = (cur.scale * factor).clamp(1.0, _safeMaxZoom).toDouble();
    final next = computeEduImageFocalZoomTransform(
      viewportSize: _viewportSize,
      current: cur,
      targetScale: targetScale,
      focalPoint: Offset(_viewportSize.width * 0.5, _viewportSize.height * 0.5),
      minScale: 1.0,
      maxScale: _safeMaxZoom,
    );
    final nextDetached = next.isZoomed || widget.activeSpotlight != null;
    if (_userDetached != nextDetached || (!nextDetached && _pendingNewFocusWhileDetached)) {
      setState(() {
        _userDetached = nextDetached;
        if (!nextDetached) _pendingNewFocusWhileDetached = false;
      });
    }
    EduBoardGestureLock.edited(context, componentId: 'image');
    _animateTo(next, animate: true);
  }

  void _resetToFullPage() {
    final nextDetached = widget.activeSpotlight != null;
    setState(() {
      _userDetached = nextDetached;
      if (!nextDetached) _pendingNewFocusWhileDetached = false;
    });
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
    EduBoardGestureLock.edited(context, componentId: 'image');
    if (_scaleNotifier.value > 1.15) {
      final nextDetached = widget.activeSpotlight != null;
      if (_userDetached != nextDetached || (!nextDetached && _pendingNewFocusWhileDetached)) {
        setState(() {
          _userDetached = nextDetached;
          if (!nextDetached) _pendingNewFocusWhileDetached = false;
        });
      }
      _animateTo(EduBoardImageViewportTransform.identity, animate: true);
      return;
    }
    if (!_userDetached) {
      setState(() => _userDetached = true);
    }
    final next = computeEduImageFocalZoomTransform(
      viewportSize: _viewportSize,
      current: _currentTransform,
      targetScale: math.min(_safeMaxZoom, _kDoubleTapZoomScale),
      focalPoint: focal,
      minScale: 1.0,
      maxScale: _safeMaxZoom,
    );
    _animateTo(next, animate: true);
  }

  void _retireLightbox() {
    final route = _lightbox;
    final liveChannel = _lightboxLiveChannel;
    if (route == null) return;
    _lightbox = null;
    _lightboxProvider = null;
    _lightboxLiveChannel = null;
    // Widget updates and disposal can run while the navigator is building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final navigator = route.navigator;
      if (navigator != null && navigator.mounted && route.isActive) {
        navigator.removeRoute(route);
      } else {
        liveChannel?.dispose();
      }
    });
  }

  Future<void> _openLightbox(ImageProvider provider) async {
    if (_lightbox != null || !widget.enableInteractiveZoom || _decodeFailed) return;
    EduBoardGestureLock.edited(context, componentId: 'image');
    final liveChannel = _LightboxSyncChannel(_buildLightboxLiveState());
    final route = _imageLightboxRoute(
      context,
      asset: widget.asset,
      imageProvider: provider,
      initialState: liveChannel.value,
      liveChannel: liveChannel,
      initiallyDetached: _userDetached,
    );
    _lightbox = route;
    _lightboxProvider = provider;
    _lightboxLiveChannel = liveChannel;
    try {
      await Navigator.of(context, rootNavigator: true).push(route);
    } finally {
      if (identical(_lightbox, route)) {
        _lightbox = null;
        _lightboxProvider = null;
        _lightboxLiveChannel = null;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final l10n = context.l10n;
    final reducedMotion = EduBoardMotion.reduced(context);
    final progress = reducedMotion ? 1.0 : widget.spotlightProgress.clamp(0.0, 1.0);
    final provider = _resolvedProvider;
    final inBoardCanvas = EduBoardGestureLock.maybeOf(context) != null;

    final frameBg = widget.chalk ? const Color(0xFF1A2D26) : scheme.surfaceContainerLow.withValues(alpha: 0.72);
    final frameBorder = widget.chalk ? Colors.white.withValues(alpha: 0.16) : scheme.outlineVariant.withValues(alpha: 0.65);

    final captionText = widget.asset.caption?.trim();
    final sourceText = widget.asset.sourceLabel?.trim();
    final imageAltLabel = widget.asset.altText ?? captionText ?? sourceText ?? l10n.eduBoardImageAltFallback;
    final hasFooter = (captionText != null && captionText.isNotEmpty) || (sourceText != null && sourceText.isNotEmpty);
    final showZoomControls = widget.enableInteractiveZoom && provider != null && !_decodeFailed;
    final showRefocusPill =
        showZoomControls && widget.autoFocusSpotlight && widget.activeSpotlight != null && _userDetached;

    return Container(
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
                ? _MissingAssetPlaceholder(asset: widget.asset, chalk: widget.chalk, semanticLabel: imageAltLabel)
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final viewport = constraints.biggest;
                      _handleViewportMeasured(viewport);
                      final imageWidget = Semantics(
                        image: true,
                        label: imageAltLabel,
                        child: RepaintBoundary(
                          child: Image(
                            key: ValueKey('edu-board-image-${widget.asset.assetId}'),
                            image: provider,
                            fit: BoxFit.contain,
                            frameBuilder: (context, child, frame, _) {
                              if (frame == null) return _LoadingImagePlaceholder(chalk: widget.chalk);
                              final spotlight = widget.activeSpotlight;
                              if (spotlight == null || progress <= 0.001) return child;
                              return ValueListenableBuilder<double>(
                                valueListenable: _scaleNotifier,
                                builder: (_, scale, paintedChild) => CustomPaint(
                                  key: ValueKey('edu-board-image-spotlight-${widget.asset.assetId}'),
                                  foregroundPainter: EduBoardImageSpotlightPainter(
                                    asset: widget.asset,
                                    spotlight: spotlight,
                                    progress: progress,
                                    chalk: widget.chalk,
                                    viewportScale: widget.enableInteractiveZoom ? scale : 1.0,
                                  ),
                                  child: paintedChild,
                                ),
                                child: child,
                              );
                            },
                            errorBuilder: (_, _, _) {
                              if (!_decodeFailed) {
                                WidgetsBinding.instance.addPostFrameCallback((_) {
                                  if (mounted && !_decodeFailed) {
                                    _retireLightbox();
                                    _setTransformImmediate(EduBoardImageViewportTransform.identity, notify: false);
                                    setState(() => _decodeFailed = true);
                                  }
                                });
                              }
                              return _MissingAssetPlaceholder(
                                asset: widget.asset,
                                chalk: widget.chalk,
                                semanticLabel: imageAltLabel,
                              );
                            },
                          ),
                        ),
                      );

                      final Widget interactiveBody;
                      if (!widget.enableInteractiveZoom || _decodeFailed) {
                        interactiveBody = imageWidget;
                      } else {
                        interactiveBody = _ConditionalBoardGestureLock(
                          active: _zoomed,
                          componentId: 'image',
                          child: GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onDoubleTapDown: (details) => _doubleTapDownLocal = details.localPosition,
                            onDoubleTap: _handleDoubleTap,
                            child: InteractiveViewer(
                              key: ValueKey('edu-board-image-viewer-${widget.asset.assetId}'),
                              transformationController: _transformController,
                              minScale: 1.0,
                              maxScale: _safeMaxZoom,
                              panEnabled: !inBoardCanvas || _zoomed,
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
                                  label: _pendingNewFocusWhileDetached
                                      ? l10n.eduBoardImageRefocusNew
                                      : l10n.eduBoardImageRefocus,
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
                                    child: ValueListenableBuilder<double>(
                                      valueListenable: _scaleNotifier,
                                      builder: (_, scale, _) {
                                        final zoomed = _isScaleZoomed(scale);
                                        return _ImageZoomToolbar(
                                          assetId: widget.asset.assetId,
                                          scale: scale,
                                          compact: compactBar,
                                          chalk: widget.chalk,
                                          showInlineRefocus: showRefocusPill && compactBar,
                                          pendingNewFocus: _pendingNewFocusWhileDetached,
                                          onRefocus: _refocusActiveSpotlight,
                                          onZoomOut: zoomed ? () => _zoomByFactor(1 / _kZoomStepFactor) : null,
                                          onReset: zoomed ? _resetToFullPage : null,
                                          onZoomIn: scale < _safeMaxZoom - 0.01
                                              ? () => _zoomByFactor(_kZoomStepFactor)
                                              : null,
                                          onFullscreen: () => _openLightbox(provider),
                                        );
                                      },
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
    );
  }
}

/// Engages [EduBoardGestureLock] whenever [active] is true (e.g. image zoomed
/// beyond `1.0x`) OR two or more accepted pointers touch the image
/// simultaneously (multi-finger pinch starting from `1.0x`), without reparenting
/// or remounting [child] so ongoing gestures and decoded image state stay
/// intact. Single-finger touches at `1.0x` remain unlocked so the parent board
/// pans normally.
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
  final _rawPointers = <int, PointerDownEvent>{};
  final _lockedPointers = <int, EduBoardInteractionContact>{};
  EduBoardGestureLock? _lock;

  bool get _shouldLock => widget.active || _rawPointers.length >= 2;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = context.dependOnInheritedWidgetOfExactType<EduBoardGestureLock>();
    final lockChanged = _lock != null &&
        (next == null ||
            _lock!.stepId != next.stepId ||
            _lock!.onLockChanged != next.onLockChanged ||
            _lock!.onContact != next.onContact);
    if (lockChanged) _cancelAll();
    _lock = next;
  }

  @override
  void didUpdateWidget(_ConditionalBoardGestureLock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active && _rawPointers.isNotEmpty) {
      _engageLocks();
    }
  }

  void _engageLocks() {
    final lock = _lock;
    if (lock == null) return;
    for (final pointer in _rawPointers.keys) {
      if (_lockedPointers.containsKey(pointer)) continue;
      final contact = EduBoardInteractionContact(
        stepId: lock.stepId ?? '',
        componentId: widget.componentId,
        pointerId: pointer,
      );
      final wasEmpty = _lockedPointers.isEmpty;
      _lockedPointers[pointer] = contact;
      if (wasEmpty) lock.onLockChanged(true);
      lock.onContact?.call(contact, EduBoardContactPhase.down);
    }
  }

  void _onDown(PointerDownEvent event) {
    final lock = _lock;
    if (lock == null || lock.acceptsPointer?.call(event) == false) return;
    _rawPointers[event.pointer] = event;
    if (_shouldLock) _engageLocks();
  }

  void _onEnd(int pointer, EduBoardContactPhase phase) {
    _rawPointers.remove(pointer);
    final contact = _lockedPointers.remove(pointer);
    if (contact == null) return;
    _lock?.onContact?.call(contact, phase);
    if (_lockedPointers.isEmpty) _lock?.onLockChanged(false);
  }

  void _cancelAll() {
    _rawPointers.clear();
    for (final pointer in _lockedPointers.keys.toList()) {
      final contact = _lockedPointers.remove(pointer);
      if (contact == null) continue;
      _lock?.onContact?.call(contact, EduBoardContactPhase.cancel);
      if (_lockedPointers.isEmpty) _lock?.onLockChanged(false);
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
    required this.compact,
    required this.chalk,
    required this.showInlineRefocus,
    required this.pendingNewFocus,
    required this.onRefocus,
    required this.onZoomOut,
    required this.onReset,
    required this.onZoomIn,
    required this.onFullscreen,
  });

  final String assetId;
  final double scale;
  final bool compact;
  final bool chalk;
  final bool showInlineRefocus;
  final bool pendingNewFocus;
  final VoidCallback onRefocus;
  final VoidCallback? onZoomOut;
  final VoidCallback? onReset;
  final VoidCallback? onZoomIn;
  final VoidCallback onFullscreen;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final warningColor = DshColors.of(context).warning;
    final bg = chalk ? Colors.black.withValues(alpha: 0.62) : Colors.black.withValues(alpha: 0.58);
    final border = Colors.white.withValues(alpha: 0.16);
    final percentText = '${(scale * 100).round()}%';

    return Material(
      color: bg,
      shape: StadiumBorder(side: BorderSide(color: border)),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: compact ? 3 : 4, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showInlineRefocus) ...[
              _ToolbarIconTap(
                key: ValueKey('edu-board-image-refocus-$assetId'),
                icon: AppIcons.search,
                tooltip: pendingNewFocus ? l10n.eduBoardImageRefocusNew : l10n.eduBoardImageRefocus,
                fg: pendingNewFocus ? warningColor : Colors.white,
                minTargetSize: 32,
                onTap: onRefocus,
              ),
              const SizedBox(width: 2),
            ],
            if (!compact) ...[
              _ToolbarIconTap(
                key: ValueKey('edu-board-image-zoom-out-$assetId'),
                icon: AppIcons.decrement,
                tooltip: l10n.eduBoardImageZoomOut,
                fg: Colors.white,
                minTargetSize: 32,
                onTap: onZoomOut,
              ),
              _ZoomPercentResetButton(
                key: ValueKey('edu-board-image-zoom-reset-$assetId'),
                percentText: percentText,
                tooltip: l10n.eduBoardImageResetZoom,
                minWidth: 36,
                minHeight: 32,
                fontSize: 11,
                onTap: onReset,
              ),
              _ToolbarIconTap(
                key: ValueKey('edu-board-image-zoom-in-$assetId'),
                icon: AppIcons.increment,
                tooltip: l10n.eduBoardImageZoomIn,
                fg: Colors.white,
                minTargetSize: 32,
                onTap: onZoomIn,
              ),
              Container(
                width: 1,
                height: 14,
                margin: const EdgeInsets.symmetric(horizontal: 2),
                color: Colors.white.withValues(alpha: 0.22),
              ),
            ],
            _ToolbarIconTap(
              key: ValueKey('edu-board-image-fullscreen-$assetId'),
              icon: AppIcons.fullscreen,
              tooltip: l10n.eduBoardImageFullscreen,
              fg: Colors.white,
              minTargetSize: 32,
              onTap: onFullscreen,
            ),
          ],
        ),
      ),
    );
  }
}

class _ZoomPercentResetButton extends StatelessWidget {
  const _ZoomPercentResetButton({
    super.key,
    required this.percentText,
    required this.tooltip,
    required this.minWidth,
    required this.minHeight,
    required this.fontSize,
    required this.onTap,
  });

  final String percentText;
  final String tooltip;
  final double minWidth;
  final double minHeight;
  final double fontSize;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: '$tooltip $percentText',
      excludeSemantics: true,
      child: Tooltip(
        message: tooltip,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: minWidth, minHeight: minHeight),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Center(
                widthFactor: 1.0,
                child: Text(
                  percentText,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: Colors.white,
                    fontSize: fontSize,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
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

class _ImageOverlayPillButton extends StatelessWidget {
  const _ImageOverlayPillButton({
    super.key,
    required this.label,
    required this.icon,
    required this.highlighted,
    required this.chalk,
    required this.onTap,
    this.minHeight = 32,
  });

  final String label;
  final IconData icon;
  final bool highlighted;
  final bool chalk;
  final VoidCallback onTap;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final colors = DshColors.of(context);
    final bg = highlighted ? colors.warning.withValues(alpha: 0.94) : Colors.black.withValues(alpha: chalk ? 0.68 : 0.60);
    final fg = highlighted ? colors.onWarning : Colors.white;
    return Semantics(
      button: true,
      enabled: true,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minHeight),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 13, color: fg),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: fg,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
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
    this.minTargetSize = 32,
    this.iconSize = 15,
  });

  final IconData icon;
  final String tooltip;
  final Color fg;
  final VoidCallback? onTap;
  final double minTargetSize;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: tooltip,
      excludeSemantics: true,
      child: Tooltip(
        message: tooltip,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: minTargetSize, minHeight: minTargetSize),
            child: Center(
              widthFactor: 1.0,
              heightFactor: 1.0,
              child: Icon(icon, size: iconSize, color: onTap == null ? fg.withValues(alpha: 0.34) : fg),
            ),
          ),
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
  const _MissingAssetPlaceholder({
    required this.asset,
    required this.chalk,
    this.semanticLabel,
  });

  final EduBoardImageAsset asset;
  final bool chalk;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final fg = chalk ? Colors.white.withValues(alpha: 0.72) : DshColors.of(context).textTertiary;
    return Semantics(
      image: true,
      label: semanticLabel ?? l10n.eduBoardImageMissing,
      child: Center(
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
                  l10n.eduBoardImageMissing,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(color: fg, fontWeight: FontWeight.w600),
                ),
              ],
            ),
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

    final t = EduBoardMotion.cueDrawCurve.transform(progress.clamp(0.0, 1.0));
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
