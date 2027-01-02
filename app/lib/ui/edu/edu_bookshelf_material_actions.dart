// Material action controls, confirmation dialog, multi-select bars, and
// reliable delete + surgical undo coordinator for the DSH-EDU bookshelf.
// Kept separate from edu_bookshelf_drawer.dart to avoid bloating the drawer.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../edu/edu_bookshelf_model.dart';
import '../../edu/edu_bookshelf_store.dart';
import '../../feel/feel.dart';
import '../common/app_dialog.dart';
import '../common/app_sheet.dart';
import '../common/pressable.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// Menu actions available on a bookshelf material entry.
enum EduMaterialAction { viewSource, multiSelect, delete }

/// Clear boundary copy shown on confirmation dialogs and batch-delete chrome.
const kEduMaterialDeleteBoundaryNote = '仅从书架移除，不删除原文件与学习记录。';

/// Shows an anchored popup context menu for a bookshelf material (desktop
/// right-click or `⋯` button tap).
Future<EduMaterialAction?> showEduMaterialContextMenu(
  BuildContext context, {
  Offset? globalPosition,
  BuildContext? anchorContext,
  bool canView = true,
  bool canMultiSelect = true,
  bool canDelete = true,
}) async {
  final overlay = Navigator.of(context).overlay?.context.findRenderObject() as RenderBox?;
  if (overlay == null || !overlay.hasSize) return null;

  final RelativeRect position;
  if (globalPosition != null) {
    final local = overlay.globalToLocal(globalPosition);
    position = RelativeRect.fromRect(
      Rect.fromLTWH(local.dx, local.dy, 0, 0),
      Offset.zero & overlay.size,
    );
  } else if (anchorContext != null) {
    final box = anchorContext.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
    final bottomRight = box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay);
    position = RelativeRect.fromRect(
      Rect.fromPoints(topLeft, bottomRight),
      Offset.zero & overlay.size,
    );
  } else {
    return null;
  }

  final errorColor = Theme.of(context).colorScheme.error;
  final items = <PopupMenuEntry<EduMaterialAction>>[
    if (canView)
      const PopupMenuItem<EduMaterialAction>(
        key: ValueKey('edu-material-action-view'),
        value: EduMaterialAction.viewSource,
        height: 40,
        child: _MaterialMenuRow(icon: AppIcons.preview, label: '查看原页'),
      ),
    if (canMultiSelect)
      const PopupMenuItem<EduMaterialAction>(
        key: ValueKey('edu-material-action-select'),
        value: EduMaterialAction.multiSelect,
        height: 40,
        child: _MaterialMenuRow(icon: AppIcons.multiSelect, label: '多选管理'),
      ),
    if (canDelete) ...[
      if (canView || canMultiSelect) const PopupMenuDivider(height: 6),
      PopupMenuItem<EduMaterialAction>(
        key: const ValueKey('edu-material-action-delete'),
        value: EduMaterialAction.delete,
        height: 40,
        child: _MaterialMenuRow(icon: AppIcons.delete, label: '删除资料', color: errorColor),
      ),
    ],
  ];
  if (items.isEmpty) return null;

  return showMenu<EduMaterialAction>(
    context: context,
    position: position,
    items: items,
  );
}

/// Shows a bottom sheet (mobile) / centered sheet (desktop) on long-press of
/// a bookshelf material entry.
Future<EduMaterialAction?> showEduMaterialActionSheet(
  BuildContext context, {
  required String fileName,
  bool canView = true,
  bool canMultiSelect = true,
  bool canDelete = true,
}) {
  final errorColor = Theme.of(context).colorScheme.error;
  return showAppSheet<EduMaterialAction>(
    context,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SheetHeader(fileName),
          SheetGroup(
            children: [
              if (canView)
                ListTile(
                  key: const ValueKey('edu-material-action-view'),
                  leading: const Icon(AppIcons.preview),
                  title: const Text('查看原页'),
                  onTap: () => Navigator.pop(sheet, EduMaterialAction.viewSource),
                ),
              if (canMultiSelect)
                ListTile(
                  key: const ValueKey('edu-material-action-select'),
                  leading: const Icon(AppIcons.multiSelect),
                  title: const Text('多选管理'),
                  onTap: () => Navigator.pop(sheet, EduMaterialAction.multiSelect),
                ),
              if (canDelete)
                ListTile(
                  key: const ValueKey('edu-material-action-delete'),
                  leading: Icon(AppIcons.delete, color: errorColor),
                  title: Text('删除资料', style: TextStyle(color: errorColor)),
                  subtitle: const Text(kEduMaterialDeleteBoundaryNote),
                  onTap: () => Navigator.pop(sheet, EduMaterialAction.delete),
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],
      ),
    ),
  );
}

