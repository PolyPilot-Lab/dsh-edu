// Fullscreen interactive lightbox for inspecting offline pre-rasterized
// whiteboard images and textbook/PDF page bitmaps with live spotlight sync,
// resize clamping, accessible 48dp controls, and backdrop/Escape dismissal.

part of 'edu_board_image_stage.dart';

final class _LightboxLiveState {
  const _LightboxLiveState({
    required this.activeSpotlight,
    required this.spotlightProgress,
    required this.chalk,
    required this.autoFocusSpotlight,
    required this.maxZoom,
    required this.autoFocusMaxZoom,
  });

  final EduBoardImageSpotlight? activeSpotlight;
  final double spotlightProgress;
  final bool chalk;
  final bool autoFocusSpotlight;
  final double maxZoom;
  final double autoFocusMaxZoom;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _LightboxLiveState &&
          activeSpotlight == other.activeSpotlight &&
          spotlightProgress == other.spotlightProgress &&
          chalk == other.chalk &&
          autoFocusSpotlight == other.autoFocusSpotlight &&
          maxZoom == other.maxZoom &&
          autoFocusMaxZoom == other.autoFocusMaxZoom;

  @override
  int get hashCode =>
      Object.hash(activeSpotlight, spotlightProgress, chalk, autoFocusSpotlight, maxZoom, autoFocusMaxZoom);
}

final class _LightboxSyncChannel {
  _LightboxSyncChannel(_LightboxLiveState initial) : _notifier = ValueNotifier<_LightboxLiveState>(initial);

  final ValueNotifier<_LightboxLiveState> _notifier;
  bool _disposed = false;

  _LightboxLiveState get value => _notifier.value;

  void update(_LightboxLiveState next) {
    if (_disposed) return;
    _notifier.value = next;
  }

  void addListener(VoidCallback listener) {
    if (_disposed) return;
    _notifier.addListener(listener);
  }

  void removeListener(VoidCallback listener) {
    if (_disposed) return;
    _notifier.removeListener(listener);
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _notifier.dispose();
  }
}

/// Opens a fullscreen interactive `1.0x–5.0x` lightbox for inspecting dense
/// pre-rasterized textbook/PDF page images and whiteboard diagrams with
/// spotlight highlighting.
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
  bool useRootNavigator = true,
}) {
  final safeMax = _sanitizeMaxZoom(maxZoom);
  final safeAutoMax = _sanitizeAutoFocusMaxZoom(autoFocusMaxZoom, safeMax);
  return Navigator.of(context, rootNavigator: useRootNavigator).push(
    _imageLightboxRoute(
      context,
      asset: asset,
      imageProvider: imageProvider,
      initialState: _LightboxLiveState(
        activeSpotlight: activeSpotlight,
        spotlightProgress: spotlightProgress,
        chalk: chalk,
        autoFocusSpotlight: autoFocusSpotlight,
        maxZoom: safeMax,
        autoFocusMaxZoom: safeAutoMax,
      ),
    ),
  );
}

RawDialogRoute<void> _imageLightboxRoute(
  BuildContext context, {
  required EduBoardImageAsset asset,
  required ImageProvider imageProvider,
  required _LightboxLiveState initialState,
  _LightboxSyncChannel? liveChannel,
  bool initiallyDetached = false,
}) {
  final reduced = EduBoardMotion.reduced(context);
  final barrierLabel = MaterialLocalizations.of(context).modalBarrierDismissLabel;
  return RawDialogRoute<void>(
    barrierDismissible: true,
    barrierLabel: barrierLabel,
    barrierColor: Colors.black.withValues(alpha: 0.82),
    transitionDuration: reduced ? Duration.zero : EduBoardMotion.hudIn,
    pageBuilder: (dialogContext, _, _) => _EduBoardImageLightboxDialog(
      asset: asset,
      imageProvider: imageProvider,
      initialState: initialState,
      liveChannel: liveChannel,
      initiallyDetached: initiallyDetached,
    ),
    transitionBuilder: (dialogContext, animation, _, child) {
      if (reduced) return child;
      return FadeTransition(opacity: animation.drive(CurveTween(curve: EduBoardMotion.cueDrawCurve)), child: child);
    },
  );
}

class _EduBoardImageLightboxDialog extends StatefulWidget {
  const _EduBoardImageLightboxDialog({
    required this.asset,
    required this.imageProvider,
    required this.initialState,
    this.liveChannel,
    this.initiallyDetached = false,
  });

  final EduBoardImageAsset asset;
  final ImageProvider imageProvider;
  final _LightboxLiveState initialState;
  final _LightboxSyncChannel? liveChannel;
  final bool initiallyDetached;

  @override
  State<_EduBoardImageLightboxDialog> createState() => _EduBoardImageLightboxDialogState();
}

