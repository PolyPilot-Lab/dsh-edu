// Interactive zoomable Theorem Dependency & Proof Structure DAG View for DSH-EDU.
//
// Renders Sugiyama-laid-out proof nodes atop a RepaintBoundary cubic-Bezier edge
// canvas with 1-tap upstream/downstream dependency spotlighting, critical-path
// highlighting, fit-to-view / zoom controls, and Academic Studio styling.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../board/edu_board_model.dart';
import '../../board/edu_board_patch.dart' show EduBoardBranchLink;
import '../../board/edu_proof_graph.dart';
import '../edu/edu_studio_tokens.dart';
import '../theme/app_icons.dart';

/// Interactive Theorem Dependency & Proof Structure DAG view.
class EduProofGraphView extends StatefulWidget {
  const EduProofGraphView({
    super.key,
    this.doc,
    this.graph,
    this.extraLinks = const [],
    this.extraBranchLinks = const [],
    this.layoutConfig = const EduProofLayoutConfig(),
    this.initialSelectedStepId,
    this.initialShowCriticalPath = false,
    this.onJumpToStep,
    this.onNodeSelected,
  }) : assert(doc != null || graph != null, 'Provide either doc or graph.');

  /// Whiteboard document to extract the proof DAG from (ignored when [graph] is supplied).
  final EduBoardDoc? doc;

  /// Optional pre-built [EduProofGraph]. When omitted, built automatically from [doc].
  final EduProofGraph? graph;

  /// Additional explicit step-to-step dependency links passed to [EduProofGraphBuilder].
  final List<EduProofLink> extraLinks;

  /// Additional spatial branch links passed to [EduProofGraphBuilder].
  final List<EduBoardBranchLink> extraBranchLinks;

  /// Geometry tuning passed to [EduProofGraphBuilder] when building from [doc].
  final EduProofLayoutConfig layoutConfig;

  /// Optional step ID selected when the view first mounts.
  final String? initialSelectedStepId;

  /// Whether the critical proof path highlight starts enabled.
  final bool initialShowCriticalPath;

  /// Invoked when the user taps「跳转到该步」in the spotlight inspector strip.
  final ValueChanged<String>? onJumpToStep;

  /// Notifies listeners whenever the tapped/spotlighted step changes (`null` when cleared).
  final ValueChanged<String?>? onNodeSelected;

  static Key nodeKey(String stepId) => ValueKey<String>('edu_proof_node_$stepId');
  static const Key criticalPathToggleKey = ValueKey<String>('edu_proof_critical_path_toggle');
  static const Key resetViewButtonKey = ValueKey<String>('edu_proof_reset_view');
  static const Key zoomPillKey = ValueKey<String>('edu_proof_zoom_pill');
  static const Key zoomInButtonKey = ValueKey<String>('edu_proof_zoom_in');
  static const Key zoomOutButtonKey = ValueKey<String>('edu_proof_zoom_out');
  static const Key inspectorStripKey = ValueKey<String>('edu_proof_inspector_strip');
  static const Key jumpToStepButtonKey = ValueKey<String>('edu_proof_jump_to_step');
  static const Key clearSelectionButtonKey = ValueKey<String>('edu_proof_clear_selection');
  static const Key edgeCanvasKey = ValueKey<String>('edu_proof_edge_canvas');
  static const Key interactiveViewerKey = ValueKey<String>('edu_proof_interactive_viewer');

  @override
  State<EduProofGraphView> createState() => _EduProofGraphViewState();
}

class _EduProofGraphViewState extends State<EduProofGraphView> {
  static const double _minScale = 0.35;
  static const double _maxScale = 2.60;
  static const double _dimmedNodeOpacity = 0.28;

  late EduProofGraph _graph;
  final TransformationController _transformController = TransformationController();

  String? _selectedNodeId;
  late bool _showCriticalPath;
  double _currentScale = 1.0;
  Size _viewportSize = Size.zero;
  Size? _lastFittedViewportSize;
  bool _needsInitialFit = true;

  @override
  void initState() {
    super.initState();
    _graph = _resolveGraph();
    _showCriticalPath = widget.initialShowCriticalPath;
    if (widget.initialSelectedStepId != null && _graph.nodeById(widget.initialSelectedStepId!) != null) {
      _selectedNodeId = widget.initialSelectedStepId;
    }
    _transformController.addListener(_handleTransformChanged);
  }

