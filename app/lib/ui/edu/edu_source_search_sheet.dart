// Native offline lecture & original-page search sheet for DSH-EDU.
//
// Replaces the legacy "paste a canned prompt into chat" shortcut on
// 「查找讲义原文」 with an instant, zero-token offline search & browse sheet
// that opens directly into [showEduSourceViewerSheet] with highlighted matches
// and intact masked-answer protection.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../edu/edu_bookshelf_model.dart';
import '../../edu/edu_source_search.dart';
import '../../feel/feel.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_source_viewer_sheet.dart';
import 'edu_studio_tokens.dart';

/// Opens the native offline original-page search sheet over [bookshelf].
Future<void> showEduSourceSearchSheet(
  BuildContext context, {
  required EduBookshelfState bookshelf,
  required VoidCallback onImportMaterial,
  required Future<void> Function(EduSourceSearchHit hit, String query) onOpenHit,
  String? initialSubjectId,
}) {
  final size = MediaQuery.sizeOf(context);
  final reduced = AppMotion.reduced(context);

  if (size.width >= 720) {
    final width = math.min(620.0, size.width - 48);
    final height = math.min(680.0, size.height - 64);
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black.withValues(alpha: 0.36),
      transitionDuration: reduced ? Duration.zero : AppMotion.emphasized,
      pageBuilder: (dialogCtx, _, _) => Center(
        child: SizedBox(
          width: width,
          height: height,
          child: Material(
            color: Colors.transparent,
            child: EduSourceSearchSheet(
              bookshelf: bookshelf,
              initialSubjectId: initialSubjectId,
              isDialog: true,
              onClose: () => Navigator.of(dialogCtx).maybePop(),
              onImportMaterial: () {
                if (ModalRoute.isCurrentOf(dialogCtx) != true) return;
                Navigator.of(dialogCtx).pop();
                onImportMaterial();
              },
              onOpenHit: (hit, query) async {
                if (ModalRoute.isCurrentOf(dialogCtx) != true) return;
                Navigator.of(dialogCtx).pop();
                await onOpenHit(hit, query);
              },
            ),
          ),
        ),
      ),
    );
  }

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: false,
    backgroundColor: Colors.transparent,
    elevation: 0,
    builder: (sheetCtx) => AnimatedPadding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheetCtx).bottom),
      duration: reduced ? Duration.zero : AppMotion.quick,
      curve: AppMotion.std,
      child: FractionallySizedBox(
        heightFactor: 0.86,
        child: EduSourceSearchSheet(
          bookshelf: bookshelf,
          initialSubjectId: initialSubjectId,
          isDialog: false,
          onClose: () => Navigator.of(sheetCtx).maybePop(),
          onImportMaterial: () {
            if (ModalRoute.isCurrentOf(sheetCtx) != true) return;
            Navigator.of(sheetCtx).pop();
            onImportMaterial();
          },
          onOpenHit: (hit, query) async {
            if (ModalRoute.isCurrentOf(sheetCtx) != true) return;
            Navigator.of(sheetCtx).pop();
            await onOpenHit(hit, query);
          },
        ),
      ),
    ),
  );
}

class EduSourceSearchSheet extends StatefulWidget {
  const EduSourceSearchSheet({
    super.key,
    required this.bookshelf,
    required this.onClose,
    required this.onImportMaterial,
    required this.onOpenHit,
    this.initialSubjectId,
    this.isDialog = false,
  });

  final EduBookshelfState bookshelf;
  final VoidCallback onClose;
  final VoidCallback onImportMaterial;
  final Future<void> Function(EduSourceSearchHit hit, String query) onOpenHit;
  final String? initialSubjectId;
  final bool isDialog;

  @override
  State<EduSourceSearchSheet> createState() => _EduSourceSearchSheetState();
}

class _EduSourceSearchSheetState extends State<EduSourceSearchSheet> {
  final TextEditingController _queryController = TextEditingController();
  String? _selectedSubjectId;
  late EduSourceSearchIndex _index;

  @override
  void initState() {
    super.initState();
    _index = EduSourceSearchIndex.fromBookshelf(widget.bookshelf);
    if (widget.initialSubjectId != null &&
        widget.bookshelf.activeBooks.any((b) => b.id == widget.initialSubjectId && b.materials.isNotEmpty)) {
      _selectedSubjectId = widget.initialSubjectId;
    }
  }

  @override
  void didUpdateWidget(covariant EduSourceSearchSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.bookshelf != oldWidget.bookshelf) {
      _index = EduSourceSearchIndex.fromBookshelf(widget.bookshelf);
      if (_selectedSubjectId != null &&
          !widget.bookshelf.activeBooks.any((b) => b.id == _selectedSubjectId && b.materials.isNotEmpty)) {
        _selectedSubjectId = null;
      }
    }
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final studio = EduStudioPalette.of(context);
    final booksWithMaterials = [
      for (final b in widget.bookshelf.activeBooks)
        if (b.materials.isNotEmpty) b,
    ];
    final query = _queryController.text.trim();
    final hits = booksWithMaterials.isEmpty
        ? const <EduSourceSearchHit>[]
        : _index.search(
            query: query,
            subjectId: _selectedSubjectId,
          );
    final chipTextStyle = theme.textTheme.labelMedium;
    final chipLineHeight =
        MediaQuery.textScalerOf(context).scale(chipTextStyle?.fontSize ?? 12.0) * (chipTextStyle?.height ?? 1.33);
    final filterStripHeight = math.max(36.0, chipLineHeight + 16.0);

