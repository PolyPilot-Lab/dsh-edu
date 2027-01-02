// Bookshelf view mode toggle (list / icon grid) with lightweight
// SharedPreferences persistence, responsive EduMaterialGridTile cards,
// subject-level management menus/dialogs (rename / archive / batch import),
// and collapsible 「已归档科目」 recovery section.
//
// Kept separate from edu_bookshelf_drawer.dart so the drawer file stays lean.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../edu/edu_bookshelf_model.dart';
import '../../feel/feel.dart';
import '../common/app_dialog.dart';
import '../common/app_sheet.dart';
import '../common/expand_reveal.dart';
import '../common/pressable.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_bookshelf_material_actions.dart';

/// Material display layout inside the DSH-EDU bookshelf drawer.
enum EduBookshelfViewMode { list, grid }

/// SharedPreferences key persisting [EduBookshelfViewMode].
const String kEduBookshelfViewModePrefKey = 'edu_bookshelf.view_mode.v1';

/// Boundary copy shown in the subject rename dialog to preserve paper identity.
const String kEduSubjectRenameBoundaryNote = '只改书架科目显示名，既有学习账本与试卷记录保持原样';

/// Subject-level management actions (strictly separate from material actions).
enum EduSubjectAction { rename, archive, batchImport }

/// Parses a persisted view mode token, falling back safely to [EduBookshelfViewMode.list].
EduBookshelfViewMode parseEduBookshelfViewMode(String? raw) => switch (raw?.trim()) {
  'grid' => EduBookshelfViewMode.grid,
  _ => EduBookshelfViewMode.list,
};

/// Loads the persisted [EduBookshelfViewMode] from [SharedPreferences].
/// Falls back safely to [EduBookshelfViewMode.list] on any storage error.
Future<EduBookshelfViewMode> loadEduBookshelfViewMode() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return parseEduBookshelfViewMode(prefs.getString(kEduBookshelfViewModePrefKey));
  } on Object {
    return EduBookshelfViewMode.list;
  }
}

/// Persists [mode] to [SharedPreferences]; swallows storage failures safely.
Future<void> saveEduBookshelfViewMode(EduBookshelfViewMode mode) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(kEduBookshelfViewModePrefKey, mode.name);
  } on Object {
    // Non-critical UI preference; ignore persistence failures in restricted environments.
  }
}

/// Maps a material filename to its Phosphor icon and compact type badge label.
({IconData icon, String badgeLabel}) eduMaterialFileVisual(String fileName) {
  final lower = fileName.toLowerCase().trim();
  if (lower.endsWith('.pdf')) return (icon: AppIcons.pdf, badgeLabel: 'PDF');
  if (lower.endsWith('.ppt') || lower.endsWith('.pptx') || lower.endsWith('.key')) {
    return (icon: AppIcons.slides, badgeLabel: 'PPT');
  }
  if (lower.endsWith('.doc') || lower.endsWith('.docx')) {
    return (icon: AppIcons.document, badgeLabel: 'DOCX');
  }
  if (lower.endsWith('.png') ||
      lower.endsWith('.jpg') ||
      lower.endsWith('.jpeg') ||
      lower.endsWith('.webp') ||
      lower.endsWith('.heic') ||
      lower.endsWith('.gif')) {
    return (icon: AppIcons.image, badgeLabel: '图片');
  }
  if (lower.endsWith('.xls') || lower.endsWith('.xlsx') || lower.endsWith('.csv') || lower.endsWith('.tsv')) {
    return (icon: AppIcons.spreadsheet, badgeLabel: '表格');
  }
  if (lower.endsWith('.txt') || lower.endsWith('.md') || lower.endsWith('.markdown')) {
    return (icon: AppIcons.plainText, badgeLabel: '文本');
  }
  return (icon: AppIcons.document, badgeLabel: '资料');
}

