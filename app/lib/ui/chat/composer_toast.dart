// A confirmation for something just put into the composer, floating clear of
// it instead of covering it, plus a compact top-right corner popup styled in
// the active environment's surface palette for composer-inserted notices.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../common/brief_notice.dart';
import '../shell/adaptive/adaptive_layout.dart' show WindowClass;
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// Room between the toast and the top of the composer (keyboard up).
const composerToastGap = 8.0;

/// How long a toast with an action stays: the SnackBar default, long enough
/// to reach the action. It still goes on its own (`persist: false`).
const composerToastActionDuration = Duration(seconds: 4);

/// Key identifying the compact top-right composer confirmation popup.
const composerCornerNoticeKey = ValueKey('composer-corner-notice');

/// How long the top-right corner confirmation stays visible before dismissing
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

final _activeCornerNotices = <OverlayState, ComposerCornerNoticeHandle>{};

/// Dismisses any currently visible top-right composer corner notice
/// (scoped to [overlay] when given, or across all overlays otherwise).
void dismissComposerCornerToast([OverlayState? overlay]) {
  if (overlay != null) {
    _activeCornerNotices[overlay]?.dismiss();
    return;
  }
  for (final handle in _activeCornerNotices.values.toList()) {
    handle.dismiss();
  }
}

/// Shows [message] as a compact top-right corner popup tinted to match the
/// active environment ([theme] or `Theme.of(context)`), rather than a
/// full-width bottom SnackBar banner.
///
/// Replaces any previously visible corner notice in the same [Overlay],
/// anchors horizontally via [rightOffset] / [maxWidth] (or the overlay's right
/// safe-area inset when omitted), repositions to [typingTopOffset] when a
/// compact-height landscape phone raises the soft keyboard, dismisses on tap or
/// a [dismissOn] event, and expires after [composerCornerNoticeDuration].
ComposerCornerNoticeHandle? showComposerCornerToast(
  BuildContext context,
  String message, {
  double? topOffset,
  double? typingTopOffset,
  double? rightOffset,
  double? maxWidth,
  ThemeData? theme,
  Stream<void>? dismissOn,
}) {
  final overlay = Overlay.maybeOf(context);
  if (overlay == null) return null;

  dismissComposerCornerToast(overlay);

  final effectiveTheme = theme ?? Theme.of(context);
  final callerPadding = MediaQuery.maybePaddingOf(context);
  final padTop = callerPadding?.top ?? 0.0;
  final callerPadRight = callerPadding?.right ?? 0.0;
  final resolvedTop = math.max(padTop + 10.0, topOffset ?? (padTop + 12.0));
  final resolvedDuration = composerCornerNoticeDuration(message);

  late final OverlayEntry entry;
  late final Timer timer;
  StreamSubscription<void>? dismissal;
  late final ComposerCornerNoticeHandle handle;

  handle = ComposerCornerNoticeHandle._(() {
    timer.cancel();
    unawaited(dismissal?.cancel());
    dismissal = null;
    if (identical(_activeCornerNotices[overlay], handle)) {
      _activeCornerNotices.remove(overlay);
    }
    // The overlay owns the entry immediately, even before its first build.
    entry
      ..remove()
      ..dispose();
  });

  entry = OverlayEntry(
    builder: (overlayContext) {
      final overlaySize = MediaQuery.maybeSizeOf(overlayContext);
      final overlayPadding = MediaQuery.maybePaddingOf(overlayContext);
      final screenWidth = overlaySize?.width ?? 390.0;
      final resolvedRight = rightOffset ?? (math.max(callerPadRight, overlayPadding?.right ?? 0.0) + 16.0);
      final overlayPadTop = math.max(padTop, overlayPadding?.top ?? 0.0);
      // On compact-height landscape phones, the header steps aside once the
      // keyboard rises; only subscribe to viewInsets in that compact-height
      // case so portrait phones and desktops skip per-frame keyboard rebuilds.
      final compactTyping =
          typingTopOffset != null &&
          overlaySize != null &&
          overlaySize.height < WindowClass.compactHeight &&
          (MediaQuery.maybeViewInsetsOf(overlayContext)?.bottom ?? 0.0) > 0;
      final resolvedEntryTop = compactTyping ? math.max(overlayPadTop + 10.0, typingTopOffset) : resolvedTop;
      final availableWidth = math.max(0.0, screenWidth - resolvedRight - 16.0);
      final maxPopupWidth = maxWidth ?? math.max(140.0, math.min(280.0, availableWidth));
      return Positioned(
        top: resolvedEntryTop,
        right: resolvedRight,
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
  _activeCornerNotices[overlay] = handle;
  if (dismissOn != null) {
    final sub = dismissOn.listen(
      (_) => handle.dismiss(),
      onError: (_, _) => handle.dismiss(),
      cancelOnError: true,
    );
    if (handle._dismissed) {
      unawaited(sub.cancel());
    } else {
      dismissal = sub;
    }
  }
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
  static final _slideTween = Tween<Offset>(begin: const Offset(0, -0.18), end: Offset.zero);

  AnimationController? _anim;
  CurvedAnimation? _curved;
  Animation<Offset>? _slide;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_anim != null) return;
    final duration = AppMotion.of(context, AppMotion.quick);
    if (duration == Duration.zero) return;
    final anim = AnimationController(vsync: this, duration: duration);
    final curved = CurvedAnimation(parent: anim, curve: AppMotion.enter);
    _anim = anim;
    _curved = curved;
    _slide = _slideTween.animate(curved);
    anim.forward();
  }

  @override
  void dispose() {
    _curved?.dispose();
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
                color: theme.colorScheme.shadow.withValues(alpha: dark ? 0.32 : 0.10),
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

    final curved = _curved;
    final slide = _slide;
    if (curved == null || slide == null) return card;
    return RepaintBoundary(
      child: FadeTransition(
        opacity: curved,
        child: SlideTransition(position: slide, child: card),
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
