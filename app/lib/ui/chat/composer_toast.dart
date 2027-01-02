// A confirmation for something just put into the composer, floating clear of
// it instead of covering it, plus a compact top-right corner popup styled in
// the active environment's surface palette for composer-inserted notices.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../common/brief_notice.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// Room between the toast and the top of the composer (keyboard up).
const composerToastGap = 8.0;

/// How long a toast with an action stays: the SnackBar default, long enough
/// to reach the action. It still goes on its own (`persist: false`).
const composerToastActionDuration = Duration(seconds: 4);

/// Key identifying the compact top-right composer confirmation popup.
const composerCornerNoticeKey = ValueKey('composer-corner-notice');

/// How long the top-right corner confirmation stays visible before fading out
/// (slightly longer than an inline bottom notice so the eye can catch it in
/// the corner).
Duration composerCornerNoticeDuration(String message) =>
    briefNoticeDuration(message) + const Duration(milliseconds: 600);

/// Shows a toast above the composer, with an optional action; see
/// [showComposerToast].
typedef ComposerToast = void Function(String message, {String? actionLabel, VoidCallback? onAction});

/// Handle returned by [showComposerCornerToast] so hosts can dismiss an active
/// top-right confirmation on disposal or route/session switches.
final class ComposerCornerNoticeHandle {
  ComposerCornerNoticeHandle._(this._dismiss);

  final VoidCallback _dismiss;
  bool _dismissed = false;

  void dismiss() {
    if (_dismissed) return;
    _dismissed = true;
    _dismiss();
  }
}

/// Resolves the surface fill, border, and foreground tones for the top-right
/// confirmation popup so it harmonizes with the active environment (light
/// studio, dark midnight, chalkboard, warm whiteboard, grid paper, or theme
/// packs) instead of rendering as an inverted white SnackBar banner.
({Color fill, Color border, Color foreground, Color accent}) composerCornerNoticePalette(ThemeData theme) {
  final scheme = theme.colorScheme;
  final surfaces = theme.extension<DshSurfaces>();
  final dark = theme.brightness == Brightness.dark;
  final baseSurface = scheme.surfaceContainerHigh;
  final fill = Color.alphaBlend(
    scheme.primary.withValues(alpha: dark ? 0.08 : 0.05),
    baseSurface,
  );
  final border =
      surfaces?.card.hairline ?? scheme.outlineVariant.withValues(alpha: dark ? 0.45 : 0.65);
  return (
    fill: fill,
    border: border,
    foreground: scheme.onSurface,
    accent: scheme.primary,
  );
}

ComposerCornerNoticeHandle? _activeCornerNotice;

/// Dismisses any currently visible top-right composer corner notice.
void dismissComposerCornerToast() {
  _activeCornerNotice?.dismiss();
}

/// Shows [message] as a compact top-right corner popup tinted to match the
/// active environment ([theme] or `Theme.of(context)`), rather than a
/// full-width bottom SnackBar banner.
///
/// Replaces any previously visible corner notice, stays clear of the composer,
/// dismisses on tap or a [dismissOn] event, and expires after [composerCornerNoticeDuration].
ComposerCornerNoticeHandle? showComposerCornerToast(
  BuildContext context,
  String message, {
  double? topOffset,
  ThemeData? theme,
  Duration? duration,
  Stream<void>? dismissOn,
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: false) ?? Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return null;

  dismissComposerCornerToast();

  final effectiveTheme = theme ?? Theme.of(context);
  final media = MediaQuery.maybeOf(context);
  final padTop = media?.padding.top ?? 0.0;
  final padRight = media?.padding.right ?? 0.0;
  final resolvedTop = math.max(padTop + 10.0, topOffset ?? (padTop + 12.0));
  final resolvedDuration = duration ?? composerCornerNoticeDuration(message);

  late final OverlayEntry entry;
  late final Timer timer;
  StreamSubscription<void>? dismissal;
  late final ComposerCornerNoticeHandle handle;

  handle = ComposerCornerNoticeHandle._(() {
    timer.cancel();
    unawaited(dismissal?.cancel());
    if (identical(_activeCornerNotice, handle)) {
      _activeCornerNotice = null;
    }
    // The overlay owns the entry immediately, even before its first build.
    entry
      ..remove()
      ..dispose();
  });

  entry = OverlayEntry(
    builder: (overlayContext) {
      final overlayMedia = MediaQuery.maybeOf(overlayContext);
      final screenWidth = overlayMedia?.size.width ?? 390.0;
      final maxPopupWidth = math.max(140.0, math.min(280.0, screenWidth - 32.0));
      return Positioned(
        top: resolvedTop,
        right: padRight + 16.0,
        child: Theme(
          data: effectiveTheme,
          child: _CornerNoticePopup(
            message: message,
            maxWidth: maxPopupWidth,
            onDismiss: handle.dismiss,
          ),
        ),
      );
    },
  );

  overlay.insert(entry);
  timer = Timer(resolvedDuration, handle.dismiss);
  _activeCornerNotice = handle;
  dismissal = dismissOn?.listen((_) => handle.dismiss());
  return handle;
}