    final radius = widget.isDialog
        ? BorderRadius.circular(22)
        : const BorderRadius.vertical(top: Radius.circular(22));

    return Container(
      key: const ValueKey('edu-source-search-sheet'),
      decoration: BoxDecoration(
        color: studio.card,
        borderRadius: radius,
        border: Border.all(color: studio.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          if (!widget.isDialog)
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 4),
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: studio.inkTertiary.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 10, 10),
            child: Row(
              children: [
                Icon(AppIcons.skill, size: 19, color: studio.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '查找讲义原文',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: studio.ink,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('edu-source-search-close'),
                  tooltip: '关闭',
                  onPressed: widget.onClose,
                  icon: Icon(AppIcons.close, size: 20, color: studio.inkSecondary),
                ),
              ],
            ),
          ),
          if (booksWithMaterials.isEmpty)
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(AppIcons.skill, size: 36, color: studio.inkTertiary.withValues(alpha: 0.72)),
                      const SizedBox(height: 12),
                      Text(
                        '书架里还没有讲义或试卷',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: studio.ink,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '导入 PDF、PPTX、DOCX 或题目照片后，可随时离线检索原页。',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(color: studio.inkSecondary),
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        key: const ValueKey('edu-source-search-import'),
                        onPressed: widget.onImportMaterial,
                        icon: const Icon(AppIcons.add, size: 17),
                        label: const Text('导入资料'),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: TextField(
                key: const ValueKey('edu-source-search-input'),
                controller: _queryController,
                autofocus: false,
                onChanged: (_) => setState(() {}),
                style: theme.textTheme.bodyMedium?.copyWith(color: studio.ink),
                decoration: InputDecoration(
                  hintText: '搜索关键词、定理名或文件名…',
                  hintStyle: theme.textTheme.bodyMedium?.copyWith(color: studio.inkTertiary),
                  prefixIcon: Icon(AppIcons.search, size: 18, color: studio.inkTertiary),
                  suffixIcon: query.isEmpty
                      ? null
                      : IconButton(
                          key: const ValueKey('edu-source-search-clear'),
                          onPressed: () {
                            _queryController.clear();
                            setState(() {});
                          },
                          icon: Icon(AppIcons.close, size: 16, color: studio.inkTertiary),
                        ),
                  filled: true,
                  fillColor: colors.surfaceContainerHighest.withValues(alpha: 0.45),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: studio.hairline),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: studio.hairline),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: studio.accent),
                  ),
                ),
              ),
            ),
            if (booksWithMaterials.length > 1)
              SizedBox(
                height: filterStripHeight,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    _SubjectFilterChip(
                      label: '全部',
                      selected: _selectedSubjectId == null,
                      studio: studio,
                      onTap: () {
                        Feel.tick();
                        setState(() => _selectedSubjectId = null);
                      },
                    ),
                    for (final book in booksWithMaterials) ...[
                      const SizedBox(width: 8),
                      _SubjectFilterChip(
                        key: ValueKey('edu-source-filter-${book.id}'),
                        label: book.name,
                        selected: _selectedSubjectId == book.id,
                        studio: studio,
                        onTap: () {
                          Feel.tick();
                          setState(() => _selectedSubjectId = book.id);
                        },
                      ),
                    ],
                  ],
                ),
              ),
            const SizedBox(height: 8),
            Expanded(
              child: hits.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          '没有找到包含「$query」的讲义原页',
                          style: theme.textTheme.bodyMedium?.copyWith(color: studio.inkSecondary),
                        ),
                      ),
                    )
                  : ListView.separated(
                      key: const ValueKey('edu-source-search-results'),
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                      itemCount: hits.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final hit = hits[index];
                        final highlightStyle = TextStyle(
                          color: studio.ink,
                          fontWeight: FontWeight.w700,
                          backgroundColor: studio.accent.withValues(alpha: 0.22),
                        );
                        final baseStyle = theme.textTheme.bodySmall?.copyWith(
                          color: studio.inkSecondary,
                          height: 1.4,
                        );
                        return Material(
                          color: colors.surfaceContainerHighest.withValues(alpha: 0.34),
                          borderRadius: BorderRadius.circular(14),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            key: ValueKey('edu-source-hit-$index'),
                            onTap: () {
                              Feel.tick();
                              widget.onOpenHit(hit, query);
                            },
                            child: Container(
                              padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: studio.hairline),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          hit.material.fileName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.labelLarge?.copyWith(
                                            color: studio.ink,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Flexible(child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: studio.accentContainer,
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          '${hit.book.name} · ${hit.pageLabel}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.labelSmall?.copyWith(
                                            color: studio.onAccentContainer,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      )),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text.rich(
                                    TextSpan(
                                      style: baseStyle,
                                      children: buildHighlightedSourceSpans(
                                        text: hit.excerpt,
                                        query: query.isEmpty ? null : query,
                                        baseStyle: baseStyle ?? const TextStyle(),
                                        highlightStyle: highlightStyle,
                                      ).spans,
                                    ),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SubjectFilterChip extends StatelessWidget {
  const _SubjectFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.studio,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final EduStudioPalette studio;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? studio.accentContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: selected ? studio.accent : studio.hairline),
        ),
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelMedium?.copyWith(
            color: selected ? studio.onAccentContainer : studio.inkSecondary,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