/// Asks for explicit confirmation before removing one or more materials from
/// the bookshelf, stating clearly that original files and study records remain.
Future<bool> confirmDeleteEduMaterials(
  BuildContext context, {
  required List<String> fileNames,
}) async {
  if (fileNames.isEmpty) return false;
  final count = fileNames.length;
  final title = count == 1 ? '从书架移除这份资料？' : '从书架移除所选的 $count 份资料？';
  final summary = count == 1
      ? '将「${fileNames.single}」从书架移除。'
      : count <= 3
      ? '将以下资料从书架移除：\n${fileNames.map((name) => '· $name').join('\n')}'
      : '将「${fileNames.take(3).join('」「')}」等 $count 份资料从书架移除。';

  final confirmed = await showAppDialog<bool>(
    context: context,
    builder: (dialog) {
      final scheme = Theme.of(dialog).colorScheme;
      return AlertDialog(
        key: const ValueKey('edu-material-delete-dialog'),
        title: Text(title),
        content: SingleChildScrollView(
          child: Text('$summary\n\n$kEduMaterialDeleteBoundaryNote'),
        ),
        actions: [
          TextButton(
            key: const ValueKey('edu-material-delete-cancel'),
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('edu-material-delete-confirm'),
            style: FilledButton.styleFrom(
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
            ),
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('删除资料'),
          ),
        ],
      );
    },
  );
  return confirmed == true;
}

/// A modal caller can display a save error in place and finish closing its
/// route before the five-second undo window begins.
Future<bool> deleteEduMaterialsWithUndo(
  BuildContext context, {
  required EduBookshelfNotifier bookshelf,
  required Map<String, Set<String>> materialIdsBySubject,
  required List<String> fileNames,
  bool skipConfirmation = false,
  bool Function(String message)? onError,
  Future<void> Function()? onDeleted,
}) async {
  final normalized = <String, Set<String>>{
    for (final entry in materialIdsBySubject.entries)
      if (entry.value.isNotEmpty) entry.key: {...entry.value},
  };
  if (normalized.isEmpty) return false;

  if (!skipConfirmation) {
    final confirmed = await confirmDeleteEduMaterials(context, fileNames: fileNames);
    if (!confirmed || !context.mounted) return false;
  }

  // The drawer can disappear on import or resize. The shell's scaffold owns
  // the undo action and may itself go away while a disk write is pending.
  final scaffold = Scaffold.maybeOf(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final Map<String, List<EduMaterialRecord>> removedBySubject;
  try {
    if (normalized.length == 1) {
      final single = normalized.entries.single;
      final removed = await bookshelf.removeMaterials(single.key, single.value);
      removedBySubject = removed.isEmpty ? const {} : {single.key: removed};
    } else {
      removedBySubject = await bookshelf.removeMaterialsBySubject(normalized);
    }
  } on Object catch (error) {
    final message = error is EduBookshelfReadException
        ? '删除失败：书架暂时无法读取，资料未移除，请稍后重试'
        : '删除失败：未能保存到本地书架，资料未移除';
    // If the viewer closed during the write, the shell still owns the error.
    if (onError?.call(message) == true) return false;
    if (scaffold?.mounted == true && messenger != null && messenger.mounted) {
      messenger
        ..clearSnackBars()
        ..removeCurrentSnackBar()
        ..showSnackBar(
          SnackBar(key: const ValueKey('edu-material-delete-error'), content: Text(message)),
        );
    }
    return false;
  }

  final removedAll = [for (final list in removedBySubject.values) ...list];
  if (removedAll.isEmpty) return false;

  Feel.thud();
  if (onDeleted != null) await onDeleted();
  if (scaffold != null && scaffold.mounted && messenger != null && messenger.mounted) {
    final label = removedAll.length == 1
        ? '已从书架移除「${removedAll.single.fileName}」'
        : '已从书架移除 ${removedAll.length} 份资料';
    _showUndoBanner(messenger, label, () {
      if (scaffold.mounted) unawaited(_undoRemovedMaterials(scaffold, messenger, bookshelf, removedBySubject));
    });
  }
  return true;
}

// Composer toasts replace the current SnackBar when a subsequent import
// succeeds. Keep Undo in the scaffold's separate, live-region banner slot.
void _showUndoBanner(ScaffoldMessengerState messenger, String label, VoidCallback undo) {
  messenger.removeCurrentMaterialBanner();
  var active = true;
  void close({bool restore = false}) {
    if (!active || !messenger.mounted) return;
    active = false;
    messenger.removeCurrentMaterialBanner();
    if (restore) undo();
  }

  final banner = messenger.showMaterialBanner(
    MaterialBanner(
      key: const ValueKey('edu-material-delete-undo-bar'),
      elevation: 2,
      content: _UndoLabel(key: UniqueKey(), label: label, onTimeout: close),
      actions: [TextButton(onPressed: () => close(restore: true), child: const Text('撤销'))],
    ),
  );
  unawaited(banner.closed.then((_) => active = false));
}

class _UndoLabel extends StatefulWidget {
  const _UndoLabel({super.key, required this.label, required this.onTimeout});

  final String label;
  final VoidCallback onTimeout;

  @override
  State<_UndoLabel> createState() => _UndoLabelState();
}

class _UndoLabelState extends State<_UndoLabel> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(seconds: 5), widget.onTimeout);
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(widget.label, maxLines: 2, overflow: TextOverflow.ellipsis);
}

