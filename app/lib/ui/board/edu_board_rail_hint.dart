// Right-hand chat rail toggle pill and one-time elastic first-entry hint bubble
// shown when entering the split whiteboard auto-hides the conversation rail.

import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/app_icons.dart';
import 'edu_board_motion.dart';

/// How long the one-time "对话在这里" hint lingers before dismissing itself.
@visibleForTesting
Duration eduBoardRailHintHoldDuration = const Duration(milliseconds: 2800);

/// Top-right toggle pill for expanding/collapsing the split chat rail.
/// Plays a subtle elastic spring nudge when [pulseHint] becomes true on first entry.
class EduBoardRailTogglePill extends StatefulWidget {
  const EduBoardRailTogglePill({
    super.key,
    required this.collapsed,
    required this.hasUnread,
    required this.compact,
    required this.bg,
    required this.border,
    required this.fg,
    required this.accent,
    required this.chalk,
    required this.onTap,
    this.pulseHint = false,
  });

  final bool collapsed;
  final bool hasUnread;
  final bool compact;
  final Color bg;
  final Color border;
  final Color fg;
  final Color accent;
  final bool chalk;
  final VoidCallback onTap;
  final bool pulseHint;

  @override
  State<EduBoardRailTogglePill> createState() => _EduBoardRailTogglePillState();
}

class _EduBoardRailTogglePillState extends State<EduBoardRailTogglePill> with SingleTickerProviderStateMixin {
  late final AnimationController _bounce = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 720),
    value: 1.0,
  );
  Timer? _delay;

  @override
  void initState() {
    super.initState();
    if (widget.pulseHint && widget.collapsed) {
      _schedulePulse();
    }
  }

  @override
  void didUpdateWidget(covariant EduBoardRailTogglePill oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nowActive = widget.pulseHint && widget.collapsed;
    final wasActive = oldWidget.pulseHint && oldWidget.collapsed;
    if (nowActive && !wasActive) {
      _schedulePulse();
    } else if (!nowActive && wasActive) {
      _delay?.cancel();
      _delay = null;
      _bounce.value = 1.0;
    }
  }

  void _schedulePulse() {
    _delay?.cancel();
    _delay = Timer(const Duration(milliseconds: 260), () {
      if (!mounted || !widget.pulseHint || !widget.collapsed) return;
      if (EduBoardMotion.reduced(context)) {
        _bounce.value = 1.0;
        return;
      }
      _bounce.forward(from: 0.0);
    });
  }

  @override
  void dispose() {
    _delay?.cancel();
    _bounce.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tooltip = widget.collapsed ? '滑出右侧对话与讲解栏' : '收起右侧对话栏，专注白板书写';
    final label = widget.collapsed ? '展开讲解' : '收起对话';
    final pillBg = widget.collapsed ? widget.accent.withValues(alpha: widget.chalk ? 0.24 : 0.14) : widget.bg;
    final pillBorder = widget.collapsed ? widget.accent : widget.border;
    final contentColor = widget.collapsed ? widget.accent : widget.fg;
    final pill = Tooltip(
      message: tooltip,
      child: InkWell(
        key: const ValueKey('edu-board-toggle-rail'),
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          height: 36,
          padding: EdgeInsets.symmetric(horizontal: widget.compact ? 9 : 11),
          decoration: BoxDecoration(
            color: pillBg,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: pillBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(AppIcons.sidebar, size: 16, color: contentColor),
                  if (widget.collapsed && widget.hasUnread)
                    Positioned(
                      right: -3,
                      top: -3,
                      child: Container(
                        key: const ValueKey('edu-board-rail-unread-dot'),
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: widget.accent,
                          shape: BoxShape.circle,
                          border: Border.all(color: widget.bg, width: 1.1),
                        ),
                      ),
                    ),
                ],
              ),
              if (!widget.compact) ...[
                const SizedBox(width: 5),
                Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: contentColor,
                    fontWeight: widget.collapsed ? FontWeight.w700 : FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    return AnimatedBuilder(
      animation: _bounce,
      child: pill,
      builder: (context, child) {
        if (_bounce.value >= 0.999) return child!;
        final elastic = Curves.elasticOut.transform(_bounce.value);
        // Scale starts at 0.94 (never 0) and overshoots gently (~1.05) before settling at 1.0.
        final scale = 0.94 + 0.06 * elastic;
        final dx = (1.0 - elastic) * 8.0;
        return Transform.translate(
          offset: Offset(dx, 0),
          child: Transform.scale(scale: scale, child: child),
        );
      },
    );
  }
}