class _EduBoardImageLightboxDialogState extends State<_EduBoardImageLightboxDialog>
    with SingleTickerProviderStateMixin {
  final TransformationController _controller = TransformationController();
  final ValueNotifier<double> _scaleNotifier = ValueNotifier<double>(1.0);
  late final AnimationController _animController = AnimationController(
    vsync: this,
    duration: EduBoardMotion.cueSpotlight,
  )..addListener(_onAnimTick);

  late _LightboxLiveState _live = widget.liveChannel?.value ?? widget.initialState;
  EduBoardImageViewportTransform _animFrom = EduBoardImageViewportTransform.identity;
  EduBoardImageViewportTransform _animTo = EduBoardImageViewportTransform.identity;
  Size _viewportSize = Size.zero;
  bool _zoomed = false;
  bool _decodeFailed = false;
  late bool _userDetached = widget.initiallyDetached;
  bool _pendingNewFocusWhileDetached = false;
  bool _appliedInitialFocus = false;
  Offset? _doubleTapDownLocal;

  double get _safeMaxZoom => _sanitizeMaxZoom(_live.maxZoom);
  double get _safeAutoFocusMaxZoom => _sanitizeAutoFocusMaxZoom(_live.autoFocusMaxZoom, _safeMaxZoom);

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTransformChanged);
    widget.liveChannel?.addListener(_onLiveStateChanged);
  }

  @override
  void didUpdateWidget(_EduBoardImageLightboxDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.liveChannel != widget.liveChannel) {
      oldWidget.liveChannel?.removeListener(_onLiveStateChanged);
      widget.liveChannel?.addListener(_onLiveStateChanged);
      _live = widget.liveChannel?.value ?? widget.initialState;
    }
  }

  @override
  void dispose() {
    widget.liveChannel?.removeListener(_onLiveStateChanged);
    widget.liveChannel?.dispose();
    _animController.removeListener(_onAnimTick);
    _animController.dispose();
    _controller.removeListener(_onTransformChanged);
    _controller.dispose();
    _scaleNotifier.dispose();
    super.dispose();
  }

  void _onLiveStateChanged() {
    final next = widget.liveChannel?.value;
    if (next == null || !mounted) return;
    final prev = _live;
    final spotlightChanged = prev.activeSpotlight != next.activeSpotlight;
    final maxZoomDecreased = _sanitizeMaxZoom(next.maxZoom) < _sanitizeMaxZoom(prev.maxZoom);
    setState(() {
      _live = next;
      if (spotlightChanged && _userDetached) {
        _pendingNewFocusWhileDetached = next.activeSpotlight != null;
      } else if (next.activeSpotlight == null) {
        _pendingNewFocusWhileDetached = false;
      }
    });

    if (_decodeFailed || _viewportSize.width <= 0 || _viewportSize.height <= 0) return;

    if (maxZoomDecreased) {
      final cur = _transformFromMatrix(_controller.value);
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

    if (spotlightChanged && !_userDetached && next.autoFocusSpotlight) {
      _focusSpotlight(animate: true);
    }
  }

  void _onTransformChanged() {
    final next = _transformFromMatrix(_controller.value);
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

  void _onAnimTick() {
    final t = EduBoardMotion.cueDrawCurve.transform(_animController.value);
    _controller.value = _matrixFromTransform(EduBoardImageViewportTransform.lerp(_animFrom, _animTo, t));
  }

  void _setTransformImmediate(EduBoardImageViewportTransform target) {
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
    if ((clamped.scale - _scaleNotifier.value).abs() > 0.005) {
      _scaleNotifier.value = clamped.scale;
    }
    _zoomed = clamped.isZoomed;
    _controller.value = _matrixFromTransform(clamped);
  }

  void _animateTo(EduBoardImageViewportTransform target, {bool animate = true}) {
    if (_decodeFailed || _viewportSize.width <= 0 || _viewportSize.height <= 0) return;
    final clamped = clampEduImageViewportTransform(
      viewportSize: _viewportSize,
      scale: target.scale,
      translation: target.translation,
      minScale: 1.0,
      maxScale: _safeMaxZoom,
    );
    final reduced = mounted && EduBoardMotion.reduced(context);
    final current = _transformFromMatrix(_controller.value);
    final alreadyThere =
        (current.scale - clamped.scale).abs() < 0.005 && (current.translation - clamped.translation).distance < 0.5;
    if (!animate || reduced || alreadyThere) {
      _setTransformImmediate(clamped);
      return;
    }
    _animFrom = current;
    _animTo = clamped;
    _animController.forward(from: 0.0);
  }

  void _handleViewportMeasured(Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final first = !_appliedInitialFocus;
    final sizeChanged = (size.width - _viewportSize.width).abs() > 0.5 || (size.height - _viewportSize.height).abs() > 0.5;
    if (!first && !sizeChanged) return;
    _viewportSize = size;
    _appliedInitialFocus = true;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _decodeFailed) return;
      if (first) {
        if (!_userDetached && _live.autoFocusSpotlight && _live.activeSpotlight != null) {
          _focusSpotlight(animate: false);
        }
        return;
      }
      if (sizeChanged) {
        if (!_userDetached && _live.autoFocusSpotlight && _live.activeSpotlight != null) {
          _focusSpotlight(animate: false);
        } else if (_zoomed) {
          final cur = _transformFromMatrix(_controller.value);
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
      }
    });
  }

  void _zoomByFactor(double factor) {
    if (_decodeFailed || _viewportSize.width <= 0 || _viewportSize.height <= 0) return;
    final cur = _transformFromMatrix(_controller.value);
    final next = computeEduImageFocalZoomTransform(
      viewportSize: _viewportSize,
      current: cur,
      targetScale: (cur.scale * factor).clamp(1.0, _safeMaxZoom).toDouble(),
      focalPoint: Offset(_viewportSize.width * 0.5, _viewportSize.height * 0.5),
      minScale: 1.0,
      maxScale: _safeMaxZoom,
    );
    final nextDetached = next.isZoomed || _live.activeSpotlight != null;
    if (_userDetached != nextDetached || (!nextDetached && _pendingNewFocusWhileDetached)) {
      setState(() {
        _userDetached = nextDetached;
        if (!nextDetached) _pendingNewFocusWhileDetached = false;
      });
    }
    _animateTo(next);
  }

  void _resetToFullPage() {
    final nextDetached = _live.activeSpotlight != null;
    setState(() {
      _userDetached = nextDetached;
      if (!nextDetached) _pendingNewFocusWhileDetached = false;
    });
    _animateTo(EduBoardImageViewportTransform.identity);
  }

  void _focusSpotlight({bool animate = true}) {
    if (_decodeFailed || _viewportSize.width <= 0 || _viewportSize.height <= 0) return;
    if (_userDetached || _pendingNewFocusWhileDetached) {
      setState(() {
        _userDetached = false;
        _pendingNewFocusWhileDetached = false;
      });
    }
    final target = computeEduImageAutoFocusTransform(
      viewportSize: _viewportSize,
      imageWidth: widget.asset.width.toDouble(),
      imageHeight: widget.asset.height.toDouble(),
      spotlight: _live.activeSpotlight,
      minScale: 1.0,
      maxScale: _safeAutoFocusMaxZoom,
    );
    _animateTo(target, animate: animate);
  }

  void _handleDoubleTap() {
    if (_decodeFailed || _viewportSize.width <= 0 || _viewportSize.height <= 0) return;
    if (_scaleNotifier.value > 1.15) {
      _resetToFullPage();
      return;
    }
    if (!_userDetached) {
      setState(() => _userDetached = true);
    }
    final focal = _doubleTapDownLocal ?? Offset(_viewportSize.width * 0.5, _viewportSize.height * 0.5);
    final next = computeEduImageFocalZoomTransform(
      viewportSize: _viewportSize,
      current: _transformFromMatrix(_controller.value),
      targetScale: math.min(_safeMaxZoom, _kDoubleTapZoomScale),
      focalPoint: focal,
      minScale: 1.0,
      maxScale: _safeMaxZoom,
    );
    _animateTo(next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final caption = widget.asset.caption?.trim();
    final source = widget.asset.sourceLabel?.trim();
    final title = caption != null && caption.isNotEmpty
        ? caption
        : (source != null && source.isNotEmpty ? source : l10n.eduBoardImageLightboxTitleFallback);
    final imageAltLabel = widget.asset.altText ?? caption ?? source ?? l10n.eduBoardImageAltFallback;
    final progress = EduBoardMotion.reduced(context) ? 1.0 : _live.spotlightProgress.clamp(0.0, 1.0);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop(),
      },
      child: Focus(
        autofocus: true,
        child: Material(
          key: ValueKey('edu-board-lightbox-${widget.asset.assetId}'),
          type: MaterialType.transparency,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: GestureDetector(
                  key: const ValueKey('edu-board-lightbox-backdrop'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(context).maybePop(),
                ),
              ),
              SafeArea(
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
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (_live.activeSpotlight != null && !_decodeFailed) ...[
                            const SizedBox(width: 8),
                            Flexible(
                              flex: 0,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 180),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: _ImageOverlayPillButton(
                                    key: const ValueKey('edu-board-lightbox-refocus'),
                                    label: _pendingNewFocusWhileDetached
                                        ? l10n.eduBoardImageRefocusNew
                                        : l10n.eduBoardImageFocusHighlight,
                                    icon: AppIcons.search,
                                    highlighted: _pendingNewFocusWhileDetached,
                                    chalk: true,
                                    minHeight: 48,
                                    onTap: _focusSpotlight,
                                  ),
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(width: 8),
                          IconButton(
                            key: const ValueKey('edu-board-lightbox-close'),
                            tooltip: l10n.commonClose,
                            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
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
                            _handleViewportMeasured(size);
                            final image = Semantics(
                              image: true,
                              label: imageAltLabel,
                              child: RepaintBoundary(
                                child: Image(
                                  image: widget.imageProvider,
                                  fit: BoxFit.contain,
                                  frameBuilder: (context, child, frame, _) {
                                    if (frame == null) return const _LoadingImagePlaceholder(chalk: true);
                                    final spotlight = _live.activeSpotlight;
                                    if (spotlight == null || progress <= 0.001) return child;
                                    return ValueListenableBuilder<double>(
                                      valueListenable: _scaleNotifier,
                                      builder: (_, scale, paintedChild) => CustomPaint(
                                        key: ValueKey('edu-board-lightbox-spotlight-${widget.asset.assetId}'),
                                        foregroundPainter: EduBoardImageSpotlightPainter(
                                          asset: widget.asset,
                                          spotlight: spotlight,
                                          progress: progress,
                                          chalk: _live.chalk,
                                          viewportScale: scale,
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
                                          _setTransformImmediate(EduBoardImageViewportTransform.identity);
                                          setState(() => _decodeFailed = true);
                                        }
                                      });
                                    }
                                    return _MissingAssetPlaceholder(
                                      asset: widget.asset,
                                      chalk: true,
                                      semanticLabel: imageAltLabel,
                                    );
                                  },
                                ),
                              ),
                            );
                            if (_decodeFailed) {
                              return GestureDetector(
                                behavior: HitTestBehavior.translucent,
                                onTap: () => Navigator.of(context).maybePop(),
                                child: SizedBox(width: size.width, height: size.height, child: image),
                              );
                            }
                            return GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onTapUp: (details) {
                                if (_zoomed) return;
                                final fitted = computeFittedImageRect(
                                  containerRect: Offset.zero & size,
                                  imageWidth: widget.asset.width.toDouble(),
                                  imageHeight: widget.asset.height.toDouble(),
                                );
                                if (!fitted.contains(details.localPosition)) {
                                  Navigator.of(context).maybePop();
                                }
                              },
                              onDoubleTapDown: (details) => _doubleTapDownLocal = details.localPosition,
                              onDoubleTap: _handleDoubleTap,
                              child: InteractiveViewer(
                                key: const ValueKey('edu-board-lightbox-viewer'),
                                transformationController: _controller,
                                minScale: 1.0,
                                maxScale: _safeMaxZoom,
                                onInteractionStart: (_) {
                                  _animController.stop();
                                  if (!_userDetached) {
                                    setState(() => _userDetached = true);
                                  }
                                },
                                child: SizedBox(width: size.width, height: size.height, child: image),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    if (!_decodeFailed)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: ValueListenableBuilder<double>(
                            valueListenable: _scaleNotifier,
                            builder: (_, scale, _) {
                              final zoomed = _isScaleZoomed(scale);
                              final percentText = '${(scale * 100).round()}%';
                              return Material(
                                color: Colors.black.withValues(alpha: 0.62),
                                shape: StadiumBorder(side: BorderSide(color: Colors.white.withValues(alpha: 0.16))),
                                clipBehavior: Clip.antiAlias,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _ToolbarIconTap(
                                        key: const ValueKey('edu-board-lightbox-zoom-out'),
                                        icon: AppIcons.decrement,
                                        tooltip: l10n.eduBoardImageZoomOut,
                                        fg: Colors.white,
                                        minTargetSize: 48,
                                        iconSize: 18,
                                        onTap: zoomed ? () => _zoomByFactor(1 / _kZoomStepFactor) : null,
                                      ),
                                      _ZoomPercentResetButton(
                                        key: const ValueKey('edu-board-lightbox-reset'),
                                        percentText: percentText,
                                        tooltip: l10n.eduBoardImageResetZoom,
                                        minWidth: 52,
                                        minHeight: 48,
                                        fontSize: 13,
                                        onTap: zoomed ? _resetToFullPage : null,
                                      ),
                                      _ToolbarIconTap(
                                        key: const ValueKey('edu-board-lightbox-zoom-in'),
                                        icon: AppIcons.increment,
                                        tooltip: l10n.eduBoardImageZoomIn,
                                        fg: Colors.white,
                                        minTargetSize: 48,
                                        iconSize: 18,
                                        onTap: scale < _safeMaxZoom - 0.01 ? () => _zoomByFactor(_kZoomStepFactor) : null,
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
