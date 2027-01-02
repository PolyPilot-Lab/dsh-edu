// Default-ON tracked closed-book whiteboard curtain for DSH-EDU.
//
// Obscures whiteboard derivations behind an opaque/frosted surface-matched veil
// during closed-book verification or Feynman blind teach-back. Lifting the veil
// via "看一眼白板（将记入辅助）" fires [onPeekLogged] ONCE irreversibly and pins
// the honest "已看白板 · 本题记为带提示过" status badge even after re-covering.

import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../../board/edu_board_ink.dart';
import '../../feel/feel.dart';
import '../theme/app_icons.dart';
import 'edu_board_hero_tile.dart';

/// Reusable opaque/frosted shield covering a whiteboard derivation during
/// closed-book checks or blind teach-back.
class EduBoardCurtain extends StatefulWidget {
  const EduBoardCurtain({
    super.key,
    required this.child,
    this.covered = true,
    this.initiallyPeeked = false,
    this.surface = EduBoardSurface.whiteboard,
    this.minCoveredHeight = 148.0,
    this.title = '闭卷作答中 · 白板推导已遮盖',
    this.subtitle = '请先独立回忆关键步骤；若确实卡壳可查看白板，系统会诚实记入辅助。',
    this.peekButtonLabel = '看一眼白板（将记入辅助）',
    this.peekAgainButtonLabel = '再次查看白板（已记入辅助）',
    this.reCoverButtonLabel = '重新盖住白板',
    this.peekedBadgeLabel = '已看白板 · 本题记为带提示过',
    this.secondaryActionLabel,
    this.secondaryActionKey,
    this.onSecondaryAction,
    this.beforePeek,
    this.onPeekLogged,
    this.onCoverageChanged,
  });

  final Widget child;

  /// Defaults to `true` so closed-book checks start honestly covered.
  final bool covered;

  /// When `true`, the irreversible peek badge is active from mount and lifting
  /// the curtain will not fire [onPeekLogged] a second time.
  final bool initiallyPeeked;

  final EduBoardSurface surface;

  /// Minimum height enforced while covered so the veil never clips controls.
  final double minCoveredHeight;

  final String title;
  final String subtitle;
  final String peekButtonLabel;
  final String peekAgainButtonLabel;
  final String reCoverButtonLabel;
  final String peekedBadgeLabel;

  /// Optional primary CTA rendered on the covered shield (for example, resuming
  /// a skipped closed-book gate without lifting the curtain).
  final String? secondaryActionLabel;
  final Key? secondaryActionKey;
  final VoidCallback? onSecondaryAction;

  /// Check permission on every lift, including after re-covering.
  final Future<bool> Function()? beforePeek;

  /// Fired strictly ONCE when the student first lifts the curtain to peek.
  final VoidCallback? onPeekLogged;

  /// Optional observer invoked whenever the curtain switches covered/uncovered.
  final ValueChanged<bool>? onCoverageChanged;

  @override
  State<EduBoardCurtain> createState() => _EduBoardCurtainState();
}