/// Lightweight view model for a subject shown in the collapsible 「已归档科目」 section.
@immutable
class EduDrawerArchivedSubject {
  const EduDrawerArchivedSubject({
    required this.id,
    required this.name,
    this.materialCount = 0,
    this.boardCount = 0,
    this.spineColor,
  });

  final String id;
  final String name;
  final int materialCount;
  final int boardCount;
  final Color? spineColor;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduDrawerArchivedSubject &&
          other.id == id &&
          other.name == name &&
          other.materialCount == materialCount &&
          other.boardCount == boardCount &&
          other.spineColor == spineColor;

  @override
  int get hashCode => Object.hash(id, name, materialCount, boardCount, spineColor);
}

/// Compact 34x34 top-bar button triggering bookshelf batch import.
class EduBookshelfBatchImportButton extends StatelessWidget {
  const EduBookshelfBatchImportButton({
    super.key,
    required this.onTap,
  });

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final surfaces = DshSurfaces.maybeOf(context);
    final fill = surfaces?.pill.fill ??
        (dark ? Colors.white.withValues(alpha: 0.06) : Colors.white.withValues(alpha: 0.65));
    final border = surfaces?.pill.hairline ?? scheme.onSurface.withValues(alpha: dark ? 0.09 : 0.08);
    final tap = feelTap(onTap);

