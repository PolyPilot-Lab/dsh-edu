// Blank interactive whiteboard centerpiece for subsequent DSH-EDU home visits:
// - Matches the active whiteboard surface (warm whiteboard / dark chalkboard /
//   engineering grid paper) with subtle dot/grid texture and bottom marker tray.
// - Centers "今天想学点什么？" above one minimal unified component for
//   clicking/dragging files to upload or typing a topic directly.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../board/edu_board_ink.dart';
import '../../desktop/desktop_file_drop.dart' show readDroppedDesktopFile;
import '../../feel/feel.dart';
import '../common/desktop_file_drop_zone.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_board_hero_tile.dart' show EduBoardDeskTrayRail, EduBoardTilePalette;

/// Home blank whiteboard card shown after the first-visit interactive tutorial.
class EduHomeBlankBoardCard extends StatefulWidget {
  const EduHomeBlankBoardCard({
    super.key,
    this.surface,
    this.enabled = true,
    this.compact = false,
    this.onImportMaterial,
    this.onDropFile,
    this.onDropError,
    this.captureDropScope,
    this.onSubmitTopic,
    this.onOpenBoard,
    this.onReplayTutorial,
    this.fileReader = readDroppedDesktopFile,
  });

  static const cardKey = ValueKey('edu-home-blank-board');
  static const dropZoneKey = ValueKey('edu-blank-board-drop-zone');
  static const uploadButtonKey = ValueKey('edu-blank-board-upload-button');
  static const topicFieldKey = ValueKey('edu-blank-board-topic-field');
  static const submitTopicKey = ValueKey('edu-blank-board-submit-topic');
  static const replayTutorialKey = ValueKey('edu-blank-board-replay-tutorial');
  static const expandBoardKey = ValueKey('edu-blank-board-expand');

  final EduBoardSurface? surface;
  final bool enabled;
  final bool compact;
  final VoidCallback? onImportMaterial;
  final ValueChanged<({String name, Uint8List bytes})>? onDropFile;
  final ValueChanged<String>? onDropError;
  final DesktopDropScope Function()? captureDropScope;
  final bool Function(String topic)? onSubmitTopic;
  final VoidCallback? onOpenBoard;
  final VoidCallback? onReplayTutorial;
  final DesktopFileDropReader fileReader;

  @override
  State<EduHomeBlankBoardCard> createState() => _EduHomeBlankBoardCardState();
}

class _EduHomeBlankBoardCardState extends State<EduHomeBlankBoardCard> {
  final TextEditingController _topicController = TextEditingController();
  final FocusNode _topicFocus = FocusNode();