  @override
  void didUpdateWidget(covariant EduProofGraphView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final graphChanged =
        oldWidget.graph != widget.graph ||
        oldWidget.doc != widget.doc ||
        oldWidget.extraLinks != widget.extraLinks ||
        oldWidget.extraBranchLinks != widget.extraBranchLinks ||
        oldWidget.layoutConfig != widget.layoutConfig;
    if (graphChanged) {
      final previousBoardId = _graph.boardId;
      final previousNodeCount = _graph.nodes.length;
      _graph = _resolveGraph();
      if (_selectedNodeId != null && _graph.nodeById(_selectedNodeId!) == null) {
        _selectedNodeId = null;
      }
      if (_graph.boardId != previousBoardId || _graph.nodes.length != previousNodeCount) {
        _needsInitialFit = true;
      }
    }
  }

  @override
  void dispose() {
    _transformController.removeListener(_handleTransformChanged);
    _transformController.dispose();
    super.dispose();
  }

  EduProofGraph _resolveGraph() {
    if (widget.graph != null) return widget.graph!;
    return EduProofGraphBuilder.fromBoardDoc(
      widget.doc!,
      extraLinks: widget.extraLinks,
      extraBranchLinks: widget.extraBranchLinks,
      config: widget.layoutConfig,
    );
  }

  void _handleTransformChanged() {
    final nextScale = _transformController.value.getMaxScaleOnAxis().clamp(_minScale, _maxScale);
    if ((nextScale - _currentScale).abs() > 0.005 && mounted) {
      setState(() => _currentScale = nextScale);
    }
  }