    return Tooltip(
      message: '批量导入',
      child: Semantics(
        button: true,
        label: '批量导入',
        onTap: tap,
        excludeSemantics: true,
        child: Pressable(
          scale: 0.95,
          behavior: HitTestBehavior.translucent,
          child: Material(
            color: fill,
            shape: AppShape.outlined(border, radius: AppShape.sm, width: 0.6),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const ValueKey('edu-drawer-batch-import'),
              onTap: tap,
              child: SizedBox(
                width: 34,
                height: 34,
                child: Center(
                  child: Icon(AppIcons.files, size: 17, color: scheme.onSurfaceVariant),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Interactive wrapper for a subject notebook header adding right-click context
/// menu, long-press action sheet builder, and compact trailing `⋯` trigger.
class EduSubjectHeaderShell extends StatelessWidget {
  const EduSubjectHeaderShell({
    super.key,
    required this.subjectId,
    required this.subjectName,
    required this.showManageMenu,
    required this.canRename,
    required this.canArchive,
    required this.canBatchImport,
    required this.onAction,
    required this.builder,
  });

  final String subjectId;
  final String subjectName;
  final bool showManageMenu;
  final bool canRename;
  final bool canArchive;
  final bool canBatchImport;
  final ValueChanged<EduSubjectAction> onAction;
  final Widget Function(BuildContext context, VoidCallback? onLongPress) builder;

  Future<void> _openContextMenu(
    BuildContext context, {
    Offset? globalPosition,
    BuildContext? anchorContext,
  }) async {
    if (!showManageMenu) return;
    Feel.tick();
    final action = await showEduSubjectContextMenu(
      context,
      globalPosition: globalPosition,
      anchorContext: anchorContext,
      canRename: canRename,
      canBatchImport: canBatchImport,
      canArchive: canArchive,
    );
    if (context.mounted && action != null) onAction(action);
  }

  Future<void> _openLongPressSheet(BuildContext context) async {
    if (!showManageMenu) return;
    final action = await showEduSubjectActionSheet(
      context,
      subjectName: subjectName,
      canRename: canRename,
      canBatchImport: canBatchImport,
      canArchive: canArchive,
    );
    if (context.mounted && action != null) onAction(action);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors =
        theme.extension<DshColors>() ?? (theme.brightness == Brightness.dark ? DshColors.dark : DshColors.light);
    final longPress = showManageMenu ? feelPress(() => unawaited(_openLongPressSheet(context))) : null;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onSecondaryTapDown: showManageMenu
          ? (details) => unawaited(_openContextMenu(context, globalPosition: details.globalPosition))
          : null,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: builder(context, longPress)),
          if (showManageMenu)
            Padding(
              padding: const EdgeInsets.only(top: 4, right: 2),
              child: Builder(
                builder: (buttonContext) => Tooltip(
                  message: '科目操作',
                  child: Semantics(
                    button: true,
                    label: '$subjectName 科目操作',
                    excludeSemantics: true,
                    child: InkWell(
                      key: ValueKey('edu-subject-more-$subjectId'),
                      customBorder: Squircle.border(AppShape.xs),
                      onTap: () => unawaited(_openContextMenu(context, anchorContext: buttonContext)),
                      child: SizedBox(
                        width: 28,
                        height: 30,
                        child: Center(
                          child: Icon(AppIcons.more, size: 15, color: colors.textTertiary),
                        ),
                      ),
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

/// Compact 34x34 list/grid view toggle button placed in the bookshelf top action bar.
class EduBookshelfViewToggleButton extends StatelessWidget {
  const EduBookshelfViewToggleButton({
    super.key,
    required this.mode,
    required this.onToggle,
  });

  final EduBookshelfViewMode mode;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final surfaces = DshSurfaces.maybeOf(context);
    final isGrid = mode == EduBookshelfViewMode.grid;
    final label = isGrid ? '切换为列表视图' : '切换为图标视图';
    final fill = isGrid
        ? scheme.primary.withValues(alpha: dark ? 0.18 : 0.10)
        : (surfaces?.pill.fill ??
              (dark ? Colors.white.withValues(alpha: 0.06) : Colors.white.withValues(alpha: 0.65)));
    final border = isGrid
        ? scheme.primary.withValues(alpha: dark ? 0.34 : 0.24)
        : (surfaces?.pill.hairline ?? scheme.onSurface.withValues(alpha: dark ? 0.09 : 0.08));
    final tap = feelTap(onToggle);

    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        toggled: isGrid,
        label: label,
        onTap: tap,
        excludeSemantics: true,
        child: Pressable(
          scale: 0.95,
          behavior: HitTestBehavior.translucent,
          child: Material(
            color: fill,
            shape: AppShape.outlined(border, radius: AppShape.sm, width: 0.6),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const ValueKey('edu-bookshelf-view-toggle'),
              onTap: tap,
              child: SizedBox(
                width: 34,
                height: 34,
                child: Center(
                  child: Icon(
                    isGrid ? AppIcons.menu : AppIcons.panel,
                    size: 17,
                    color: isGrid ? scheme.primary : scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact icon-grid card for a bookshelf material.
///
/// Displays file type icon + format tag, filename (up to 2 lines), and page/question
/// metadata while supporting tap-to-open, long-press sheet, desktop right-click,
/// trailing `⋯` button, and multi-select checked state with zero overflow down to
/// 260dp drawer widths at 1.35x text scale.
class EduMaterialGridTile extends StatelessWidget {
  const EduMaterialGridTile({
    super.key,
    required this.materialId,
    required this.fileName,
    required this.meta,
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
    final visual = eduMaterialFileVisual(fileName);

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
      key: ValueKey('edu-material-grid-tile-$materialId'),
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
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              Semantics(
                button: tap != null,
                checked: selecting ? selected : null,
                label: meta.isEmpty ? '$fileName，${visual.badgeLabel}' : '$fileName，${visual.badgeLabel}，$meta',
                onTap: tap,
                onLongPress: longPress,
                excludeSemantics: true,
                child: InkWell(
                  key: ValueKey('edu-material-$materialId'),
                  onTap: tap,
                  onLongPress: longPress,
                  enableFeedback: longPress == null,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Container(
                              width: 28,
                              height: 28,
                              decoration: ShapeDecoration(
                                color: spineColor.withValues(alpha: dark ? 0.22 : 0.13),
                                shape: Squircle.border(AppShape.xs),
                              ),
                              child: Center(
                                child: Icon(visual.icon, size: 16, color: spineColor),
                              ),
                            ),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                visual.badgeLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppType.tabular(
                                  theme.textTheme.labelSmall!.copyWith(
                                    fontSize: 10,
                                    height: 1.15,
                                    fontWeight: FontWeight.w700,
                                    color: spineColor,
                                  ),
                                ),
                              ),
                            ),
                            if (selecting)
                              Icon(
                                selected ? AppIcons.checkboxOn : AppIcons.checkboxOff,
                                key: ValueKey('edu-material-check-$materialId'),
                                size: 16,
                                color: selected ? scheme.primary : colors.textTertiary,
                              )
                            else if (showMoreButton)
                              const SizedBox(width: 22),
                          ],
                        ),
                        const SizedBox(height: 7),
                        Text(
                          fileName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontSize: 12,
                            height: 1.25,
                            fontWeight: FontWeight.w500,
                            color: scheme.onSurface,
                          ),
                        ),
                        if (meta.isNotEmpty) ...[
                          const SizedBox(height: 3),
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
                ),
              ),
              if (showMoreButton)
                Positioned.directional(
                  textDirection: Directionality.of(context),
                  top: 3,
                  end: 3,
                  child: Builder(
                    builder: (buttonContext) => Tooltip(
                      message: '更多操作',
                      child: Semantics(
                        button: true,
                        label: '$fileName 更多操作',
                        excludeSemantics: true,
                        child: Material(
                          type: MaterialType.transparency,
                          shape: Squircle.border(AppShape.xs),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            key: ValueKey('edu-material-more-$materialId'),
                            onTap: () => unawaited(_openContextMenu(context, anchorContext: buttonContext)),
                            child: SizedBox(
                              width: 24,
                              height: 24,
                              child: Center(
                                child: Icon(AppIcons.more, size: 14, color: colors.textTertiary),
                              ),
                            ),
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
    );
  }
}

/// Responsive, intrinsic-height multi-column grid of [EduMaterialGridTile]s.
///
/// Uses flexible rows instead of fixed aspect ratios so cards never clip or
/// overflow vertically at 260dp widths or 1.35x+ system text scale.
class EduMaterialGrid extends StatelessWidget {
  const EduMaterialGrid({
    super.key,
    required this.tiles,
  });

  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) {
    if (tiles.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final columns = constraints.maxWidth >= 360
              ? 3
              : (constraints.maxWidth >= 150 ? 2 : 1);
          final rows = <Widget>[];
          for (var i = 0; i < tiles.length; i += columns) {
            final end = (i + columns).clamp(0, tiles.length);
            final rowTiles = tiles.sublist(i, end);
            if (rows.isNotEmpty) rows.add(const SizedBox(height: 6));
            rows.add(
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var c = 0; c < columns; c++) ...[
                      if (c > 0) const SizedBox(width: 6),
                      Expanded(
                        child: c < rowTiles.length ? rowTiles[c] : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: rows,
          );
        },
      ),
    );
  }
}

// ── Subject-level menus, rename dialog & batch-import subject picker ─────────

/// Shows an anchored popup menu for subject-level operations (right-click or `⋯`).
Future<EduSubjectAction?> showEduSubjectContextMenu(
  BuildContext context, {
  Offset? globalPosition,
  BuildContext? anchorContext,
  bool canRename = true,
  bool canBatchImport = true,
  bool canArchive = true,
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

  final items = <PopupMenuEntry<EduSubjectAction>>[
    if (canRename)
      const PopupMenuItem<EduSubjectAction>(
        key: ValueKey('edu-subject-action-rename'),
        value: EduSubjectAction.rename,
        height: 40,
        child: _SubjectMenuRow(icon: AppIcons.rename, label: '重命名科目'),
      ),
    if (canBatchImport)
      const PopupMenuItem<EduSubjectAction>(
        key: ValueKey('edu-subject-action-batch-import'),
        value: EduSubjectAction.batchImport,
        height: 40,
        child: _SubjectMenuRow(icon: AppIcons.fileNew, label: '批量导入到此科目'),
      ),
    if (canArchive) ...[
      if (canRename || canBatchImport) const PopupMenuDivider(height: 6),
      const PopupMenuItem<EduSubjectAction>(
        key: ValueKey('edu-subject-action-archive'),
        value: EduSubjectAction.archive,
        height: 40,
        child: _SubjectMenuRow(icon: AppIcons.archive, label: '归档科目'),
      ),
    ],
  ];
  if (items.isEmpty) return null;

  return showMenu<EduSubjectAction>(
    context: context,
    position: position,
    items: items,
  );
}

/// Shows a bottom sheet / centered sheet on long-press of a subject header.
Future<EduSubjectAction?> showEduSubjectActionSheet(
  BuildContext context, {
  required String subjectName,
  bool canRename = true,
  bool canBatchImport = true,
  bool canArchive = true,
}) => showAppSheet<EduSubjectAction>(
  context,
  isScrollControlled: true,
  builder: (sheet) => SafeArea(
    top: false,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SheetHeader(subjectName),
        SheetGroup(
          children: [
            if (canRename)
              ListTile(
                key: const ValueKey('edu-subject-action-rename'),
                leading: const Icon(AppIcons.rename),
                title: const Text('重命名科目'),
                subtitle: const Text(kEduSubjectRenameBoundaryNote),
                onTap: () => Navigator.pop(sheet, EduSubjectAction.rename),
              ),
            if (canBatchImport)
              ListTile(
                key: const ValueKey('edu-subject-action-batch-import'),
                leading: const Icon(AppIcons.fileNew),
                title: const Text('批量导入到此科目'),
                subtitle: const Text('逐份离线解析入书架，不自动发给模型'),
                onTap: () => Navigator.pop(sheet, EduSubjectAction.batchImport),
              ),
            if (canArchive)
              ListTile(
                key: const ValueKey('edu-subject-action-archive'),
                leading: const Icon(AppIcons.archive),
                title: const Text('归档科目'),
                subtitle: const Text('收纳到底部「已归档科目」，可随时一键恢复'),
                onTap: () => Navigator.pop(sheet, EduSubjectAction.archive),
              ),
          ],
        ),
        const SizedBox(height: 12),
      ],
    ),
  ),
);

/// Prompts for a new display name for a bookshelf subject while explicitly
/// stating that existing study ledger records and paper identities stay intact.
Future<String?> showRenameEduSubjectDialog(
  BuildContext context, {
  required String currentName,
  required Set<String> collidingNormalizedNames,
}) => showAppDialog<String>(
  context: context,
  builder: (_) => _RenameSubjectDialog(
    currentName: currentName,
    collidingNormalizedNames: collidingNormalizedNames,
  ),
);

class _RenameSubjectDialog extends StatefulWidget {
  const _RenameSubjectDialog({
    required this.currentName,
    required this.collidingNormalizedNames,
  });

  final String currentName;
  final Set<String> collidingNormalizedNames;

  @override
  State<_RenameSubjectDialog> createState() => _RenameSubjectDialogState();
}

class _RenameSubjectDialogState extends State<_RenameSubjectDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.currentName);
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final cleaned = normalizeEduSubjectDisplayName(_controller.text);
    if (cleaned.isEmpty) {
      setState(() => _error = '请输入科目名称');
      return;
    }
    final normalized = normalizeEduSubjectName(cleaned);
    if (widget.collidingNormalizedNames.contains(normalized)) {
      setState(() => _error = '已存在同名科目，请换一个名称');
      return;
    }
    Navigator.pop(context, cleaned);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors =
        theme.extension<DshColors>() ?? (theme.brightness == Brightness.dark ? DshColors.dark : DshColors.light);
    return AlertDialog(
      key: const ValueKey('edu-subject-rename-dialog'),
      title: const Text('重命名科目'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              kEduSubjectRenameBoundaryNote,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.4),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('edu-subject-rename-field'),
              controller: _controller,
              autofocus: true,
              maxLength: 48,
              decoration: InputDecoration(
                hintText: '输入新的科目名称',
                counterText: '',
                errorText: _error,
              ),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _submit(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('edu-subject-rename-cancel'),
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('edu-subject-rename-confirm'),
          onPressed: _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }
}

/// Prompts the student to choose or type the target subject for top-bar batch import.
Future<String?> showBatchImportSubjectPickerDialog(
  BuildContext context, {
  required List<String> activeSubjects,
  String? initialSubject,
}) => showAppDialog<String>(
  context: context,
  builder: (_) => _BatchImportSubjectDialog(
    activeSubjects: activeSubjects,
    initialSubject: initialSubject,
  ),
);

class _BatchImportSubjectDialog extends StatefulWidget {
  const _BatchImportSubjectDialog({
    required this.activeSubjects,
    this.initialSubject,
  });

  final List<String> activeSubjects;
  final String? initialSubject;

  @override
  State<_BatchImportSubjectDialog> createState() => _BatchImportSubjectDialogState();
}

class _BatchImportSubjectDialogState extends State<_BatchImportSubjectDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialSubject ?? widget.activeSubjects.firstOrNull ?? '',
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final cleaned = normalizeEduSubjectDisplayName(_controller.text);
    if (cleaned.isEmpty) {
      setState(() => _error = '请选择或输入目标科目');
      return;
    }
    Navigator.pop(context, cleaned);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors =
        theme.extension<DshColors>() ?? (theme.brightness == Brightness.dark ? DshColors.dark : DshColors.light);
    return AlertDialog(
      key: const ValueKey('edu-batch-import-subject-dialog'),
      title: const Text('批量导入资料'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '逐份离线解析并收进书架，不会自动发给模型。',
              style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.4),
            ),
            if (widget.activeSubjects.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final name in widget.activeSubjects)
                    ChoiceChip(
                      label: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      selected: normalizeEduSubjectName(_controller.text) == normalizeEduSubjectName(name),
                      onSelected: (_) => setState(() {
                        _controller.text = name;
                        _error = null;
                      }),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('edu-batch-import-subject-field'),
              controller: _controller,
              maxLength: 48,
              decoration: InputDecoration(
                labelText: '目标科目',
                hintText: '例如：高等数学、商法学',
                counterText: '',
                errorText: _error,
              ),
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _submit(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('edu-batch-import-subject-cancel'),
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('edu-batch-import-subject-confirm'),
          onPressed: _submit,
          child: const Text('选择文件'),
        ),
      ],
    );
  }
}

/// Collapsible 「已归档科目（N）」 section rendered at the bottom of the bookshelf
/// with one-tap 「取消归档」 recovery for each archived subject.
class EduArchivedSubjectsSection extends StatefulWidget {
  const EduArchivedSubjectsSection({
    super.key,
    required this.archivedSubjects,
    this.onUnarchive,
  });

  final List<EduDrawerArchivedSubject> archivedSubjects;
  final Future<bool> Function(EduDrawerArchivedSubject subject)? onUnarchive;

  @override
  State<EduArchivedSubjectsSection> createState() => _EduArchivedSubjectsSectionState();
}

class _EduArchivedSubjectsSectionState extends State<EduArchivedSubjectsSection> {
  bool _expanded = false;
  final Set<String> _busyIds = <String>{};

  Future<void> _handleUnarchive(EduDrawerArchivedSubject subject) async {
    final handler = widget.onUnarchive;
    if (handler == null || _busyIds.contains(subject.id)) return;
    Feel.tick();
    setState(() => _busyIds.add(subject.id));
    try {
      await handler(subject);
    } finally {
      if (mounted) {
        setState(() => _busyIds.remove(subject.id));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.archivedSubjects.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors =
        theme.extension<DshColors>() ?? (theme.brightness == Brightness.dark ? DshColors.dark : DshColors.light);
    final dark = theme.brightness == Brightness.dark;
    final surfaces = DshSurfaces.maybeOf(context);
    final bg = dark
        ? Colors.white.withValues(alpha: 0.035)
        : (surfaces?.card.fill ?? Colors.white.withValues(alpha: 0.62));
    final border = surfaces?.card.hairline ?? scheme.onSurface.withValues(alpha: dark ? 0.08 : 0.07);

    return DecoratedBox(
      key: const ValueKey('edu-archived-subjects-section'),
      decoration: ShapeDecoration(
        color: bg,
        shape: AppShape.outlined(border, radius: AppShape.md, width: 0.5),
      ),
      child: Material(
        type: MaterialType.transparency,
        shape: Squircle.border(AppShape.md),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              button: true,
              expanded: _expanded,
              label: '已归档科目（${widget.archivedSubjects.length}）',
              child: InkWell(
                key: const ValueKey('edu-archived-subjects-toggle'),
                onTap: () {
                  Feel.tick();
                  setState(() => _expanded = !_expanded);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                  child: Row(
                    children: [
                      Icon(AppIcons.archive, size: 14, color: colors.textTertiary),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '已归档科目（${widget.archivedSubjects.length}）',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.tabular(
                            theme.textTheme.labelMedium!.copyWith(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      AnimatedRotation(
                        turns: _expanded ? 0 : -0.25,
                        duration: AppMotion.of(context, AppMotion.collapse),
                        curve: AppMotion.collapseCurve,
                        child: Icon(AppIcons.expand, size: 15, color: colors.textTertiary),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            ExpandReveal(
              open: _expanded,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Divider(
                    height: 1,
                    thickness: 0.5,
                    indent: 10,
                    endIndent: 10,
                    color: colors.textDisabled.withValues(alpha: dark ? 0.18 : 0.22),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final subject in widget.archivedSubjects)
                          _ArchivedSubjectRow(
                            subject: subject,
                            busy: _busyIds.contains(subject.id),
                            onUnarchive: widget.onUnarchive == null ? null : () => unawaited(_handleUnarchive(subject)),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ArchivedSubjectRow extends StatelessWidget {
  const _ArchivedSubjectRow({
    required this.subject,
    required this.busy,
    required this.onUnarchive,
  });

  final EduDrawerArchivedSubject subject;
  final bool busy;
  final VoidCallback? onUnarchive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors =
        theme.extension<DshColors>() ?? (theme.brightness == Brightness.dark ? DshColors.dark : DshColors.light);
    final dark = theme.brightness == Brightness.dark;
    final parts = <String>[
      if (subject.materialCount > 0) '${subject.materialCount} 份资料',
      if (subject.boardCount > 0) '${subject.boardCount} 块白板',
    ];
    final meta = parts.isEmpty ? '已归档' : parts.join(' · ');

    return Padding(
      key: ValueKey('edu-archived-subject-${subject.id}'),
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 24,
            decoration: BoxDecoration(
              color: (subject.spineColor ?? colors.textTertiary).withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  subject.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                Text(
                  meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.tabular(
                    theme.textTheme.labelSmall!.copyWith(
                      fontSize: 10.5,
                      color: colors.textTertiary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          if (onUnarchive != null)
            Material(
              color: scheme.primary.withValues(alpha: dark ? 0.16 : 0.09),
              shape: AppShape.outlined(
                scheme.primary.withValues(alpha: dark ? 0.30 : 0.20),
                radius: AppShape.xs,
                width: 0.5,
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: ValueKey('edu-archived-subject-unarchive-${subject.id}'),
                onTap: busy ? null : onUnarchive,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(AppIcons.unarchive, size: 12, color: scheme.primary),
                      const SizedBox(width: 3),
                      Text(
                        '取消归档',
                        maxLines: 1,
                        softWrap: false,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: scheme.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SubjectMenuRow extends StatelessWidget {
  const _SubjectMenuRow({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurface;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 10),
        Text(label, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: color)),
      ],
    );
  }
}