  bool get _hasTopic => _topicController.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _topicController.addListener(_onTopicChanged);
  }

  @override
  void dispose() {
    _topicController
      ..removeListener(_onTopicChanged)
      ..dispose();
    _topicFocus.dispose();
    super.dispose();
  }

  void _onTopicChanged() {
    if (mounted) setState(() {});
  }

  void _submitTopic() {
    final handler = widget.onSubmitTopic;
    if (!widget.enabled || handler == null) return;
    final topic = _topicController.text.trim();
    if (topic.isEmpty) {
      _topicFocus.requestFocus();
      return;
    }
    if (!handler(topic)) return;
    Feel.tick();
    _topicController.clear();
    _topicFocus.unfocus();
  }

  void _handleUploadTap() {
    final handler = widget.onImportMaterial;
    if (!widget.enabled || handler == null) return;
    Feel.tick();
    handler();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = EduBoardTilePalette.forContext(context, widget.surface);
    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final radius = widget.compact ? AppShape.lg : 24.0;
    final hPad = widget.compact ? 14.0 : 24.0;

    return Semantics(
      container: true,
      label: '空白白板，今天想学点什么？点击或拖入文件，或输入主题',
      child: Container(
        decoration: BoxDecoration(
          color: palette.boardBg,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: palette.frameBorder, width: 1.25),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: palette.isDark ? 0.26 : 0.07),
              blurRadius: widget.compact ? 16 : 24,
              offset: Offset(0, widget.compact ? 6 : 10),
            ),
            BoxShadow(
              color: Colors.black.withValues(alpha: palette.isDark ? 0.14 : 0.03),
              blurRadius: 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CustomPaint(
              painter: _BlankBoardSurfacePainter(palette: palette),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  hPad,
                  widget.compact ? 10 : 14,
                  hPad,
                  widget.compact ? 16 : 24,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.onReplayTutorial != null || widget.onOpenBoard != null)
                      _buildTopActions(theme, palette),
                    SizedBox(height: widget.compact ? 10 : 16),
                    Center(
                      child: Text(
                        '今天想学点什么？',
                        textAlign: TextAlign.center,
                        style: (widget.compact ? theme.textTheme.titleLarge : theme.textTheme.headlineSmall)?.copyWith(
                          fontSize: widget.compact ? 20 : 25,
                          fontWeight: FontWeight.w700,
                          color: palette.inkPrimary,
                          letterSpacing: -0.25,
                          height: 1.25,
                        ),
                      ),
                    ),
                    SizedBox(height: widget.compact ? 14 : 18),
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 520),
                        child: DesktopFileDropZone(
                          key: EduHomeBlankBoardCard.dropZoneKey,
                          enabled: widget.enabled,
                          onFileDropped: widget.onDropFile,
                          onDropError: widget.onDropError,
                          captureDropScope: widget.captureDropScope,
                          fileReader: widget.fileReader,
                          builder: (context, isHovering) => _buildUnifiedComposer(
                            context,
                            theme,
                            palette,
                            isHovering: isHovering,
                            reducedMotion: reducedMotion,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            EduBoardDeskTrayRail(palette: palette, compact: widget.compact),
          ],
        ),
      ),
    );
  }

  Widget _buildTopActions(ThemeData theme, EduBoardTilePalette palette) {
    final canReplay = widget.enabled && widget.onReplayTutorial != null;
    final canExpand = widget.enabled && widget.onOpenBoard != null;

    Widget quietButton({
      required Key key,
      required IconData icon,
      required String label,
      required VoidCallback? onPressed,
    }) => TextButton.icon(
      key: key,
      onPressed: onPressed == null
          ? null
          : () {
              Feel.tick();
              onPressed();
            },
      style: TextButton.styleFrom(
        foregroundColor: palette.inkMuted,
        disabledForegroundColor: palette.inkMuted.withValues(alpha: 0.45),
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        minimumSize: const Size(0, 26),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w600),
      ),
      icon: Icon(icon, size: 12.5),
      label: Text(label),
    );

    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: Wrap(
        spacing: 2,
        runSpacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (widget.onReplayTutorial != null)
            quietButton(
              key: EduHomeBlankBoardCard.replayTutorialKey,
              icon: AppIcons.replay,
              label: '教程',
              onPressed: canReplay ? widget.onReplayTutorial : null,
            ),
          if (widget.onOpenBoard != null)
            quietButton(
              key: EduHomeBlankBoardCard.expandBoardKey,
              icon: AppIcons.fullscreen,
              label: '展开',
              onPressed: canExpand ? widget.onOpenBoard : null,
            ),
        ],
      ),
    );
  }

  Widget _buildUnifiedComposer(
    BuildContext context,
    ThemeData theme,
    EduBoardTilePalette palette, {
    required bool isHovering,
    required bool reducedMotion,
  }) {
    final canUpload = widget.enabled && widget.onImportMaterial != null;
    final canSubmit = widget.enabled && widget.onSubmitTopic != null && _hasTopic;
    final bgColor = isHovering
        ? Color.alphaBlend(palette.accent.withValues(alpha: palette.isDark ? 0.16 : 0.08), palette.stageBg)
        : palette.stageBg;
    final borderColor = isHovering ? palette.accent : palette.frameBorder;

    return AnimatedContainer(
      duration: reducedMotion ? Duration.zero : AppMotion.quick,
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(18),
      ),
      child: CustomPaint(
        foregroundPainter: _BlankBoardBorderPainter(
          color: borderColor,
          radius: 18,
          dashed: !isHovering,
          strokeWidth: isHovering ? 1.8 : 1.15,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Material(
                type: MaterialType.transparency,
                child: InkWell(
                  key: EduHomeBlankBoardCard.uploadButtonKey,
                  onTap: canUpload ? _handleUploadTap : null,
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: widget.compact ? 12 : 16,
                      vertical: widget.compact ? 11 : 13,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: widget.compact ? 34 : 36,
                          height: widget.compact ? 34 : 36,
                          decoration: BoxDecoration(
                            color: isHovering
                                ? palette.accent.withValues(alpha: palette.isDark ? 0.28 : 0.16)
                                : palette.accentSoft,
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Icon(
                            AppIcons.fileNew,
                            size: widget.compact ? 17 : 18,
                            color: palette.accent,
                          ),
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isHovering ? '松开上传' : '点击或拖入文件',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: isHovering ? palette.accent : palette.inkPrimary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'PDF · PPTX · DOCX · 图片',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: palette.inkMuted,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        Icon(AppIcons.disclosure, size: 15, color: palette.inkMuted),
                      ],
                    ),
                  ),
                ),
              ),
              Divider(
                height: 1,
                thickness: 0.8,
                color: palette.frameBorder.withValues(alpha: 0.72),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  widget.compact ? 10 : 12,
                  7,
                  widget.compact ? 8 : 10,
                  7,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 2, right: 8),
                      child: Icon(AppIcons.write, size: 16, color: palette.inkMuted),
                    ),
                    Expanded(
                      child: TextField(
                        key: EduHomeBlankBoardCard.topicFieldKey,
                        controller: _topicController,
                        focusNode: _topicFocus,
                        enabled: widget.enabled && widget.onSubmitTopic != null,
                        textInputAction: TextInputAction.send,
                        minLines: 1,
                        maxLines: 2,
                        onSubmitted: (_) => _submitTopic(),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: palette.inkPrimary,
                          height: 1.35,
                        ),
                        decoration: InputDecoration(
                          isDense: true,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                          filled: false,
                          contentPadding: const EdgeInsets.symmetric(vertical: 6),
                          hintText: '输入主题…',
                          hintStyle: theme.textTheme.bodyMedium?.copyWith(
                            color: palette.inkMuted,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      key: EduHomeBlankBoardCard.submitTopicKey,
                      onPressed: canSubmit ? _submitTopic : null,
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.accent,
                        foregroundColor: palette.onAccent,
                        disabledBackgroundColor: palette.pillBg,
                        disabledForegroundColor: palette.inkMuted,
                        minimumSize: Size(0, widget.compact ? 32 : 34),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                        shape: const StadiumBorder(),
                        textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      icon: const Icon(AppIcons.play, size: 12.5),
                      label: const Text('开始'),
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

class _BlankBoardSurfacePainter extends CustomPainter {
  const _BlankBoardSurfacePainter({required this.palette});

  final EduBoardTilePalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    if (palette.surface == EduBoardSurface.gridPaper) {
      final paint = Paint()
        ..color = palette.gridColor.withValues(alpha: 0.52)
        ..strokeWidth = 0.75;
      const step = 20.0;
      for (var x = step; x < size.width; x += step) {
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
      }
      for (var y = step; y < size.height; y += step) {
        canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
      }
      return;
    }

    final dotPaint = Paint()
      ..color = palette.gridColor.withValues(alpha: palette.isDark ? 0.42 : 0.55);
    const step = 18.0;
    for (var x = 12.0; x < size.width; x += step) {
      for (var y = 12.0; y < size.height; y += step) {
        canvas.drawCircle(Offset(x, y), 0.85, dotPaint);
      }
    }
  }

  @override
  bool shouldRepaint(_BlankBoardSurfacePainter old) => old.palette != palette;
}

class _BlankBoardBorderPainter extends CustomPainter {
  const _BlankBoardBorderPainter({
    required this.color,
    required this.radius,
    required this.dashed,
    required this.strokeWidth,
  });

  final Color color;
  final double radius;
  final bool dashed;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(strokeWidth / 2),
      Radius.circular(math.max(0, radius - strokeWidth / 2)),
    );
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    if (!dashed) {
      canvas.drawRRect(rrect, paint);
      return;
    }

    final path = Path()..addRRect(rrect);
    const dashLen = 6.5;
    const gapLen = 4.5;
    for (final metric in path.computeMetrics()) {
      var dist = 0.0;
      while (dist < metric.length) {
        final next = math.min(dist + dashLen, metric.length);
        canvas.drawPath(metric.extractPath(dist, next), paint);
        dist = next + gapLen;
      }
    }
  }

  @override
  bool shouldRepaint(_BlankBoardBorderPainter old) =>
      old.color != color || old.radius != radius || old.dashed != dashed || old.strokeWidth != strokeWidth;
}
