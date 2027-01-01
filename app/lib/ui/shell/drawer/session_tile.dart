// The drawer's conversation row and section label.

import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart' show ImageAttachment;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../edu/edu_session_record.dart';
import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../state/attachments.dart' show sessionImageProvider, sessionThumbnail;
import '../../../state/session_attention_state.dart';
import '../../common/pressable.dart';
import '../../common/status_dot.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../sessions_drawer.dart' show sessionSelectionColor;

/// Optional rich EDU preview data rendered inside [SessionTile] when
/// [eduEditionProvider] is active and the session carries uploaded files,
/// uploaded images (thumbnail + first-xx-chars excerpt), a linked whiteboard
/// explanation, or a clear session description.
@immutable
class EduSessionTilePreview {
  const EduSessionTilePreview({
    required this.sessionId,
    this.description,
    this.files = const [],
    this.image,
    this.imageCount = 0,
    this.memoryThumbBytes,
    this.board,
  });

  factory EduSessionTilePreview.fromRecord({
    required String sessionId,
    required EduSessionRecord record,
    Uint8List? memoryThumbBytes,
  }) => EduSessionTilePreview(
    sessionId: sessionId,
    description: record.description,
    files: record.files,
    image: record.image,
    imageCount: record.imageCount,
    memoryThumbBytes: memoryThumbBytes,
    board: record.board,
  );

  final String sessionId;
  final String? description;
  final List<EduSessionFileBadge> files;
  final EduSessionImagePreview? image;
  final int imageCount;
  final Uint8List? memoryThumbBytes;
  final EduSessionBoardBadge? board;

  bool get hasAnyContent =>
      files.isNotEmpty ||
      image != null ||
      board != null ||
      (description != null && description!.trim().isNotEmpty);
}

/// One conversation row: 44 high (expanding cleanly when [eduPreview] carries
/// rich EDU metadata), the highlight on the 10 line, the title on the 20 line
/// (plus [indent] inside a folder). At the end, one marker at most: what it
/// waits for (待确认 / 待回答), a breathing dot while it works, or a quiet dot
/// when it moved on since it was last seen. In multi-select a check slides in
/// before the title.
class SessionTile extends StatelessWidget {
  const SessionTile({
    super.key,
    required this.title,
    required this.running,
    required this.current,
    required this.onTap,
    required this.onLongPress,
    this.pending,
    this.unread = false,
    this.pinned = false,
    this.indent = 0,
    this.selecting = false,
    this.selected = false,
    this.eduPreview,
  });

  final String title;
  final bool running;

  /// The open conversation (soft fill; ignored while selecting).
  final bool current;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final PendingKind? pending;
  final bool unread;

  /// Shown as a small pin (inside folders; elsewhere 置顶 says it).
  final bool pinned;

  /// Content inset from the 20 line (folder members: [folderIndent]).
  final double indent;
  final bool selecting;
  final bool selected;

  /// Optional rich EDU preview (file badge, image thumbnail + excerpt,
  /// whiteboard badge, and clear session description). Null preserves the
  /// exact 44dp single-line row geometry.
  final EduSessionTilePreview? eduPreview;

  static const height = 44.0;

  /// A folder's glyph (20) plus its gap (10): members' titles line up with
  /// the folder's name.
  static const folderIndent = 30.0;

  /// Width of the check slot while selecting (a 20 circle and a 10 gap).
  static const checkSlot = 30.0;