class _EduBoardCurtainState extends State<EduBoardCurtain> {
  late bool _isCovered;
  late bool _peekLogged;
  int _peekGen = 0;
  bool _pending = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _isCovered = widget.covered;
    _peekLogged = widget.initiallyPeeked;
  }

  @override
  void didUpdateWidget(covariant EduBoardCurtain oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initiallyPeeked && !_peekLogged) {
      _peekLogged = true;
    }
    if (widget.covered != oldWidget.covered) {
      _peekGen++;
      _isCovered = widget.covered;
      _pending = false;
      _failed = false;
    }
  }

  Future<void> _handlePeekTap() async {
    if (!_isCovered || _pending) return;
    Feel.tick();
    final authorize = widget.beforePeek;
    if (authorize != null) {
      final gen = ++_peekGen;
      setState(() {
        _pending = true;
        _failed = false;
      });
      bool allowed;
      try {
        allowed = await authorize();
      } on Object {
        allowed = false;
      }
      if (!mounted || gen != _peekGen) return;
      setState(() {
        _pending = false;
        _failed = !allowed;
      });
      if (!allowed || !_isCovered) return;
    }
    final shouldLog = !_peekLogged;
    setState(() {
      _isCovered = false;
      _peekLogged = true;
    });
    if (shouldLog) {
      widget.onPeekLogged?.call();
    }
    widget.onCoverageChanged?.call(false);
  }

  void _handleReCoverTap() {
    if (_isCovered) return;
    Feel.tick();
    setState(() {
      _peekGen++;
      _isCovered = true;
      _pending = false;
      _failed = false;
    });
    widget.onCoverageChanged?.call(true);
  }

  @override
  Widget build(BuildContext context) {
    final palette = EduBoardTilePalette.of(widget.surface);
    final warnBg = palette.isDark ? const Color(0xFF342B18) : const Color(0xFFFDF6E7);
    final warnBorder = palette.isDark ? const Color(0xFF6B572D) : const Color(0xFFE7CE9C);
    final warnFg = palette.isDark ? const Color(0xFFF3CE7B) : const Color(0xFF945E0F);

    return LayoutBuilder(
      builder: (context, constraints) {
        final showUncoveredBar = !_isCovered && _peekLogged;
        final bounded = constraints.hasBoundedHeight;
        final stack = _buildCurtainedStack(context, palette, warnBg, warnBorder, warnFg, bounded: bounded);

        if (bounded) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showUncoveredBar) _buildUncoveredBar(context, palette, warnBg, warnBorder, warnFg),
              Expanded(child: stack),
            ],
          );
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showUncoveredBar) _buildUncoveredBar(context, palette, warnBg, warnBorder, warnFg),
            stack,
          ],
        );
      },
    );
  }

  Widget _buildUncoveredBar(
    BuildContext context,
    EduBoardTilePalette palette,
    Color warnBg,
    Color warnBorder,
    Color warnFg,
  ) {
    final textTheme = Theme.of(context).textTheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: warnBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: warnBorder),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _PeekedBadge(
            key: const ValueKey('edu-board-curtain-peeked-badge'),
            label: widget.peekedBadgeLabel,
            fg: warnFg,
          ),
          if (widget.covered)
            OutlinedButton.icon(
              key: const ValueKey('edu-board-curtain-recover-btn'),
              onPressed: _handleReCoverTap,
              style: OutlinedButton.styleFrom(
                foregroundColor: palette.inkPrimary,
                backgroundColor: palette.stageBg,
                side: BorderSide(color: palette.secondaryBtnBorder),
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(0, 30),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                textStyle: textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w600),
              ),
              icon: Icon(AppIcons.hideSecret, size: 13, color: palette.inkSecondary),
              label: Text(widget.reCoverButtonLabel),
            ),
        ],
      ),
    );
  }

  Widget _buildCurtainedStack(
    BuildContext context,
    EduBoardTilePalette palette,
    Color warnBg,
    Color warnBorder,
    Color warnFg, {
    required bool bounded,
  }) {
    final textTheme = Theme.of(context).textTheme;
    final shieldContent = Semantics(
      container: true,
      label: widget.title,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: Container(
          key: const ValueKey('edu-board-curtain-shield'),
          decoration: BoxDecoration(
            color: palette.boardBg.withValues(alpha: 0.96),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: _peekLogged ? warnBorder : palette.frameBorder,
              width: 1.1,
            ),
          ),
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: _peekLogged ? warnBg : palette.accentSoft,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: _peekLogged
                            ? warnBorder
                            : palette.accent.withValues(alpha: palette.isDark ? 0.35 : 0.25),
                      ),
                    ),
                    child: Icon(
                      _peekLogged ? AppIcons.warning : AppIcons.hideSecret,
                      size: 17,
                      color: _peekLogged ? warnFg : palette.accent,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    widget.title,
                    textAlign: TextAlign.center,
                    style: textTheme.titleSmall?.copyWith(
                      color: palette.inkPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    widget.subtitle,
                    textAlign: TextAlign.center,
                    style: textTheme.bodySmall?.copyWith(
                      color: palette.inkSecondary,
                      height: 1.4,
                    ),
                  ),
                  if (_peekLogged) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: warnBg,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: warnBorder),
                      ),
                      child: _PeekedBadge(
                        key: const ValueKey('edu-board-curtain-peeked-badge'),
                        label: widget.peekedBadgeLabel,
                        fg: warnFg,
                      ),
                    ),
                  ],
                  if (widget.onSecondaryAction != null && widget.secondaryActionLabel != null) ...[
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      key: widget.secondaryActionKey,
                      onPressed: _pending ? null : widget.onSecondaryAction,
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.accent,
                        foregroundColor: palette.onAccent,
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        textStyle: textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      icon: const Icon(AppIcons.lock, size: 14),
                      label: Text(widget.secondaryActionLabel!),
                    ),
                  ],
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    key: const ValueKey('edu-board-curtain-peek-btn'),
                    onPressed: _pending ? null : _handlePeekTap,
                    style: OutlinedButton.styleFrom(
                      backgroundColor: _peekLogged ? warnBg : palette.secondaryBtnBg,
                      foregroundColor: _peekLogged ? warnFg : palette.inkPrimary,
                      side: BorderSide(color: _peekLogged ? warnBorder : palette.secondaryBtnBorder),
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      textStyle: textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    icon: Icon(
                      AppIcons.showSecret,
                      size: 14,
                      color: _peekLogged ? warnFg : palette.inkSecondary,
                    ),
                    label: Text(
                      _pending
                          ? '正在记录辅助…'
                          : _peekLogged
                          ? widget.peekAgainButtonLabel
                          : widget.peekButtonLabel,
                    ),
                  ),
                  if (_failed) Text('辅助记录未保存，请重试。', style: textTheme.bodySmall?.copyWith(color: warnFg)),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    final hiddenBoard = Offstage(
      offstage: _isCovered,
      child: ExcludeSemantics(
        excluding: _isCovered,
        child: IgnorePointer(
          ignoring: _isCovered,
          child: widget.child,
        ),
      ),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Stack(
        fit: bounded ? StackFit.expand : StackFit.passthrough,
        children: [
          hiddenBoard,
          if (_isCovered)
            if (bounded)
              Positioned.fill(child: shieldContent)
            else
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: widget.minCoveredHeight),
                child: shieldContent,
              ),
        ],
      ),
    );
  }
}

class _PeekedBadge extends StatelessWidget {
  const _PeekedBadge({super.key, required this.label, required this.fg});

  final String label;
  final Color fg;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(AppIcons.warning, size: 13, color: fg),
      const SizedBox(width: 5),
      Flexible(
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: fg,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ],
  );
}