  void _scheduleFitIfNeeded(Size viewportSize) {
    if (viewportSize.width <= 0 || viewportSize.height <= 0 || _graph.isEmpty) return;
    _viewportSize = viewportSize;
    if (!_needsInitialFit && _lastFittedViewportSize == viewportSize) return;
    _needsInitialFit = false;
    _lastFittedViewportSize = viewportSize;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _fitToViewport(viewportSize);
    });
  }

  void _fitToViewport([Size? explicitViewport]) {
    final viewport = explicitViewport ?? _viewportSize;
    if (viewport.width <= 0 || viewport.height <= 0 || _graph.isEmpty) return;

    final contentW = math.max(1.0, _graph.canvasSize.width);
    final contentH = math.max(1.0, _graph.canvasSize.height);
    final padX = viewport.width < 480 ? 12.0 : 24.0;
    final padY = viewport.height < 520 ? 12.0 : 24.0;
    final availW = math.max(80.0, viewport.width - padX * 2);
    final availH = math.max(80.0, viewport.height - padY * 2);

    final fitScale = math.min(1.0, math.min(availW / contentW, availH / contentH)).clamp(_minScale, 1.05);
    final tx = (viewport.width - contentW * fitScale) / 2;
    final ty = (viewport.height - contentH * fitScale) / 2;

    final matrix = Matrix4.identity()
      ..setEntry(0, 3, tx)
      ..setEntry(1, 3, ty)
      ..setEntry(0, 0, fitScale)
      ..setEntry(1, 1, fitScale);
    _transformController.value = matrix;
    if (mounted) {
      setState(() => _currentScale = fitScale);
    }
  }

  void _adjustZoom(double factor) {
    if (_viewportSize.width <= 0 || _viewportSize.height <= 0) return;
    final current = _transformController.value;
    final currentScale = current.getMaxScaleOnAxis().clamp(_minScale, _maxScale);
    final nextScale = (currentScale * factor).clamp(_minScale, _maxScale);
    if ((nextScale - currentScale).abs() < 0.001) return;

    final ratio = nextScale / currentScale;
    final cx = _viewportSize.width / 2;
    final cy = _viewportSize.height / 2;
    final tx = current.entry(0, 3);
    final ty = current.entry(1, 3);
    final nextTx = cx - (cx - tx) * ratio;
    final nextTy = cy - (cy - ty) * ratio;

    final matrix = Matrix4.identity()
      ..setEntry(0, 3, nextTx)
      ..setEntry(1, 3, nextTy)
      ..setEntry(0, 0, nextScale)
      ..setEntry(1, 1, nextScale);
    _transformController.value = matrix;
    setState(() => _currentScale = nextScale);
  }

  void _toggleNodeSelection(String nodeId) {
    final next = _selectedNodeId == nodeId ? null : nodeId;
    setState(() => _selectedNodeId = next);
    widget.onNodeSelected?.call(next);
  }

  void _clearSelection() {
    if (_selectedNodeId == null) return;
    setState(() => _selectedNodeId = null);
    widget.onNodeSelected?.call(null);
  }

  void _toggleCriticalPath() {
    setState(() => _showCriticalPath = !_showCriticalPath);
  }

  Color _roleAccentColor(EduProofRole role, EduStudioPalette palette) {
    final dark = palette.isDark;
    return switch (role) {
      EduProofRole.premise => dark ? const Color(0xFF6EC2E0) : palette.accent,
      EduProofRole.definition => dark ? const Color(0xFF95A9F0) : const Color(0xFF3F5296),
      EduProofRole.derivation => dark ? const Color(0xFF9BB0C2) : const Color(0xFF4E6070),
      EduProofRole.check => palette.teacherRed,
      EduProofRole.conclusion => palette.mastery,
      EduProofRole.branch => dark ? const Color(0xFFCE9BD4) : const Color(0xFF74457A),
    };
  }

  @override
  Widget build(BuildContext context) {
    final palette = EduStudioPalette.of(context);
    final selectedNode = _selectedNodeId == null ? null : _graph.nodeById(_selectedNodeId!);
    final upstreamNodes = selectedNode == null ? const <String>{} : _graph.upstreamOf(selectedNode.id);
    final downstreamNodes = selectedNode == null ? const <String>{} : _graph.downstreamOf(selectedNode.id);
    final upstreamEdges = selectedNode == null ? const <String>{} : _graph.upstreamEdgesOf(selectedNode.id);
    final downstreamEdges = selectedNode == null ? const <String>{} : _graph.downstreamEdgesOf(selectedNode.id);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.canvas,
        border: Border.all(color: palette.hairline, width: 0.75),
        borderRadius: BorderRadius.circular(14),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(13.5),
        child: Column(
          children: [
            _buildToolbar(context, palette),
            Divider(height: 1, thickness: 0.75, color: palette.hairline),
            Expanded(
              child: _graph.isEmpty
                  ? _buildEmptyState(context, palette)
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        final viewport = Size(constraints.maxWidth, constraints.maxHeight);
                        _scheduleFitIfNeeded(viewport);
                        return Stack(
                          fit: StackFit.expand,
                          children: [
                            // Subtle scholarly dot-grid backdrop.
                            Positioned.fill(
                              child: RepaintBoundary(
                                child: CustomPaint(
                                  painter: _DotGridBackdropPainter(
                                    dotColor: palette.hairline.withValues(alpha: palette.isDark ? 0.55 : 0.75),
                                  ),
                                ),
                              ),
                            ),
                            // Zoomable / pannable proof DAG viewport.
                            Positioned.fill(
                              child: GestureDetector(
                                behavior: HitTestBehavior.translucent,
                                onTap: _clearSelection,
                                child: InteractiveViewer(
                                  key: EduProofGraphView.interactiveViewerKey,
                                  transformationController: _transformController,
                                  constrained: false,
                                  boundaryMargin: const EdgeInsets.all(360),
                                  minScale: _minScale,
                                  maxScale: _maxScale,
                                  child: SizedBox(
                                    width: _graph.canvasSize.width,
                                    height: _graph.canvasSize.height,
                                    child: Stack(
                                      clipBehavior: Clip.none,
                                      children: [
                                        // Directed cubic Bezier arrows behind node cards.
                                        Positioned.fill(
                                          child: RepaintBoundary(
                                            child: CustomPaint(
                                              key: EduProofGraphView.edgeCanvasKey,
                                              painter: _ProofEdgesPainter(
                                                graph: _graph,
                                                palette: palette,
                                                selectedNodeId: selectedNode?.id,
                                                upstreamEdgeIds: upstreamEdges,
                                                downstreamEdgeIds: downstreamEdges,
                                                showCriticalPath: _showCriticalPath,
                                              ),
                                            ),
                                          ),
                                        ),
                                        // Positioned proof node cards.
                                        for (final node in _graph.nodes)
                                          Positioned.fromRect(
                                            rect: node.rect,
                                            child: _buildNodeCard(
                                              context: context,
                                              node: node,
                                              palette: palette,
                                              selectedNodeId: selectedNode?.id,
                                              upstreamNodes: upstreamNodes,
                                              downstreamNodes: downstreamNodes,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            // Bottom 1-tap dependency spotlight inspector strip.
                            if (selectedNode != null)
                              Positioned(
                                left: 12,
                                right: 12,
                                bottom: 12,
                                child: _buildInspectorStrip(
                                  context: context,
                                  node: selectedNode,
                                  upstreamCount: upstreamNodes.length,
                                  downstreamCount: downstreamNodes.length,
                                  palette: palette,
                                  viewportWidth: viewport.width,
                                ),
                              ),
                          ],
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildToolbar(BuildContext context, EduStudioPalette palette) {
    final textTheme = Theme.of(context).textTheme;
    final zoomPct = '${(_currentScale * 100).round()}%';

    return Container(
      width: double.infinity,
      color: palette.surfaceLow,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrow = constraints.maxWidth < 560;
          final titleRow = Row(
            mainAxisSize: narrow ? MainAxisSize.max : MainAxisSize.min,
            children: [
              Icon(AppIcons.diagram, size: 17, color: palette.accent),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  _graph.title.isEmpty ? '证明结构图' : _graph.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleSmall?.copyWith(
                    color: palette.ink,
                    fontWeight: FontWeight.w600,
                    fontSize: 13.5,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: palette.surfaceContainer,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: palette.hairline, width: 0.75),
                ),
                child: Text(
                  '${_graph.nodes.length} 步 · ${_graph.edges.length} 链',
                  style: textTheme.labelSmall?.copyWith(color: palette.inkSecondary, fontSize: 11),
                ),
              ),
            ],
          );

          final controls = Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _ToolbarPillButton(
                key: EduProofGraphView.criticalPathToggleKey,
                icon: AppIcons.trajectory,
                label: '主干证明链',
                active: _showCriticalPath,
                palette: palette,
                activeFill: palette.masteryContainer,
                activeForeground: palette.onMasteryContainer,
                activeBorder: palette.mastery,
                onTap: _graph.isEmpty ? null : _toggleCriticalPath,
              ),
              _ToolbarPillButton(
                key: EduProofGraphView.resetViewButtonKey,
                icon: AppIcons.fullscreen,
                label: '重置视图',
                active: false,
                palette: palette,
                onTap: _graph.isEmpty ? null : () => _fitToViewport(),
              ),
              _ZoomPill(
                key: EduProofGraphView.zoomPillKey,
                zoomLabel: zoomPct,
                palette: palette,
                onZoomOut: _graph.isEmpty ? null : () => _adjustZoom(0.82),
                onZoomIn: _graph.isEmpty ? null : () => _adjustZoom(1.22),
                onReset: _graph.isEmpty ? null : () => _fitToViewport(),
              ),
            ],
          );

          if (narrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [titleRow, const SizedBox(height: 6), controls],
            );
          }

          return Row(
            children: [
              Expanded(child: titleRow),
              const SizedBox(width: 10),
              Flexible(flex: 0, child: controls),
            ],
          );
        },
      ),
    );
  }

  Widget _buildNodeCard({
    required BuildContext context,
    required EduProofNode node,
    required EduStudioPalette palette,
    required String? selectedNodeId,
    required Set<String> upstreamNodes,
    required Set<String> downstreamNodes,
  }) {
    final textTheme = Theme.of(context).textTheme;
    final roleColor = _roleAccentColor(node.role, palette);

    final isSelected = selectedNodeId == node.id;
    final isUpstream = upstreamNodes.contains(node.id);
    final isDownstream = downstreamNodes.contains(node.id);
    final hasSpotlight = selectedNodeId != null;

    final double opacity;
    if (hasSpotlight) {
      opacity = (isSelected || isUpstream || isDownstream) ? 1.0 : _dimmedNodeOpacity;
    } else if (_showCriticalPath && _graph.criticalPathNodeIds.isNotEmpty) {
      opacity = node.isOnCriticalPath ? 1.0 : 0.34;
    } else {
      opacity = 1.0;
    }

    Color borderColor = palette.hairline;
    double borderWidth = 1.0;
    Color? highlightTagBg;
    Color? highlightTagFg;
    String? highlightTagLabel;

    if (isSelected) {
      borderColor = palette.accent;
      borderWidth = 2.0;
      highlightTagBg = palette.accentContainer;
      highlightTagFg = palette.onAccentContainer;
      highlightTagLabel = '当前';
    } else if (isUpstream) {
      borderColor = palette.accent;
      borderWidth = 1.6;
      highlightTagBg = palette.accentContainer;
      highlightTagFg = palette.onAccentContainer;
      highlightTagLabel = '前置';
    } else if (isDownstream) {
      borderColor = palette.amber;
      borderWidth = 1.6;
      highlightTagBg = palette.amberContainer;
      highlightTagFg = palette.onAmberContainer;
      highlightTagLabel = '影响';
    } else if (_showCriticalPath && node.isOnCriticalPath) {
      borderColor = palette.mastery;
      borderWidth = 1.8;
      highlightTagBg = palette.masteryContainer;
      highlightTagFg = palette.onMasteryContainer;
      highlightTagLabel = '主干';
    }

    final stripeColor = isUpstream
        ? palette.accent
        : isDownstream
        ? palette.amber
        : roleColor;

    final shadowAlpha = isSelected ? (palette.isDark ? 0.42 : 0.14) : (palette.isDark ? 0.28 : 0.06);

    return AnimatedOpacity(
      duration: const Duration(milliseconds: 160),
      opacity: opacity,
      child: Semantics(
        button: true,
        selected: isSelected,
        label: '第 ${node.step.order + 1} 步，${node.role.label}，${node.title}',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: EduProofGraphView.nodeKey(node.id),
            borderRadius: BorderRadius.circular(11),
            onTap: () => _toggleNodeSelection(node.id),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              decoration: BoxDecoration(
                color: palette.card,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: borderColor, width: borderWidth),
                boxShadow: [
                  BoxShadow(
                    color: (palette.isDark ? const Color(0xFF040A08) : const Color(0xFF1D242B)).withValues(
                      alpha: shadowAlpha,
                    ),
                    blurRadius: isSelected ? 12 : 6,
                    offset: Offset(0, isSelected ? 4 : 2),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Subtle left role accent stripe.
                    Container(width: 4, color: stripeColor),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(9, 7, 9, 7),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // Top metadata row: role tag + step index + spotlight/critical tag.
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.5),
                                  decoration: BoxDecoration(
                                    color: roleColor.withValues(alpha: palette.isDark ? 0.18 : 0.11),
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(
                                    node.role.shortLabel,
                                    style: textTheme.labelSmall?.copyWith(
                                      color: roleColor,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                      height: 1.2,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  '#${node.step.order + 1}',
                                  style: textTheme.labelSmall?.copyWith(
                                    color: palette.inkTertiary,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const Spacer(),
                                if (highlightTagLabel != null)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                    decoration: BoxDecoration(
                                      color: highlightTagBg,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      highlightTagLabel,
                                      style: textTheme.labelSmall?.copyWith(
                                        color: highlightTagFg,
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w600,
                                        height: 1.2,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            // Step title.
                            Text(
                              node.title,
                              maxLines: (node.compactFormula != null && node.compactFormula!.isNotEmpty) ? 1 : 2,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleSmall?.copyWith(
                                color: palette.ink,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                height: 1.28,
                              ),
                            ),
                            // Compact formula pill or body snippet.
                            if (node.compactFormula != null && node.compactFormula!.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                                decoration: BoxDecoration(
                                  color: palette.codeWellBg,
                                  borderRadius: BorderRadius.circular(5),
                                  border: Border.all(color: palette.codeWellBorder, width: 0.6),
                                ),
                                child: Text(
                                  node.compactFormula!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.bodySmall?.copyWith(
                                    color: palette.ink,
                                    fontFamily: 'JetBrainsMono',
                                    fontSize: 10.5,
                                    height: 1.25,
                                  ),
                                ),
                              ),
                            ] else if (node.snippet.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(
                                node.snippet,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodySmall?.copyWith(
                                  color: palette.inkSecondary,
                                  fontSize: 10.5,
                                  height: 1.25,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInspectorStrip({
    required BuildContext context,
    required EduProofNode node,
    required int upstreamCount,
    required int downstreamCount,
    required EduStudioPalette palette,
    required double viewportWidth,
  }) {
    final textTheme = Theme.of(context).textTheme;
    final roleColor = _roleAccentColor(node.role, palette);
    final compact = viewportWidth < 540;

    final roleBadge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: roleColor.withValues(alpha: palette.isDark ? 0.20 : 0.12),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        node.role.label,
        style: textTheme.labelSmall?.copyWith(color: roleColor, fontSize: 10.5, fontWeight: FontWeight.w600),
      ),
    );

    final statsWidget = Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _LegendDot(color: palette.accent),
        Text(
          '前置依赖 $upstreamCount 步 · 推导影响 $downstreamCount 步',
          style: textTheme.bodySmall?.copyWith(color: palette.inkSecondary, fontSize: 12, fontWeight: FontWeight.w500),
        ),
        _LegendDot(color: palette.amber),
      ],
    );

    final jumpButton = FilledButton.icon(
      key: EduProofGraphView.jumpToStepButtonKey,
      onPressed: widget.onJumpToStep == null ? null : () => widget.onJumpToStep!(node.id),
      style: FilledButton.styleFrom(
        backgroundColor: palette.accent,
        foregroundColor: palette.onAccent,
        disabledBackgroundColor: palette.surfaceHigh,
        disabledForegroundColor: palette.inkDisabled,
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        minimumSize: const Size(0, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        textStyle: textTheme.labelMedium?.copyWith(fontSize: 12, fontWeight: FontWeight.w600),
      ),
      icon: const Icon(AppIcons.openLink, size: 14),
      label: const Text('跳转到该步'),
    );

    final closeButton = IconButton(
      key: EduProofGraphView.clearSelectionButtonKey,
      tooltip: '取消聚焦',
      onPressed: _clearSelection,
      padding: const EdgeInsets.all(4),
      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
      icon: Icon(AppIcons.close, size: 15, color: palette.inkSecondary),
    );

    return Material(
      key: EduProofGraphView.inspectorStripKey,
      color: palette.card.withValues(alpha: palette.isDark ? 0.96 : 0.97),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: palette.accent.withValues(alpha: 0.45), width: 1.0),
      ),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            BoxShadow(
              color: (palette.isDark ? const Color(0xFF040A08) : const Color(0xFF1D242B)).withValues(
                alpha: palette.isDark ? 0.36 : 0.10,
              ),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: compact
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      roleBadge,
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          node.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleSmall?.copyWith(
                            color: palette.ink,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      closeButton,
                    ],
                  ),
                  const SizedBox(height: 7),
                  Wrap(
                    spacing: 10,
                    runSpacing: 6,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [statsWidget, jumpButton],
                  ),
                ],
              )
            : Row(
                children: [
                  roleBadge,
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          node.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleSmall?.copyWith(
                            color: palette.ink,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        statsWidget,
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  jumpButton,
                  const SizedBox(width: 4),
                  closeButton,
                ],
              ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, EduStudioPalette palette) {
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(AppIcons.diagram, size: 32, color: palette.inkTertiary),
            const SizedBox(height: 8),
            Text('暂无可解析的证明步骤', style: textTheme.titleSmall?.copyWith(color: palette.inkSecondary)),
            const SizedBox(height: 4),
            Text(
              '当白板包含推导步骤或分支连线时，将自动生成定理依赖图',
              textAlign: TextAlign.center,
              style: textTheme.bodySmall?.copyWith(color: palette.inkTertiary),
            ),
          ],
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 7,
    height: 7,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

class _ToolbarPillButton extends StatelessWidget {
  const _ToolbarPillButton({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.palette,
    this.activeFill,
    this.activeForeground,
    this.activeBorder,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final EduStudioPalette palette;
  final Color? activeFill;
  final Color? activeForeground;
  final Color? activeBorder;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final bg = active ? (activeFill ?? palette.accentContainer) : palette.card;
    final fg = onTap == null
        ? palette.inkDisabled
        : active
        ? (activeForeground ?? palette.onAccentContainer)
        : palette.inkSecondary;
    final border = active ? (activeBorder ?? palette.accent) : palette.hairline;

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(999),
        side: BorderSide(color: border, width: active ? 1.1 : 0.75),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13.5, color: fg),
              const SizedBox(width: 5),
              Text(
                label,
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: fg, fontSize: 11.5, fontWeight: active ? FontWeight.w600 : FontWeight.w500),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ZoomPill extends StatelessWidget {
  const _ZoomPill({
    super.key,
    required this.zoomLabel,
    required this.palette,
    required this.onZoomOut,
    required this.onZoomIn,
    required this.onReset,
  });

  final String zoomLabel;
  final EduStudioPalette palette;
  final VoidCallback? onZoomOut;
  final VoidCallback? onZoomIn;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: palette.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(999),
        side: BorderSide(color: palette.hairline, width: 0.75),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ZoomStepIcon(
            key: EduProofGraphView.zoomOutButtonKey,
            icon: AppIcons.decrement,
            tooltip: '缩小',
            color: onZoomOut == null ? palette.inkDisabled : palette.inkSecondary,
            onTap: onZoomOut,
          ),
          InkWell(
            onTap: onReset,
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Text(
                zoomLabel,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: palette.ink,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          _ZoomStepIcon(
            key: EduProofGraphView.zoomInButtonKey,
            icon: AppIcons.increment,
            tooltip: '放大',
            color: onZoomIn == null ? palette.inkDisabled : palette.inkSecondary,
            onTap: onZoomIn,
          ),
        ],
      ),
    );
  }
}

class _ZoomStepIcon extends StatelessWidget {
  const _ZoomStepIcon({super.key, required this.icon, required this.tooltip, required this.color, required this.onTap});

  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
        child: Icon(icon, size: 12.5, color: color),
      ),
    ),
  );
}

class _DotGridBackdropPainter extends CustomPainter {
  const _DotGridBackdropPainter({required this.dotColor});

  final Color dotColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    const spacing = 22.0;
    final paint = Paint()
      ..color = dotColor
      ..style = PaintingStyle.fill;
    for (var y = spacing * 0.5; y < size.height; y += spacing) {
      for (var x = spacing * 0.5; x < size.width; x += spacing) {
        canvas.drawCircle(Offset(x, y), 0.9, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DotGridBackdropPainter oldDelegate) => oldDelegate.dotColor != dotColor;
}

class _ProofEdgesPainter extends CustomPainter {
  const _ProofEdgesPainter({
    required this.graph,
    required this.palette,
    required this.selectedNodeId,
    required this.upstreamEdgeIds,
    required this.downstreamEdgeIds,
    required this.showCriticalPath,
  });

  final EduProofGraph graph;
  final EduStudioPalette palette;
  final String? selectedNodeId;
  final Set<String> upstreamEdgeIds;
  final Set<String> downstreamEdgeIds;
  final bool showCriticalPath;

  @override
  void paint(Canvas canvas, Size size) {
    if (graph.edges.isEmpty) return;

    // Precompute sibling fan-out / fan-in slot offsets so multi-edges distribute smoothly.
    final outGroups = <String, List<EduProofEdge>>{};
    final inGroups = <String, List<EduProofEdge>>{};
    for (final edge in graph.edges) {
      outGroups.putIfAbsent(edge.fromId, () => <EduProofEdge>[]).add(edge);
      inGroups.putIfAbsent(edge.toId, () => <EduProofEdge>[]).add(edge);
    }
    for (final list in outGroups.values) {
      list.sort((a, b) {
        final xa = graph.nodeById(a.toId)?.rect.center.dx ?? 0;
        final xb = graph.nodeById(b.toId)?.rect.center.dx ?? 0;
        return xa.compareTo(xb);
      });
    }
    for (final list in inGroups.values) {
      list.sort((a, b) {
        final xa = graph.nodeById(a.fromId)?.rect.center.dx ?? 0;
        final xb = graph.nodeById(b.fromId)?.rect.center.dx ?? 0;
        return xa.compareTo(xb);
      });
    }

    // Draw dimmed/normal edges first, then highlighted edges on top for crisp layering.
    final normalEdges = <EduProofEdge>[];
    final emphasizedEdges = <EduProofEdge>[];
    for (final edge in graph.edges) {
      if (_isEmphasized(edge)) {
        emphasizedEdges.add(edge);
      } else {
        normalEdges.add(edge);
      }
    }

    for (final edge in [...normalEdges, ...emphasizedEdges]) {
      _paintEdge(canvas, edge, outGroups[edge.fromId]!, inGroups[edge.toId]!);
    }
  }

  bool _isEmphasized(EduProofEdge edge) {
    if (selectedNodeId != null) {
      return upstreamEdgeIds.contains(edge.id) || downstreamEdgeIds.contains(edge.id);
    }
    return showCriticalPath && edge.isOnCriticalPath;
  }

  void _paintEdge(Canvas canvas, EduProofEdge edge, List<EduProofEdge> siblingOut, List<EduProofEdge> siblingIn) {
    final fromNode = graph.nodeById(edge.fromId);
    final toNode = graph.nodeById(edge.toId);
    if (fromNode == null || toNode == null) return;

    final outIdx = siblingOut.indexOf(edge);
    final inIdx = siblingIn.indexOf(edge);
    final outOffset = _portOffset(outIdx, siblingOut.length, fromNode.rect.width);
    final inOffset = _portOffset(inIdx, siblingIn.length, toNode.rect.width);

    final start = Offset(fromNode.rect.center.dx + outOffset, fromNode.rect.bottom);
    final end = Offset(toNode.rect.center.dx + inOffset, toNode.rect.top - 2.0);
    final dy = math.max(24.0, (end.dy - start.dy).abs());
    final spanLayers = (toNode.layer - fromNode.layer).abs();

    // Gentle outward bowing for multi-layer jump edges to avoid visually crossing intermediate cards.
    final lateralBow = spanLayers > 1 ? ((start.dx <= end.dx ? -1.0 : 1.0) * math.min(28.0, 10.0 * spanLayers)) : 0.0;
    final c1 = Offset(start.dx + lateralBow, start.dy + dy * 0.46);
    final c2 = Offset(end.dx + lateralBow, end.dy - dy * 0.46);

    final hasSpotlight = selectedNodeId != null;
    final isUp = upstreamEdgeIds.contains(edge.id);
    final isDown = downstreamEdgeIds.contains(edge.id);
    final isCrit = !hasSpotlight && showCriticalPath && edge.isOnCriticalPath;

    final Color strokeColor;
    final double strokeWidth;
    final bool dashed = edge.kind == EduProofEdgeKind.branch && !isUp && !isDown && !isCrit;

    if (isUp) {
      strokeColor = palette.accent;
      strokeWidth = 2.3;
    } else if (isDown) {
      strokeColor = palette.amber;
      strokeWidth = 2.3;
    } else if (isCrit) {
      strokeColor = palette.mastery;
      strokeWidth = 2.5;
    } else if (hasSpotlight || showCriticalPath) {
      strokeColor = palette.outline.withValues(alpha: 0.22);
      strokeWidth = 1.15;
    } else {
      strokeColor = switch (edge.kind) {
        EduProofEdgeKind.explicit => palette.accent.withValues(alpha: 0.72),
        EduProofEdgeKind.branch => palette.amber.withValues(alpha: 0.75),
        EduProofEdgeKind.sequential => palette.outline.withValues(alpha: 0.65),
      };
      strokeWidth = edge.kind == EduProofEdgeKind.explicit ? 1.65 : 1.35;
    }

    final path = Path()
      ..moveTo(start.dx, start.dy)
      ..cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, end.dx, end.dy);

    // Soft halo under highlighted paths for immediate legibility.
    if (isUp || isDown || isCrit) {
      canvas.drawPath(
        path,
        Paint()
          ..color = strokeColor.withValues(alpha: 0.16)
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth + 4.0
          ..strokeCap = StrokeCap.round,
      );
    }

    final paint = Paint()
      ..color = strokeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    if (dashed) {
      _drawDashedPath(canvas, path, paint);
    } else {
      canvas.drawPath(path, paint);
    }

    // Crisp filled arrowhead aligned to cubic Bezier arrival tangent (end - c2).
    final tangent = end - c2;
    final angle = tangent.distanceSquared > 1e-4 ? math.atan2(tangent.dy, tangent.dx) : math.pi / 2;
    final headLen = (isUp || isDown || isCrit) ? 8.5 : 7.0;
    const headSpread = 0.44;
    final leftWing = Offset(
      end.dx - headLen * math.cos(angle - headSpread),
      end.dy - headLen * math.sin(angle - headSpread),
    );
    final rightWing = Offset(
      end.dx - headLen * math.cos(angle + headSpread),
      end.dy - headLen * math.sin(angle + headSpread),
    );
    final arrowPath = Path()
      ..moveTo(end.dx, end.dy)
      ..lineTo(leftWing.dx, leftWing.dy)
      ..lineTo(rightWing.dx, rightWing.dy)
      ..close();
    canvas.drawPath(arrowPath, Paint()..color = strokeColor);

    // Optional edge label pill painted cleanly at cubic Bezier midpoint (t = 0.5).
    final label = edge.label;
    if (label != null && label.isNotEmpty) {
      final mid = _cubicPoint(start, c1, c2, end, 0.5);
      _paintEdgeLabel(
        canvas,
        mid,
        label,
        strokeColor,
        dimmed: (hasSpotlight || showCriticalPath) && !(isUp || isDown || isCrit),
      );
    }
  }

  double _portOffset(int index, int count, double nodeWidth) {
    if (count <= 1) return 0.0;
    final spread = math.min(nodeWidth * 0.44, (count - 1) * 18.0);
    final t = index / (count - 1);
    return (t - 0.5) * spread;
  }

  Offset _cubicPoint(Offset p0, Offset p1, Offset p2, Offset p3, double t) {
    final u = 1.0 - t;
    final uu = u * u;
    final tt = t * t;
    final uuu = uu * u;
    final ttt = tt * t;
    return Offset(
      uuu * p0.dx + 3 * uu * t * p1.dx + 3 * u * tt * p2.dx + ttt * p3.dx,
      uuu * p0.dy + 3 * uu * t * p1.dy + 3 * u * tt * p2.dy + ttt * p3.dy,
    );
  }

  void _drawDashedPath(Canvas canvas, Path path, Paint paint) {
    const dashLen = 6.0;
    const gapLen = 4.0;
    for (final metric in path.computeMetrics()) {
      var dist = 0.0;
      while (dist < metric.length) {
        final next = math.min(metric.length, dist + dashLen);
        canvas.drawPath(metric.extractPath(dist, next), paint);
        dist += dashLen + gapLen;
      }
    }
  }

  void _paintEdgeLabel(Canvas canvas, Offset center, String text, Color accent, {required bool dimmed}) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: dimmed ? palette.inkTertiary.withValues(alpha: 0.45) : palette.inkSecondary,
          fontSize: 10,
          fontWeight: FontWeight.w500,
          height: 1.2,
        ),
      ),
      maxLines: 1,
      ellipsis: '…',
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 112);

    final rect = Rect.fromCenter(center: center, width: painter.width + 12, height: painter.height + 5);
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(6));
    canvas.drawRRect(rrect, Paint()..color = palette.card.withValues(alpha: dimmed ? 0.55 : 0.94));
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = accent.withValues(alpha: dimmed ? 0.25 : 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8,
    );
    painter.paint(canvas, Offset(rect.left + 6, rect.top + 2.5));
  }

  @override
  bool shouldRepaint(_ProofEdgesPainter oldDelegate) =>
      oldDelegate.graph != graph ||
      oldDelegate.palette != palette ||
      oldDelegate.selectedNodeId != selectedNodeId ||
      oldDelegate.showCriticalPath != showCriticalPath ||
      oldDelegate.upstreamEdgeIds.length != upstreamEdgeIds.length ||
      oldDelegate.downstreamEdgeIds.length != downstreamEdgeIds.length;
}