/// One-time floating callout pointing up at [EduBoardRailTogglePill] with an
/// elastic pop-in to tell first-time users where the hidden right chat lives.
class EduBoardRailHintBubble extends StatefulWidget {
  const EduBoardRailHintBubble({
    super.key,
    required this.visible,
    required this.bg,
    required this.fg,
    required this.accent,
    required this.chalk,
    required this.onTap,
    required this.onDismiss,
  });

  final bool visible;
  final Color bg;
  final Color fg;
  final Color accent;
  final bool chalk;
  final VoidCallback onTap;
  final VoidCallback onDismiss;

  @override
  State<EduBoardRailHintBubble> createState() => _EduBoardRailHintBubbleState();
}

class _EduBoardRailHintBubbleState extends State<EduBoardRailHintBubble> with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 620),
    reverseDuration: const Duration(milliseconds: 180),
  );
  Timer? _autoHide;
  bool _mountedBubble = false;

  @override
  void initState() {
    super.initState();
    _anim.addStatusListener(_onStatus);
    if (widget.visible) {
      _mountedBubble = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _enter());
    }
  }

  @override
  void didUpdateWidget(covariant EduBoardRailHintBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible && !oldWidget.visible) {
      setState(() => _mountedBubble = true);
      WidgetsBinding.instance.addPostFrameCallback((_) => _enter());
    } else if (!widget.visible && oldWidget.visible) {
      _exit();
    }
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && !widget.visible && _mountedBubble && mounted) {
      setState(() => _mountedBubble = false);
    }
  }

  void _enter() {
    if (!mounted || !widget.visible) return;
    _autoHide?.cancel();
    if (EduBoardMotion.reduced(context)) {
      _anim.value = 1.0;
    } else {
      _anim.forward(from: 0.0);
    }
    _autoHide = Timer(eduBoardRailHintHoldDuration, () {
      if (mounted && widget.visible) widget.onDismiss();
    });
  }

  void _exit() {
    _autoHide?.cancel();
    _autoHide = null;
    if (!mounted) return;
    if (EduBoardMotion.reduced(context) || _anim.value <= 0.0) {
      _anim.value = 0.0;
      if (_mountedBubble) setState(() => _mountedBubble = false);
    } else {
      _anim.reverse();
    }
  }

  @override
  void dispose() {
    _autoHide?.cancel();
    _anim.removeStatusListener(_onStatus);
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_mountedBubble) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final bubbleBg = widget.chalk ? const Color(0xFF1F3830) : widget.bg;
    final bubbleBorder = widget.accent.withValues(alpha: widget.chalk ? 0.65 : 0.45);
    return AnimatedBuilder(
      animation: _anim,
      builder: (context, child) {
        final raw = _anim.value;
        // Keep Opacity monotonic without overshoot; drive spatial pop with elasticOut on forward.
        final opacity = Curves.easeOut.transform(raw).clamp(0.0, 1.0);
        final spatial = _anim.status == AnimationStatus.reverse
            ? Curves.easeInCubic.transform(raw)
            : Curves.elasticOut.transform(raw);
        final scale = 0.94 + 0.06 * spatial;
        final dy = (1.0 - spatial) * -8.0;
        return Opacity(
          opacity: opacity,
          child: Transform.translate(
            offset: Offset(0, dy),
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.topRight,
              child: child,
            ),
          ),
        );
      },
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const ValueKey('edu-board-rail-hint'),
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: CustomPaint(
                  size: const Size(12, 6),
                  painter: _UpCaretPainter(fill: bubbleBg, stroke: bubbleBorder),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                decoration: BoxDecoration(
                  color: bubbleBg,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: bubbleBorder),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: widget.chalk ? 0.32 : 0.12),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(AppIcons.sidebar, size: 13, color: widget.accent),
                    const SizedBox(width: 5),
                    Text(
                      '对话在这里',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: widget.fg,
                        fontWeight: FontWeight.w700,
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

class _UpCaretPainter extends CustomPainter {
  const _UpCaretPainter({required this.fill, required this.stroke});

  final Color fill;
  final Color stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, size.height)
      ..lineTo(size.width / 2, 0)
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = fill);
    final edge = Path()
      ..moveTo(0, size.height)
      ..lineTo(size.width / 2, 0)
      ..lineTo(size.width, size.height);
    canvas.drawPath(
      edge,
      Paint()
        ..color = stroke
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(_UpCaretPainter oldDelegate) => oldDelegate.fill != fill || oldDelegate.stroke != stroke;
}