Future<void> _undoRemovedMaterials(
  ScaffoldState scaffold,
  ScaffoldMessengerState messenger,
  EduBookshelfNotifier bookshelf,
  Map<String, List<EduMaterialRecord>> removedBySubject,
) async {
  try {
    final bool restored;
    if (removedBySubject.length == 1) {
      final single = removedBySubject.entries.single;
      restored = await bookshelf.restoreMaterials(single.key, single.value);
    } else {
      restored = await bookshelf.restoreMaterialsBySubject(removedBySubject);
    }
    if (!restored && scaffold.mounted && messenger.mounted) {
      messenger.showSnackBar(
        const SnackBar(
          key: ValueKey('edu-material-undo-error'),
          content: Text('撤销未生效：对应科目或资料已变更'),
        ),
      );
    }
  } on Object catch (error) {
    if (scaffold.mounted && messenger.mounted) {
      messenger
        ..clearSnackBars()
        ..removeCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          key: const ValueKey('edu-material-undo-error'),
          content: Text(error is EduBookshelfReadException ? '撤销失败：书架暂时无法读取' : '撤销失败：未能保存到本地书架'),
        ),
      );
    }
  }
}

/// Interactive wrapper for a bookshelf material chip supporting:
/// - Tap to open (or toggle selection in multi-select mode)
/// - Mobile long-press action sheet
/// - Desktop right-click (`onSecondaryTapDown`) popup menu
/// - Compact trailing `⋯` menu button
class EduMaterialChipShell extends StatelessWidget {
  const EduMaterialChipShell({
    super.key,
    required this.materialId,
    required this.fileName,
    required this.meta,
    required this.icon,
    required this.spineColor,
    required this.selecting,
    required this.selected,
    required this.canManage,
    required this.onTap,
    required this.onAction,
  });

  final String materialId;
  final String fileName;
  final String meta;
  final IconData icon;
  final Color spineColor;
  final bool selecting;
  final bool selected;
  final bool canManage;
  final VoidCallback? onTap;
  final ValueChanged<EduMaterialAction>? onAction;

  Future<void> _openContextMenu(
    BuildContext context, {
    Offset? globalPosition,
    BuildContext? anchorContext,
  }) async {
    final handler = onAction;
    if (handler == null || !canManage) return;
    Feel.tick();
    final action = await showEduMaterialContextMenu(
      context,
      globalPosition: globalPosition,
      anchorContext: anchorContext,
      canView: onTap != null,
      canMultiSelect: true,
      canDelete: true,
    );
    if (context.mounted && action != null) handler(action);
  }

