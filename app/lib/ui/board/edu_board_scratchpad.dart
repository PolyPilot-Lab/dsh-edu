// In-whiteboard tactile Student Scratchpad ("我的演算纸") widget.
//
// Provides a calm academic ruled/grid draft sheet embedded beside any problem
// or derivation step:
// - Wrapped in [EduBoardInteractiveZone] so writing never fights surrounding 2D
//   canvas pan gestures, with an eager paper-surface gesture recognizer so
//   ancestor scroll views never steal vertical strokes.
// - Powered by [EduInkController] for pressure/velocity tapered strokes,
//   swept-segment erasing, inverted-stylus erase, undo/redo, and JSON ink sync.
// - Adapts cleanly across all 3 [EduBoardSurface] presets (warm ivory
//   whiteboard ruled sheet, engineering grid paper, and dark slate chalkboard)
//   and across narrow (~320px) and wide viewports with zero RenderFlex overflow.

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../board/edu_board_ink.dart';
import '../../feel/feel.dart';
import '../common/pressable.dart';
import '../theme/app_icons.dart';
import '../theme/motion.dart';
import '../theme/typography.dart';
import 'edu_board_hero_tile.dart';
import 'edu_board_labs.dart';

/// Tactile ruled/grid student scratchpad ("我的演算纸") designed to sit right
/// beside a whiteboard problem or derivation step.
class EduBoardScratchpad extends StatefulWidget {
  const EduBoardScratchpad({
    super.key,
    required this.stepId,
    this.promptHint,
    this.surface = EduBoardSurface.whiteboard,
    this.initialInkJson,
    this.onInkChanged,
    this.onSubmitForCheck,
    this.collapsible = true,
    this.initiallyExpanded = false,
    this.canvasHeight = 196.0,
    this.showMarginLine = true,
  });

  /// Identifier of the whiteboard step this scratchpad belongs to.
  final String stepId;

  /// Optional light watermark cue displayed on the first ruled line when empty.
  final String? promptHint;

  /// Physical board surface skin (`whiteboard`, `gridPaper`, or `chalkboard`).
  final EduBoardSurface surface;

  /// Optional serialized [EduInkController] JSON used to restore prior strokes.
  final String? initialInkJson;

  /// Fired whenever committed strokes change (draw, erase, undo, redo, clear).
  final ValueChanged<String>? onInkChanged;

  /// Fired when the student taps 「批改这一步」 with at least one committed stroke.
  final void Function(List<EduInkStroke> strokes, Size canvasSize)? onSubmitForCheck;

  /// Whether the scratchpad can collapse into a compact single-row strip.
  final bool collapsible;

  /// Initial expansion state when [collapsible] is true.
  final bool initiallyExpanded;

  /// Logical height of the ruled/grid writing surface when expanded.
  final double canvasHeight;

  /// Whether to paint the faint vertical exam-paper left margin rule.
  final bool showMarginLine;

  static ValueKey<String> toggleKey(String stepId) => ValueKey('scratchpad-toggle-$stepId');
  static ValueKey<String> canvasKey(String stepId) => ValueKey('scratchpad-canvas-$stepId');
  static ValueKey<String> bluePenKey(String stepId) => ValueKey('scratchpad-tool-blue-$stepId');
  static ValueKey<String> redPenKey(String stepId) => ValueKey('scratchpad-tool-red-$stepId');
  static ValueKey<String> eraserKey(String stepId) => ValueKey('scratchpad-tool-eraser-$stepId');
  static ValueKey<String> undoKey(String stepId) => ValueKey('scratchpad-undo-$stepId');
  static ValueKey<String> redoKey(String stepId) => ValueKey('scratchpad-redo-$stepId');
  static ValueKey<String> clearKey(String stepId) => ValueKey('scratchpad-clear-$stepId');
  static ValueKey<String> submitKey(String stepId) => ValueKey('scratchpad-submit-$stepId');

  @override
  State<EduBoardScratchpad> createState() => _EduBoardScratchpadState();
}

class _EduBoardScratchpadState extends State<EduBoardScratchpad> {
  static const _narrowBreakpoint = 472.0;
  static const _hintText = '写完关键一步，点「批改」只点破第一处错';

  EduInkController _ink = EduInkController();
  int _inkVersion = 0;
  String? _lastSyncedJson;

  late bool _expanded = !widget.collapsible || widget.initiallyExpanded;
  EduBoardTool _tool = EduBoardTool.bluePen;