class _CornerNoticePopup extends StatefulWidget {
  const _CornerNoticePopup({
    required this.message,
    required this.maxWidth,
    required this.onDismiss,
  });

  final String message;
  final double maxWidth;
  final VoidCallback onDismiss;

  @override
  State<_CornerNoticePopup> createState() => _CornerNoticePopupState();
}

class _CornerNoticePopupState extends State<_CornerNoticePopup> with SingleTickerProviderStateMixin {
  AnimationController? _anim;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_anim != null) return;
    final duration = AppMotion.of(context, AppMotion.quick);
    if (duration == Duration.zero) return;
    _anim = AnimationController(vsync: this, duration: duration)..forward();
  }

  @override
  void dispose() {
    _anim?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final palette = composerCornerNoticePalette(theme);
    final card = Semantics(
      liveRegion: true,
      button: true,
      label: widget.message,
      onTap: widget.onDismiss,
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: widget.maxWidth),
        child: DecoratedBox(
          decoration: ShapeDecoration(
            shape: Squircle.border(AppShape.md),
            shadows: [
              BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.32 : 0.10),
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Material(
            key: composerCornerNoticeKey,
            color: palette.fill,
            shape: AppShape.outlined(palette.border, radius: AppShape.md, width: 0.9),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.onDismiss,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(AppIcons.done, size: 15, color: palette.accent),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        widget.message,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: palette.foreground,
                          fontWeight: FontWeight.w500,
                          fontSize: 13,
                          height: 1.25,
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

    final anim = _anim;
    if (anim == null) return card;
    final curved = CurvedAnimation(parent: anim, curve: AppMotion.std);
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(begin: const Offset(0, -0.18), end: Offset.zero).animate(curved),
        child: card,
      ),
    );
  }
}

/// Shows [message] briefly ([briefNoticeDuration]) just above the composer,
/// so the text that was just inserted stays in view.
///
/// [composerHeight] is the composer slot measured from the bottom of the chat
/// page; under its content sits at least [safeMinimum], more over a gesture
/// bar. A floating SnackBar stands on the larger of the gesture bar and the
/// keyboard. The composer was just focused, so the lift is measured for the
/// keyboard that is coming up (the gesture-bar inset is gone then): [gap]
/// with it up, a little more for the moment before.
///
/// With an action ([actionLabel] / [onAction], 「返回原对话」) it stays
/// [composerToastActionDuration], then goes like any other.
void showComposerToast(
  BuildContext context,
  String message, {
  required double composerHeight,
  double safeMinimum = 8,
  double gap = composerToastGap,
  String? actionLabel,
  VoidCallback? onAction,
}) {
  final bottom = MediaQuery.paddingOf(context).bottom;
  final content = composerHeight - math.max(bottom, safeMinimum);
  final margin = EdgeInsets.fromLTRB(16, 0, 16, math.max(0.0, content) + safeMinimum + gap);
  ScaffoldMessenger.maybeOf(context)
    ?..removeCurrentSnackBar()
    ..showSnackBar(
      actionLabel == null
          ? briefNoticeBar(message, margin: margin)
          : SnackBar(
              content: Text(message),
              duration: composerToastActionDuration,
              persist: false,
              action: SnackBarAction(label: actionLabel, onPressed: onAction ?? () {}),
              margin: margin,
            ),
    );
}