  /// Size of the quiet markers at the end of the row.
  static const dot = 7.0;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final shape = Squircle.border(AppShape.md);
    final highlighted = selecting ? selected : current;
    final preview = eduPreview != null && eduPreview!.hasAnyContent ? eduPreview : null;
    final Widget? marker = switch ((pending, running, unread)) {
      (final PendingKind kind, _, _) => Text(
        kind.label,
        key: const ValueKey('pending'),
        style: theme.textTheme.labelMedium?.copyWith(color: colors.warning, fontWeight: FontWeight.w500),
      ),
      (_, true, _) => const StatusDot(key: ValueKey('running'), tone: StatusTone.busy, size: dot),
      (_, _, true) => _UnreadDot(key: const ValueKey('unread'), color: scheme.onSurfaceVariant),
      _ => null,
    };
    final label = [
      title,
      if (preview != null) ...[
        for (final f in preview.files.take(2)) '${f.badgeLabel} ${f.name}',
        if (preview.image?.excerpt case final excerpt? when excerpt.isNotEmpty) '图片：$excerpt',
        if (preview.board case final b?) '白板 ${b.stepCount}步 ${b.title}',
        if (preview.description case final desc? when desc.isNotEmpty) desc,
      ],
      ?pending?.label,
      if (pending == null && running) l10n.shellCurrentlyRunning,
      if (pending == null && !running && unread) l10n.shellUnread,
      if (pinned) l10n.shellPinned,
    ].join(l10n.shellSemanticsSeparator);
    // Touch and screen reader alike. Felt here: InkWell's own feedback is off for the long press.
    final tap = feelTap(onTap);
    final press = feelPress(onLongPress);
    final titleWidget = AnimatedDefaultTextStyle(
      duration: AppMotion.of(context, AppMotion.quick),
      curve: AppMotion.std,
      style: theme.textTheme.bodyLarge!.copyWith(
        fontSize: preview == null ? 15 : 14.5,
        height: preview == null ? 1.4 : 1.3,
        color: scheme.onSurface,
        fontWeight: current && !selecting ? FontWeight.w600 : FontWeight.w400,
      ),
      child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
    final trailingMarkers = <Widget>[
      if (pinned) ...[
        const SizedBox(width: 8),
        Icon(AppIcons.pinActive, size: 14, color: colors.textTertiary),
      ],
      AnimatedSwitcher(
        duration: AppMotion.of(context, AppMotion.quick),
        layoutBuilder: (current, previous) =>
            Stack(alignment: Alignment.centerRight, children: [...previous, ?current]),
        child: marker == null
            ? const SizedBox.shrink(key: ValueKey('none'))
            : Padding(key: marker.key, padding: const EdgeInsets.only(left: 10), child: marker),
      ),
    ];

    return Semantics(
      selected: highlighted,
      checked: selecting ? selected : null,
      label: label,
      button: true,
      onTap: tap,
      onLongPress: press,
      excludeSemantics: true,
      child: Pressable(
        scale: 0.985,
        behavior: HitTestBehavior.translucent,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: tap,
            onLongPress: press,
            // The long press is felt above; InkWell's own would buzz a second time.
            enableFeedback: press == null,
            customBorder: shape,
            // Ink (not a container's decoration), so the splash draws over the
            // fill; the fill fades in and out.
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: highlighted ? 1 : 0),
              duration: AppMotion.of(context, AppMotion.quick),
              curve: AppMotion.std,
              builder: (context, t, child) {
                final fill = sessionSelectionColor(context);
                return Ink(
                  decoration: ShapeDecoration(
                    color: fill.withValues(alpha: fill.a * t),
                    shape: shape,
                  ),
                  height: preview == null ? height : null,
                  padding: preview == null
                      ? EdgeInsets.only(left: 10 + indent, right: 10)
                      : EdgeInsets.fromLTRB(10 + indent, 7, 10, 7),
                  child: preview == null
                      ? child
                      : ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: height - 14),
                          child: child,
                        ),
                );
              },
              child: preview == null
                  ? Row(
                      children: [
                        _CheckSlot(selecting: selecting, selected: selected),
                        Expanded(child: titleWidget),
                        ...trailingMarkers,
                      ],
                    )
                  : _EduRichSessionRowBody(
                      selecting: selecting,
                      selected: selected,
                      titleWidget: titleWidget,
                      trailingMarkers: trailingMarkers,
                      preview: preview,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Rich EDU conversation row layout: optional uploaded image thumbnail on left,
/// clean title, file attachment badge + filename / image first-xx-chars excerpt,
/// linked whiteboard pill, and clear 1-line session description.
class _EduRichSessionRowBody extends StatelessWidget {
  const _EduRichSessionRowBody({
    required this.selecting,
    required this.selected,
    required this.titleWidget,
    required this.trailingMarkers,
    required this.preview,
  });

  final bool selecting;
  final bool selected;
  final Widget titleWidget;
  final List<Widget> trailingMarkers;
  final EduSessionTilePreview preview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final image = preview.image;
    final primaryFile = preview.files.isEmpty ? null : preview.files.first;
    final extraFiles = preview.files.length > 1 ? preview.files.length - 1 : 0;
    final board = preview.board;
    final imageExcerpt = image?.excerpt?.trim();
    final hasImageExcerpt = imageExcerpt != null && imageExcerpt.isNotEmpty;
    final desc = preview.description?.trim();
    final showDescription =
        desc != null && desc.isNotEmpty && (!hasImageExcerpt || desc != imageExcerpt);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: _CheckSlot(selecting: selecting, selected: selected),
        ),
        if (image != null) ...[
          Padding(
            padding: const EdgeInsets.only(top: 1, right: 9),
            child: _SessionImageThumb(
              key: ValueKey('session-thumb-${preview.sessionId}'),
              sessionId: preview.sessionId,
              image: image,
              imageCount: preview.imageCount,
              memoryBytes: preview.memoryThumbBytes,
            ),
          ),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(child: titleWidget),
                  ...trailingMarkers,
                ],
              ),
              if (primaryFile != null) ...[
                const SizedBox(height: 3.5),
                _SessionFileBadgeLine(
                  key: ValueKey('session-file-badge-${preview.sessionId}'),
                  file: primaryFile,
                  extraCount: extraFiles,
                  board: board,
                ),
              ] else if (hasImageExcerpt) ...[
                const SizedBox(height: 3),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 4.5, vertical: 1),
                      decoration: ShapeDecoration(
                        color: colors.identity[2].withValues(alpha: dark ? 0.28 : 0.85),
                        shape: Squircle.border(5),
                      ),
                      child: Text(
                        '图',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 9.5,
                          height: 1.15,
                          fontWeight: FontWeight.w700,
                          color: colors.onIdentity[2],
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        imageExcerpt,
                        key: ValueKey('session-image-excerpt-${preview.sessionId}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 12,
                          height: 1.25,
                          color: scheme.onSurfaceVariant,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    if (board != null) ...[
                      const SizedBox(width: 5),
                      _CompactBoardPill(sessionId: preview.sessionId, board: board),
                    ],
                  ],
                ),
              ] else if (board != null) ...[
                const SizedBox(height: 3),
                Row(
                  children: [
                    _CompactBoardPill(sessionId: preview.sessionId, board: board),
                    if (showDescription) ...[
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          desc,
                          key: ValueKey('session-desc-${preview.sessionId}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 11.5,
                            height: 1.25,
                            color: colors.textTertiary,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
              if (showDescription && (primaryFile != null || hasImageExcerpt || board == null)) ...[
                const SizedBox(height: 2.5),
                Text(
                  desc,
                  key: ValueKey('session-desc-${preview.sessionId}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 11.5,
                    height: 1.25,
                    color: colors.textTertiary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _SessionFileBadgeLine extends StatelessWidget {
  const _SessionFileBadgeLine({
    super.key,
    required this.file,
    required this.extraCount,
    this.board,
  });

  final EduSessionFileBadge file;
  final int extraCount;
  final EduSessionBoardBadge? board;

  static (IconData, int) _styleFor(EduSessionAttachmentKind kind) => switch (kind) {
    EduSessionAttachmentKind.pdf => (AppIcons.pdf, 1),
    EduSessionAttachmentKind.doc => (AppIcons.document, 0),
    EduSessionAttachmentKind.slides => (AppIcons.slides, 2),
    EduSessionAttachmentKind.sheet => (AppIcons.spreadsheet, 3),
    EduSessionAttachmentKind.code => (AppIcons.code, 3),
    EduSessionAttachmentKind.archive => (AppIcons.zip, 5),
    EduSessionAttachmentKind.audio => (AppIcons.audio, 4),
    EduSessionAttachmentKind.video => (AppIcons.video, 4),
    EduSessionAttachmentKind.image => (AppIcons.image, 2),
    EduSessionAttachmentKind.file => (AppIcons.file, 5),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    final (icon, tintIdx) = _styleFor(file.kind);
    final badgeBg = colors.identity[tintIdx % colors.identity.length];
    final badgeFg = colors.onIdentity[tintIdx % colors.onIdentity.length];

    return Row(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
          decoration: ShapeDecoration(
            color: dark ? badgeBg.withValues(alpha: 0.85) : badgeBg,
            shape: Squircle.border(6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 11, color: badgeFg),
              const SizedBox(width: 3),
              Text(
                file.badgeLabel,
                maxLines: 1,
                softWrap: false,
                style: AppType.tabular(
                  theme.textTheme.labelSmall!.copyWith(
                    fontSize: 9.5,
                    height: 1.1,
                    fontWeight: FontWeight.w700,
                    color: badgeFg,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 5),
        Expanded(
          child: Text(
            file.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 12,
              height: 1.25,
              color: scheme.onSurfaceVariant,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        if (extraCount > 0) ...[
          const SizedBox(width: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 4.5, vertical: 1),
            decoration: ShapeDecoration(
              color: dark ? Colors.white.withValues(alpha: 0.10) : scheme.onSurface.withValues(alpha: 0.07),
              shape: const StadiumBorder(),
            ),
            child: Text(
              '+$extraCount',
              maxLines: 1,
              softWrap: false,
              style: AppType.tabular(
                theme.textTheme.labelSmall!.copyWith(
                  fontSize: 10,
                  height: 1.1,
                  color: colors.textTertiary,
                ),
              ),
            ),
          ),
        ],
        if (board != null) ...[
          const SizedBox(width: 5),
          _CompactBoardPill(sessionId: '', board: board!),
        ],
      ],
    );
  }
}

class _CompactBoardPill extends StatelessWidget {
  const _CompactBoardPill({required this.sessionId, required this.board});

  final String sessionId;
  final EduSessionBoardBadge board;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final text = board.stepCount > 0 ? '白板 ${board.stepCount}步' : '白板';
    return Container(
      key: sessionId.isEmpty ? null : ValueKey('session-board-badge-$sessionId'),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: ShapeDecoration(
        color: scheme.primary.withValues(alpha: dark ? 0.22 : 0.12),
        shape: const StadiumBorder(),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(AppIcons.write, size: 10, color: scheme.primary),
          const SizedBox(width: 2.5),
          Text(
            text,
            maxLines: 1,
            softWrap: false,
            style: AppType.tabular(
              theme.textTheme.labelSmall!.copyWith(
                fontSize: 10,
                height: 1.15,
                fontWeight: FontWeight.w600,
                color: scheme.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SessionImageThumb extends ConsumerWidget {
  const _SessionImageThumb({
    super.key,
    required this.sessionId,
    required this.image,
    required this.imageCount,
    this.memoryBytes,
  });

  final String sessionId;
  final EduSessionImagePreview image;
  final int imageCount;
  final Uint8List? memoryBytes;

  static const _size = 38.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final colors = DshColors.of(context);
    final dark = themeDark(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodeW = (_size * dpr).round().clamp(38, 192);

    Widget content;
    if (memoryBytes != null && memoryBytes!.isNotEmpty) {
      content = Image(
        image: ResizeImage(MemoryImage(memoryBytes!), width: decodeW, policy: ResizeImagePolicy.fit),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _placeholder(colors),
      );
    } else if (image.thumbnailPath case final path? when path.isNotEmpty && File(path).existsSync()) {
      content = Image(
        image: ResizeImage(FileImage(File(path)), width: decodeW, policy: ResizeImagePolicy.fit),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _placeholder(colors),
      );
    } else if (image.toImageAttachment() case final ImageAttachment att?) {
      final bytesAsync = ref.watch(sessionImageProvider((sessionId, att)));
      content = switch (bytesAsync) {
        AsyncData(value: final bytes) when bytes.isNotEmpty => Image(
          image: ResizeImage(sessionThumbnail(bytes, decodeW), width: decodeW, policy: ResizeImagePolicy.fit),
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => _placeholder(colors),
        ),
        _ => _placeholder(colors),
      };
    } else {
      content = _placeholder(colors);
    }

    return SizedBox.square(
      dimension: _size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: ShapeDecoration(
              color: dark ? Colors.white.withValues(alpha: 0.08) : scheme.onSurface.withValues(alpha: 0.06),
              shape: Squircle.border(
                8,
                side: BorderSide(
                  color: scheme.onSurface.withValues(alpha: dark ? 0.14 : 0.10),
                  width: 0.5,
                ),
              ),
            ),
            child: Squircle.clip(radius: 8, child: content),
          ),
          if (imageCount > 1)
            Positioned(
              right: 2,
              bottom: 2,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 3.5, vertical: 0.5),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.68),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '$imageCount',
                  style: const TextStyle(
                    fontSize: 9,
                    height: 1.1,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  static bool themeDark(BuildContext context) => Theme.of(context).brightness == Brightness.dark;

  Widget _placeholder(DshColors colors) => Center(
    child: Icon(AppIcons.image, size: 17, color: colors.textTertiary),
  );
}

class _UnreadDot extends StatelessWidget {
  const _UnreadDot({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: SessionTile.dot,
    height: SessionTile.dot,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

/// The check that slides in before the title while selecting: a 20 ring,
/// filled with ink and a tick once chosen (ink, not the brand colour — the
/// drawer keeps one primary element).
class _CheckSlot extends StatelessWidget {
  const _CheckSlot({required this.selecting, required this.selected});

  final bool selecting;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: selecting ? 1 : 0),
      duration: AppMotion.of(context, AppMotion.standard),
      curve: AppMotion.std,
      builder: (context, t, child) {
        if (t == 0) return const SizedBox.shrink();
        return SizedBox(
          width: SessionTile.checkSlot * t,
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.centerLeft,
              minWidth: SessionTile.checkSlot,
              maxWidth: SessionTile.checkSlot,
              child: Opacity(opacity: t, child: child),
            ),
          ),
        );
      },
      child: Align(
        alignment: Alignment.centerLeft,
        child: AnimatedSwitcher(
          duration: AppMotion.of(context, AppMotion.quick),
          child: selected
              ? DecoratedBox(
                  key: const ValueKey('on'),
                  decoration: ShapeDecoration(color: scheme.onSurface, shape: const CircleBorder()),
                  child: SizedBox.square(
                    dimension: 20,
                    child: Icon(AppIcons.selected, size: 14, color: scheme.surface),
                  ),
                )
              : DecoratedBox(
                  key: const ValueKey('off'),
                  decoration: ShapeDecoration(
                    shape: CircleBorder(
                      side: BorderSide(color: scheme.onSurfaceVariant.withValues(alpha: 0.55), width: 1.5),
                    ),
                  ),
                  child: const SizedBox.square(dimension: 20),
                ),
        ),
      ),
    );
  }
}

/// A section label in the drawer list: small, faint, on the 20 line.
class DrawerEyebrow extends StatelessWidget {
  const DrawerEyebrow(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 16, 10, 6),
      child: Semantics(
        header: true,
        child: Text(text, style: AppType.eyebrow(color: DshColors.of(context).textTertiary)),
      ),
    );
  }
}