  int? _activePointer;
  bool _activePointerIsStylus = false;
  bool _drawing = false;
  Offset? _activeTip;
  Offset? _hoverPos;
  bool _hoverIsInvertedStylus = false;
  Size _canvasSize = Size.zero;

  @override
  void initState() {
    super.initState();
    _loadInitialInk(widget.initialInkJson);
  }

  @override
  void didUpdateWidget(covariant EduBoardScratchpad oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.collapsible && !_expanded) {
      _expanded = true;
    }
    if (oldWidget.stepId != widget.stepId) {
      _resetPointerState();
      _ink = EduInkController();
      _loadInitialInk(widget.initialInkJson);
      _inkVersion++;
      _expanded = !widget.collapsible || widget.initiallyExpanded;
      return;
    }
    if (widget.initialInkJson != oldWidget.initialInkJson && widget.initialInkJson != _lastSyncedJson) {
      _resetPointerState();
      _ink = EduInkController();
      _loadInitialInk(widget.initialInkJson);
      _inkVersion++;
    }
  }

  @override
  void dispose() {
    _ink.cancel();
    super.dispose();
  }

  void _loadInitialInk(String? raw) {
    _lastSyncedJson = raw;
    if (raw != null && raw.trim().isNotEmpty) {
      _ink.loadJson(raw);
    }
  }

  void _resetPointerState() {
    _activePointer = null;
    _activePointerIsStylus = false;
    _drawing = false;
    _activeTip = null;
    _hoverPos = null;
    _hoverIsInvertedStylus = false;
    _ink.cancel();
  }

  void _notifyInkChanged() {
    final encoded = _ink.encodeJson();
    _lastSyncedJson = encoded;
    widget.onInkChanged?.call(encoded);
  }

  void _toggleExpanded() {
    if (!widget.collapsible) return;
    Feel.tick();
    setState(() {
      if (_expanded) _resetPointerState();
      _expanded = !_expanded;
    });
  }

  void _selectTool(EduBoardTool tool) {
    if (_tool == tool) return;
    Feel.tick();
    setState(() => _tool = tool);
  }

  void _handleUndo() {
    if (!_ink.undo()) return;
    Feel.tick();
    setState(() => _inkVersion++);
    _notifyInkChanged();
  }

  void _handleRedo() {
    if (!_ink.redo()) return;
    Feel.tick();
    setState(() => _inkVersion++);
    _notifyInkChanged();
  }

  void _handleClear() {
    if (!_ink.clearAll()) return;
    Feel.tick();
    setState(() => _inkVersion++);
    _notifyInkChanged();
  }

  void _handleSubmit() {
    if (_ink.strokes.isEmpty) return;
    final cb = widget.onSubmitForCheck;
    if (cb == null) return;
    Feel.tap();
    final snapshot = List<EduInkStroke>.unmodifiable(_ink.strokes);
    final size = _canvasSize.width > 0 && _canvasSize.height > 0 ? _canvasSize : Size(320, widget.canvasHeight);
    cb(snapshot, size);
  }

  double? _stylusPressure(PointerEvent e) {
    if (e.kind == PointerDeviceKind.stylus && e.pressureMax > e.pressureMin) {
      return ((e.pressure - e.pressureMin) / (e.pressureMax - e.pressureMin)).clamp(0.0, 1.0);
    }
    return null;
  }

  Offset _clampLocal(Offset pos) {
    if (_canvasSize.width <= 0 || _canvasSize.height <= 0) return pos;
    return Offset(pos.dx.clamp(0.0, _canvasSize.width), pos.dy.clamp(0.0, _canvasSize.height));
  }

  void _onPointerDown(PointerDownEvent e) {
    if (e.buttons != 0 && (e.buttons & kPrimaryButton) == 0) return;
    final isStylus = e.kind == PointerDeviceKind.stylus || e.kind == PointerDeviceKind.invertedStylus;

    // Palm rejection: ignore stray touches while a stylus is actively writing,
    // and ignore extra fingers once a stroke is in progress.
    if (_activePointer != null) {
      if (_activePointerIsStylus || !isStylus) return;
      // Stylus preempts a resting palm/touch cleanly.
      _ink.cancel();
    }

    final effectiveTool = e.kind == PointerDeviceKind.invertedStylus ? EduBoardTool.eraser : _tool;
    final local = _clampLocal(e.localPosition);
    final started = _ink.begin(
      local,
      effectiveTool,
      1.0,
      weight: EduInkWeight.fine,
      pressure: _stylusPressure(e),
      timestampMicros: e.timeStamp.inMicroseconds,
    );
    if (!started) return;

    setState(() {
      _activePointer = e.pointer;
      _activePointerIsStylus = isStylus;
      _drawing = true;
      _activeTip = local;
      _hoverPos = null;
      _inkVersion++;
    });
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (!_drawing || e.pointer != _activePointer) return;
    final local = _clampLocal(e.localPosition);
    final changed = _ink.move(
      local,
      pressure: _stylusPressure(e),
      timestampMicros: e.timeStamp.inMicroseconds,
    );
    if (changed || _activeTip != local) {
      setState(() {
        _activeTip = local;
        if (changed) _inkVersion++;
      });
    }
  }

  void _onPointerUp(PointerUpEvent e) {
    if (e.pointer != _activePointer) return;
    final committed = _ink.end();
    setState(() {
      _activePointer = null;
      _activePointerIsStylus = false;
      _drawing = false;
      _activeTip = null;
      _inkVersion++;
    });
    if (committed) {
      _notifyInkChanged();
    }
  }

  void _onPointerCancel(PointerCancelEvent e) {
    if (e.pointer != _activePointer) return;
    _ink.cancel();
    setState(() {
      _activePointer = null;
      _activePointerIsStylus = false;
      _drawing = false;
      _activeTip = null;
      _inkVersion++;
    });
  }

  void _onPointerHover(PointerHoverEvent e) {
    if (_drawing) return;
    setState(() {
      _hoverPos = e.localPosition;
      _hoverIsInvertedStylus = e.kind == PointerDeviceKind.invertedStylus;
    });
  }

  void _onPointerExit(PointerExitEvent _) {
    if (_hoverPos == null) return;
    setState(() {
      _hoverPos = null;
      _hoverIsInvertedStylus = false;
    });
  }

  Color _blueInkColor(bool isDark) => isDark ? const Color(0xFF7FD0FF) : const Color(0xFF1F4EC4);
  Color _redInkColor(bool isDark) => isDark ? const Color(0xFFFF9080) : const Color(0xFFD9402B);

  @override
  Widget build(BuildContext context) {
    final palette = EduBoardTilePalette.of(widget.surface);
    final disableAnimations = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final content = _expanded
        ? _buildExpanded(context, palette, disableAnimations)
        : _buildCollapsed(context, palette);

    return EduBoardInteractiveZone(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.boardBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: palette.frameBorder),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(11),
          child: disableAnimations
              ? content
              : AnimatedSize(
                  duration: AppMotion.collapse,
                  curve: AppMotion.collapseCurve,
                  alignment: Alignment.topCenter,
                  child: content,
                ),
        ),
      ),
    );
  }

  Widget _buildCollapsed(BuildContext context, EduBoardTilePalette palette) {
    final textTheme = Theme.of(context).textTheme;
    final strokeCount = _ink.strokes.length;
    final prompt = widget.promptHint?.trim();
    final subtitle = strokeCount > 0
        ? '已写 $strokeCount 笔 · 点击继续演算'
        : (prompt != null && prompt.isNotEmpty ? prompt : '展开草稿纸写出推导过程');

    return Pressable(
      key: EduBoardScratchpad.toggleKey(widget.stepId),
      onTap: _toggleExpanded,
      semanticLabel: '展开我的演算纸',
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(
          children: [
            Icon(AppIcons.write, size: 15, color: palette.accent),
            const SizedBox(width: 7),
            Text(
              '我的演算纸',
              style: textTheme.labelMedium?.copyWith(
                color: palette.inkPrimary,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.1,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelSmall?.copyWith(
                  color: strokeCount > 0 ? palette.inkSecondary : palette.inkMuted,
                  fontWeight: strokeCount > 0 ? FontWeight.w500 : FontWeight.w400,
                ),
              ),
            ),
            if (strokeCount > 0) ...[
              const SizedBox(width: 6),
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(shape: BoxShape.circle, color: palette.accent),
              ),
            ],
            const SizedBox(width: 6),
            Icon(AppIcons.expand, size: 14, color: palette.inkMuted),
          ],
        ),
      ),
    );
  }

  Widget _buildExpanded(
    BuildContext context,
    EduBoardTilePalette palette,
    bool disableAnimations,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final hasStrokes = _ink.strokes.isNotEmpty;
    final canSubmit = hasStrokes && widget.onSubmitForCheck != null;
    final hairline = palette.frameBorder.withValues(alpha: 0.72);
    final prompt = widget.promptHint?.trim();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildMiniBar(
          context: context,
          palette: palette,
          disableAnimations: disableAnimations,
          canSubmit: canSubmit,
        ),
        Container(height: 1, color: hairline),
        SizedBox(
          height: widget.canvasHeight,
          child: ColoredBox(
            color: palette.stageBg,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final w = constraints.maxWidth.isFinite ? constraints.maxWidth : 320.0;
                final h = constraints.maxHeight.isFinite ? constraints.maxHeight : widget.canvasHeight;
                _canvasSize = Size(w, h);
                return ClipRect(
                  child: MouseRegion(
                    cursor: _tool == EduBoardTool.eraser ? SystemMouseCursors.cell : SystemMouseCursors.precise,
                    onHover: _onPointerHover,
                    onExit: _onPointerExit,
                    child: RawGestureDetector(
                      behavior: HitTestBehavior.opaque,
                      gestures: <Type, GestureRecognizerFactory>{
                        _EagerScratchpadGestureRecognizer:
                            GestureRecognizerFactoryWithHandlers<_EagerScratchpadGestureRecognizer>(
                              () => _EagerScratchpadGestureRecognizer(),
                              (_) {},
                            ),
                      },
                      child: Listener(
                        key: EduBoardScratchpad.canvasKey(widget.stepId),
                        behavior: HitTestBehavior.opaque,
                        onPointerDown: _onPointerDown,
                        onPointerMove: _onPointerMove,
                        onPointerUp: _onPointerUp,
                        onPointerCancel: _onPointerCancel,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            CustomPaint(
                              painter: _ScratchpadPainter(
                                surface: widget.surface,
                                palette: palette,
                                ink: _ink,
                                version: _inkVersion,
                                showMarginLine: widget.showMarginLine,
                                activeTool: _hoverIsInvertedStylus ? EduBoardTool.eraser : _tool,
                                activeTip: _activeTip,
                                hoverPos: _hoverPos,
                                blueInk: _blueInkColor(palette.isDark),
                                redInk: _redInkColor(palette.isDark),
                              ),
                            ),
                            if (!hasStrokes && !_drawing)
                              IgnorePointer(
                                child: Padding(
                                  padding: EdgeInsets.fromLTRB(widget.showMarginLine ? 42 : 14, 7, 14, 8),
                                  child: Text(
                                    (prompt != null && prompt.isNotEmpty) ? prompt : '在此演算关键推导步骤…',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.bodySmall?.copyWith(
                                      color: palette.inkMuted.withValues(alpha: palette.isDark ? 0.68 : 0.72),
                                      fontSize: 12,
                                      height: 28 / 12,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        Container(height: 1, color: hairline),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _hintText,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(
                    color: palette.inkMuted,
                    fontSize: 11,
                    height: 1.3,
                  ),
                ),
              ),
              if (hasStrokes) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: palette.pillBg,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: palette.pillBorder),
                  ),
                  child: Text(
                    '${_ink.strokes.length} 笔',
                    style: AppType.tabular(
                      (textTheme.labelSmall ?? const TextStyle(fontSize: 10.5)).copyWith(
                        color: palette.inkSecondary,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMiniBar({
    required BuildContext context,
    required EduBoardTilePalette palette,
    required bool disableAnimations,
    required bool canSubmit,
  }) {
    final textTheme = Theme.of(context).textTheme;
    final blueInk = _blueInkColor(palette.isDark);
    final redInk = _redInkColor(palette.isDark);
    final hasStrokes = _ink.strokes.isNotEmpty;
    final animDuration = disableAnimations ? Duration.zero : AppMotion.quick;

    Widget buildTitle({required bool expand}) {
      final inner = Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        children: [
          Icon(AppIcons.write, size: 14, color: palette.accent),
          const SizedBox(width: 6),
          if (expand)
            Flexible(
              child: Text(
                '我的演算纸',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelMedium?.copyWith(
                  color: palette.inkPrimary,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.1,
                ),
              ),
            )
          else
            Text(
              '我的演算纸',
              maxLines: 1,
              softWrap: false,
              style: textTheme.labelMedium?.copyWith(
                color: palette.inkPrimary,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.1,
              ),
            ),
          if (widget.collapsible) ...[
            const SizedBox(width: 4),
            Icon(AppIcons.collapse, size: 13, color: palette.inkMuted),
          ],
        ],
      );

      if (!widget.collapsible) {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
          child: inner,
        );
      }
      return Pressable(
        key: EduBoardScratchpad.toggleKey(widget.stepId),
        onTap: _toggleExpanded,
        semanticLabel: '收起我的演算纸',
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 3),
          child: inner,
        ),
      );
    }

    final toolButtons = <Widget>[
      _MiniToolButton(
        key: EduBoardScratchpad.bluePenKey(widget.stepId),
        icon: AppIcons.edit,
        tooltip: palette.isDark ? '蓝粉笔' : '蓝笔',
        tint: blueInk,
        swatchColor: blueInk,
        selected: _tool == EduBoardTool.bluePen,
        palette: palette,
        duration: animDuration,
        onTap: () => _selectTool(EduBoardTool.bluePen),
      ),
      _MiniToolButton(
        key: EduBoardScratchpad.redPenKey(widget.stepId),
        icon: AppIcons.edit,
        tooltip: palette.isDark ? '红粉笔' : '红笔',
        tint: redInk,
        swatchColor: redInk,
        selected: _tool == EduBoardTool.redPen,
        palette: palette,
        duration: animDuration,
        onTap: () => _selectTool(EduBoardTool.redPen),
      ),
      _MiniToolButton(
        key: EduBoardScratchpad.eraserKey(widget.stepId),
        icon: AppIcons.clearAll,
        tooltip: '橡皮擦',
        selected: _tool == EduBoardTool.eraser,
        palette: palette,
        duration: animDuration,
        onTap: () => _selectTool(EduBoardTool.eraser),
      ),
      Container(
        width: 1,
        height: 14,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        color: palette.frameBorder,
      ),
      _MiniToolButton(
        key: EduBoardScratchpad.undoKey(widget.stepId),
        icon: AppIcons.skipBack,
        tooltip: '撤销',
        enabled: _ink.canUndo,
        palette: palette,
        duration: animDuration,
        onTap: _ink.canUndo ? _handleUndo : null,
      ),
      _MiniToolButton(
        key: EduBoardScratchpad.redoKey(widget.stepId),
        icon: AppIcons.retry,
        tooltip: '重做',
        enabled: _ink.canRedo,
        palette: palette,
        duration: animDuration,
        onTap: _ink.canRedo ? _handleRedo : null,
      ),
      _MiniToolButton(
        key: EduBoardScratchpad.clearKey(widget.stepId),
        icon: AppIcons.delete,
        tooltip: '清空草稿',
        tint: hasStrokes ? redInk : null,
        enabled: hasStrokes,
        palette: palette,
        duration: animDuration,
        onTap: hasStrokes ? _handleClear : null,
      ),
    ];

    final submitPill = _SubmitCheckPill(
      key: EduBoardScratchpad.submitKey(widget.stepId),
      enabled: canSubmit,
      palette: palette,
      duration: animDuration,
      onTap: canSubmit ? _handleSubmit : null,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= _narrowBreakpoint;
        if (wide) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(10, 7, 9, 7),
            child: Row(
              children: [
                buildTitle(expand: false),
                const Spacer(),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < toolButtons.length; i++) ...[
                      if (i > 0) const SizedBox(width: 2),
                      toolButtons[i],
                    ],
                  ],
                ),
                const SizedBox(width: 8),
                submitPill,
              ],
            ),
          );
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 7, 8, 6),
              child: Row(
                children: [
                  Expanded(child: buildTitle(expand: true)),
                  const SizedBox(width: 8),
                  submitPill,
                ],
              ),
            ),
            Container(height: 1, color: palette.frameBorder.withValues(alpha: 0.45)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              child: Wrap(
                spacing: 3,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: toolButtons,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _MiniToolButton extends StatelessWidget {
  const _MiniToolButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.palette,
    required this.duration,
    this.tint,
    this.swatchColor,
    this.selected = false,
    this.enabled = true,
    this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final EduBoardTilePalette palette;
  final Duration duration;
  final Color? tint;
  final Color? swatchColor;
  final bool selected;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final activeColor = tint ?? palette.accent;
    final iconColor = !enabled
        ? palette.inkMuted.withValues(alpha: 0.36)
        : selected
        ? activeColor
        : (tint ?? palette.inkSecondary);
    final bgColor = selected ? activeColor.withValues(alpha: palette.isDark ? 0.22 : 0.14) : Colors.transparent;
    final borderColor = selected ? activeColor.withValues(alpha: palette.isDark ? 0.52 : 0.38) : Colors.transparent;

    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 450),
      child: Pressable(
        enabled: enabled && onTap != null,
        onTap: enabled ? onTap : null,
        semanticLabel: tooltip,
        haptic: false,
        child: AnimatedContainer(
          duration: duration,
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: borderColor),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Icon(icon, size: 15, color: iconColor),
              if (swatchColor != null)
                Positioned(
                  right: 4,
                  bottom: 4,
                  child: Container(
                    width: 5,
                    height: 5,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: swatchColor,
                      border: Border.all(color: palette.boardBg, width: 0.8),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SubmitCheckPill extends StatelessWidget {
  const _SubmitCheckPill({
    super.key,
    required this.enabled,
    required this.palette,
    required this.duration,
    required this.onTap,
  });

  final bool enabled;
  final EduBoardTilePalette palette;
  final Duration duration;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final bg = enabled ? palette.accent : palette.pillBg;
    final fg = enabled ? palette.onAccent : palette.inkMuted.withValues(alpha: 0.72);
    final border = enabled ? palette.accent : palette.pillBorder;

    return Pressable(
      enabled: enabled,
      onTap: enabled ? onTap : null,
      haptic: false,
      child: AnimatedContainer(
        duration: duration,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(AppIcons.done, size: 13, color: fg),
            const SizedBox(width: 4),
            Text(
              '批改这一步',
              maxLines: 1,
              softWrap: false,
              style: textTheme.labelSmall?.copyWith(
                color: fg,
                fontWeight: FontWeight.w700,
                fontSize: 11.5,
                letterSpacing: 0.1,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Immediately claims pointer sequences inside the paper surface so ancestor
/// scrollables or card tap detectors never steal vertical handwriting strokes.
class _EagerScratchpadGestureRecognizer extends OneSequenceGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }

  @override
  String get debugDescription => 'edu-scratchpad-eager-draw';

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      stopTrackingPointer(event.pointer);
    }
  }
}

class _ScratchpadPainter extends CustomPainter {
  _ScratchpadPainter({
    required this.surface,
    required this.palette,
    required this.ink,
    required this.version,
    required this.showMarginLine,
    required this.activeTool,
    required this.activeTip,
    required this.hoverPos,
    required this.blueInk,
    required this.redInk,
  });

  final EduBoardSurface surface;
  final EduBoardTilePalette palette;
  final EduInkController ink;
  final int version;
  final bool showMarginLine;
  final EduBoardTool activeTool;
  final Offset? activeTip;
  final Offset? hoverPos;
  final Color blueInk;
  final Color redInk;

  static const double _ruledSpacing = 28.0;
  static const double _gridSpacing = 24.0;
  static const double _marginX = 32.0;

  Color _colorFor(EduInkKind kind) => switch (kind) {
    EduInkKind.blue => blueInk,
    EduInkKind.red => redInk,
    EduInkKind.highlighter => const Color(0xFFFFDF59).withValues(alpha: palette.isDark ? 0.30 : 0.44),
  };

  void _paintPaperRules(Canvas canvas, Size size) {
    switch (surface) {
      case EduBoardSurface.gridPaper:
        final minor = Paint()
          ..color = palette.gridColor.withValues(alpha: 0.62)
          ..strokeWidth = 0.8;
        final major = Paint()
          ..color = palette.gridColor.withValues(alpha: 0.92)
          ..strokeWidth = 1.0;
        var col = 1;
        for (var x = _gridSpacing; x < size.width; x += _gridSpacing, col++) {
          canvas.drawLine(Offset(x, 0), Offset(x, size.height), col % 4 == 0 ? major : minor);
        }
        var row = 1;
        for (var y = _gridSpacing; y < size.height; y += _gridSpacing, row++) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), row % 4 == 0 ? major : minor);
        }
      case EduBoardSurface.chalkboard:
        final chalkRule = Paint()
          ..color = palette.gridColor.withValues(alpha: 0.68)
          ..strokeWidth = 0.9;
        for (var y = _ruledSpacing; y < size.height; y += _ruledSpacing) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), chalkRule);
        }
      case EduBoardSurface.whiteboard:
        final rulePaint = Paint()
          ..color = palette.gridColor.withValues(alpha: 0.62)
          ..strokeWidth = 0.9;
        for (var y = _ruledSpacing; y < size.height; y += _ruledSpacing) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), rulePaint);
        }
    }

    if (showMarginLine && size.width > _marginX + 60) {
      final marginPaint = Paint()
        ..color = palette.redCue.withValues(alpha: palette.isDark ? 0.22 : 0.24)
        ..strokeWidth = 1.0;
      canvas.drawLine(Offset(_marginX, 0), Offset(_marginX, size.height), marginPaint);
    }
  }

  void _drawStroke(Canvas canvas, EduInkStroke stroke) {
    final pts = stroke.points;
    if (pts.isEmpty) return;
    final color = _colorFor(stroke.kind);

    if (stroke.kind == EduInkKind.highlighter) {
      final paint = Paint()
        ..color = color
        ..strokeWidth = stroke.width
        ..strokeCap = StrokeCap.square
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke
        ..blendMode = palette.isDark ? BlendMode.srcOver : BlendMode.multiply;
      if (pts.length == 1) {
        canvas.drawCircle(pts.first, stroke.width / 2, Paint()..color = color);
        return;
      }
      final path = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (var i = 1; i < pts.length - 1; i++) {
        final mid = (pts[i] + pts[i + 1]) / 2;
        path.quadraticBezierTo(pts[i].dx, pts[i].dy, mid.dx, mid.dy);
      }
      path.lineTo(pts.last.dx, pts.last.dy);
      canvas.drawPath(path, paint);
      return;
    }

    if (pts.length == 1) {
      canvas.drawCircle(pts.first, stroke.width * 0.48, Paint()..color = color);
      return;
    }

    void fillTapered(List<Offset> segPts, List<double> segPrs, double w) {
      final outline = buildTaperedStrokeOutline(segPts, segPrs, w);
      if (outline.length < 3) return;
      final path = Path()..moveTo(outline.first.dx, outline.first.dy);
      for (var i = 1; i < outline.length; i++) {
        final prev = outline[i - 1];
        final curr = outline[i];
        final mid = Offset((prev.dx + curr.dx) / 2, (prev.dy + curr.dy) / 2);
        path.quadraticBezierTo(prev.dx, prev.dy, mid.dx, mid.dy);
      }
      path.close();
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.fill
          ..isAntiAlias = true,
      );
    }

    fillTapered(pts, stroke.pressures, stroke.width);
    for (final wing in stroke.extras) {
      if (wing.length >= 2) {
        fillTapered(wing, List.filled(wing.length, 0.92), stroke.width * 0.92);
      }
    }
  }

  void _paintCursor(Canvas canvas) {
    final pos = activeTip ?? hoverPos;
    if (pos == null) return;
    if (activeTool == EduBoardTool.eraser) {
      final r = activeTip != null ? ink.activeEraseRadius : 16.0;
      canvas.drawCircle(pos, r, Paint()..color = redInk.withValues(alpha: 0.10));
      canvas.drawCircle(
        pos,
        r,
        Paint()
          ..color = redInk.withValues(alpha: 0.68)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
      return;
    }
    final ringColor = activeTool == EduBoardTool.redPen ? redInk : blueInk;
    final r = math.max(2.6, (ink.activeStroke?.width ?? 2.4) * 0.72);
    canvas.drawCircle(
      pos,
      r,
      Paint()
        ..color = ringColor.withValues(alpha: activeTip != null ? 0.52 : 0.34)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    _paintPaperRules(canvas, size);

    // Highlighters beneath pen strokes, matching main board ink order.
    for (final s in ink.strokes) {
      if (s.kind == EduInkKind.highlighter) _drawStroke(canvas, s);
    }
    if (ink.activeStroke case final active? when active.kind == EduInkKind.highlighter) {
      _drawStroke(canvas, active);
    }
    for (final s in ink.strokes) {
      if (s.kind != EduInkKind.highlighter) _drawStroke(canvas, s);
    }
    if (ink.activeStroke case final active? when active.kind != EduInkKind.highlighter) {
      _drawStroke(canvas, active);
    }

    _paintCursor(canvas);
  }

  @override
  bool shouldRepaint(_ScratchpadPainter old) =>
      old.surface != surface ||
      old.version != version ||
      old.showMarginLine != showMarginLine ||
      old.activeTool != activeTool ||
      old.activeTip != activeTip ||
      old.hoverPos != hoverPos;
}