  Future<void> _openLongPressSheet(BuildContext context) async {
    final handler = onAction;
    if (handler == null || !canManage) return;
    final action = await showEduMaterialActionSheet(
      context,
      fileName: fileName,
      canView: onTap != null,
      canMultiSelect: true,
      canDelete: true,
    );
    if (context.mounted && action != null) handler(action);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors =
        theme.extension<DshColors>() ?? (theme.brightness == Brightness.dark ? DshColors.dark : DshColors.light);
    final dark = theme.brightness == Brightness.dark;
    final surfaces = DshSurfaces.maybeOf(context);
    final baseBg = dark
        ? Colors.white.withValues(alpha: 0.065)
        : (surfaces?.pill.fill ?? Colors.white.withValues(alpha: 0.85));
    final bg = selecting && selected
        ? Color.alphaBlend(scheme.primary.withValues(alpha: dark ? 0.20 : 0.12), baseBg)
        : baseBg;
    final border = selecting && selected
        ? scheme.primary.withValues(alpha: dark ? 0.65 : 0.55)
        : (dark ? Colors.white.withValues(alpha: 0.09) : scheme.onSurface.withValues(alpha: 0.08));
    final tap = feelTap(onTap);
    final longPress = !selecting && canManage && onAction != null
        ? feelPress(() => unawaited(_openLongPressSheet(context)))
        : null;
    final showMoreButton = !selecting && canManage && onAction != null;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onSecondaryTapDown: !selecting && canManage && onAction != null
          ? (details) => unawaited(_openContextMenu(context, globalPosition: details.globalPosition))
          : null,
      child: Pressable(
        scale: 0.97,
        enabled: tap != null,
        behavior: HitTestBehavior.translucent,
        child: Material(
          color: bg,
          shape: AppShape.outlined(border, radius: AppShape.sm, width: selecting && selected ? 1.0 : 0.5),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: showMoreButton ? 212 : 188, minHeight: 42),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Semantics(
                    button: tap != null,
                    checked: selecting ? selected : null,
                    label: meta.isEmpty ? fileName : '$fileName，$meta',
                    onTap: tap,
                    onLongPress: longPress,
                    excludeSemantics: true,
                    child: InkWell(
                      key: ValueKey('edu-material-$materialId'),
                      onTap: tap,
                      onLongPress: longPress,
                      enableFeedback: longPress == null,
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(8, 6, showMoreButton ? 4 : 8, 6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (selecting) ...[
                              Icon(
                                selected ? AppIcons.checkboxOn : AppIcons.checkboxOff,
                                key: ValueKey('edu-material-check-$materialId'),
                                size: 16,
                                color: selected ? scheme.primary : colors.textTertiary,
                              ),
                              const SizedBox(width: 6),
                            ] else ...[
                              Container(
                                width: 24,
                                height: 24,
                                decoration: ShapeDecoration(
                                  color: spineColor.withValues(alpha: dark ? 0.22 : 0.13),
                                  shape: Squircle.border(AppShape.xs),
                                ),
                                child: Center(child: Icon(icon, size: 14, color: spineColor)),
                              ),
                              const SizedBox(width: 7),
                            ],
                            Flexible(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    fileName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelMedium?.copyWith(
                                      fontSize: 12,
                                      height: 1.2,
                                      fontWeight: FontWeight.w500,
                                      color: scheme.onSurface,
                                    ),
                                  ),
                                  if (meta.isNotEmpty) ...[
                                    const SizedBox(height: 1),
                                    Text(
                                      meta,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppType.tabular(
                                        theme.textTheme.labelSmall!.copyWith(
                                          fontSize: 10.5,
                                          height: 1.2,
                                          color: colors.textTertiary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (showMoreButton)
                  Builder(
                    builder: (buttonContext) => Tooltip(
                      message: '更多操作',
                      child: Semantics(
                        button: true,
                        label: '$fileName 更多操作',
                        excludeSemantics: true,
                        child: InkWell(
                          key: ValueKey('edu-material-more-$materialId'),
                          onTap: () => unawaited(_openContextMenu(context, anchorContext: buttonContext)),
                          child: SizedBox(
                            width: 26,
                            height: 42,
                            child: Center(
                              child: Icon(AppIcons.more, size: 15, color: colors.textTertiary),
                            ),
                          ),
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
  }
}

/// Compact multi-select top bar replacing `_TopActionBar` while selecting
/// bookshelf materials. Fits cleanly down to 260dp at 1.35x text scale.
class EduMaterialSelectionHeader extends StatelessWidget {
  const EduMaterialSelectionHeader({
    super.key,
    required this.selectedCount,
    required this.allSelected,
    required this.hasAnyMaterials,
    required this.onToggleSelectAll,
    required this.onDone,
  });

  final int selectedCount;
  final bool allSelected;
  final bool hasAnyMaterials;
  final VoidCallback onToggleSelectAll;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final bg = dark ? Colors.white.withValues(alpha: 0.06) : scheme.primary.withValues(alpha: 0.06);
    final border = scheme.primary.withValues(alpha: dark ? 0.28 : 0.18);

    return Container(
      key: const ValueKey('edu-material-selection-header'),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: ShapeDecoration(
        color: bg,
        shape: AppShape.outlined(border, radius: AppShape.sm, width: 0.6),
      ),
      child: Row(
        children: [
          Flexible(
            flex: 0,
            child: InkWell(
              key: const ValueKey('edu-material-select-all'),
              onTap: hasAnyMaterials ? onToggleSelectAll : null,
              borderRadius: AppShape.radiusXs,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Text(
                  allSelected ? '取消全选' : '全选',
                  maxLines: 1,
                  softWrap: false,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: hasAnyMaterials ? scheme.primary : scheme.onSurfaceVariant.withValues(alpha: 0.45),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: Text(
                '已选 $selectedCount 份',
                key: const ValueKey('edu-material-selected-count'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.tabular(
                  theme.textTheme.labelMedium!.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
              ),
            ),
          ),
          Flexible(
            flex: 0,
            child: InkWell(
              key: const ValueKey('edu-material-select-done'),
              onTap: onDone,
              borderRadius: AppShape.radiusXs,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Text(
                  '完成',
                  maxLines: 1,
                  softWrap: false,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact bottom bar shown during material multi-select mode with a one-tap
/// destructive batch-delete CTA and clear safety boundary note.
class EduMaterialSelectionBottomBar extends StatelessWidget {
  const EduMaterialSelectionBottomBar({
    super.key,
    required this.selectedCount,
    required this.busy,
    required this.onBatchDelete,
  });

  final int selectedCount;
  final bool busy;
  final VoidCallback onBatchDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors =
        theme.extension<DshColors>() ?? (theme.brightness == Brightness.dark ? DshColors.dark : DshColors.light);
    final dark = theme.brightness == Brightness.dark;
    final enabled = selectedCount > 0 && !busy;

    return Container(
      key: const ValueKey('edu-material-selection-bottom-bar'),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(
            color: dark ? Colors.white.withValues(alpha: 0.08) : scheme.onSurface.withValues(alpha: 0.08),
            width: 0.5,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 36,
            child: FilledButton(
              key: const ValueKey('edu-material-batch-delete'),
              onPressed: enabled ? onBatchDelete : null,
              style: FilledButton.styleFrom(
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError,
                shape: const SquircleBorder(borderRadius: AppShape.radiusSm),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(AppIcons.delete, size: 15),
                    const SizedBox(width: 6),
                    Text(
                      selectedCount > 0 ? '批量删除 ($selectedCount)' : '批量删除',
                      maxLines: 1,
                      softWrap: false,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: enabled ? scheme.onError : null,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            kEduMaterialDeleteBoundaryNote,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 10.5,
              color: colors.textTertiary,
            ),
          ),
        ],
      ),
    );
  }
}

class _MaterialMenuRow extends StatelessWidget {
  const _MaterialMenuRow({required this.icon, required this.label, this.color});

  final IconData icon;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final effectiveColor = color ?? Theme.of(context).colorScheme.onSurface;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: effectiveColor),
        const SizedBox(width: 10),
        Text(label, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: effectiveColor)),
      ],
    );
  }
}
