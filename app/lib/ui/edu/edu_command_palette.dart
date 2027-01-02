// Keyboard-First Academic Studio `Cmd/Ctrl+K` Command Palette & Quick Export
// Preview Sheet for DSH-EDU.
//
// Powered by [EduKnowledgeSearchIndex] (offline Okapi BM25 + CJK bigrams) and
// [EduCheatSheetExporter] (2-column printable HTML, Markdown, and Anki TSV).

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../edu/edu_cheatsheet_exporter.dart';
import '../../edu/edu_knowledge_search.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_studio_tokens.dart';

/// Export format selectable in [EduCheatSheetPreviewSheet].
enum EduExportFormat {
  markdown,
  printableHtml,
  ankiTsv;

  String get label => switch (this) {
    EduExportFormat.markdown => 'Markdown',
    EduExportFormat.printableHtml => '双栏打印 HTML',
    EduExportFormat.ankiTsv => 'Anki TSV',
  };

  String get fileExtension => switch (this) {
    EduExportFormat.markdown => '.md',
    EduExportFormat.printableHtml => '.html',
    EduExportFormat.ankiTsv => '.tsv',
  };

  String get hint => switch (this) {
    EduExportFormat.markdown => '适合粘贴进笔记软件或考前手机速览',
    EduExportFormat.printableHtml => '零外部依赖 A4 双栏排版，浏览器直接打印或存 PDF',
    EduExportFormat.ankiTsv => 'Anki 2.1+ 标准制表符分隔，4 列（Front / Back / Trap / Tags）',
  };
}

/// Builds highlighted [TextSpan]s from [text] and sorted non-overlapping
/// [ranges] returned by [EduKnowledgeSearchIndex].
List<InlineSpan> buildEduSearchHighlightSpans({
  required String text,
  required List<(int start, int end)> ranges,
  required TextStyle baseStyle,
  required TextStyle highlightStyle,
}) {
  if (text.isEmpty || ranges.isEmpty) {
    return [TextSpan(text: text, style: baseStyle)];
  }
  final spans = <InlineSpan>[];
  var cursor = 0;
  for (final range in ranges) {
    final start = range.$1.clamp(0, text.length);
    final end = range.$2.clamp(start, text.length);
    if (end <= start || start < cursor) continue;
    if (start > cursor) {
      spans.add(TextSpan(text: text.substring(cursor, start), style: baseStyle));
    }
    spans.add(TextSpan(text: text.substring(start, end), style: highlightStyle));
    cursor = end;
  }
  if (cursor < text.length) {
    spans.add(TextSpan(text: text.substring(cursor), style: baseStyle));
  }
  if (spans.isEmpty) {
    return [TextSpan(text: text, style: baseStyle)];
  }
  return spans;
}

/// Opens the Academic Studio `Cmd/Ctrl+K` spotlight command palette modal and
/// returns the selected [EduSearchHit] (or `null` if dismissed).
Future<EduSearchHit?> showEduCommandPalette(
  BuildContext context, {
  required EduKnowledgeSearchIndex index,
  ValueChanged<EduSearchHit>? onSelectResult,
  String initialQuery = '',
  EduSearchKind? initialKind,
  List<EduCheatSheetEntry> cheatSheetEntries = const [],
  EduCheatSheetOptions cheatSheetOptions = const EduCheatSheetOptions(),
}) async {
  final reduced = AppMotion.reduced(context);
  final barrierLabel = MaterialLocalizations.of(context).modalBarrierDismissLabel;
  final palette = EduStudioPalette.of(context);

  final selected = await showGeneralDialog<EduSearchHit>(
    context: context,
    barrierDismissible: true,
    barrierLabel: barrierLabel,
    barrierColor: (palette.isDark ? Colors.black : const Color(0xFF141B21)).withValues(
      alpha: palette.isDark ? 0.56 : 0.34,
    ),
    transitionDuration: reduced ? Duration.zero : AppMotion.quick,
    pageBuilder: (dialogContext, _, _) {
      final media = MediaQuery.of(dialogContext);
      final size = media.size;
      final isCompact = size.width < 520;
      final horizontalPad = isCompact ? 10.0 : 24.0;
      final topPad = isCompact ? 14.0 : math.min(64.0, size.height * 0.08);
      final bottomPad = math.max(isCompact ? 14.0 : 24.0, media.viewInsets.bottom + 12.0);
      final modalWidth = math.min(680.0, math.max(280.0, size.width - horizontalPad * 2));
      final modalMaxHeight = math.max(280.0, math.min(560.0, size.height - topPad - bottomPad));

      return SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(horizontalPad, topPad, horizontalPad, bottomPad),
          child: Align(
            alignment: Alignment.topCenter,
            child: Material(
              type: MaterialType.transparency,
              child: EduCommandPalette(
                index: index,
                initialQuery: initialQuery,
                initialKind: initialKind,
                cheatSheetEntries: cheatSheetEntries,
                cheatSheetOptions: cheatSheetOptions,
                maxWidth: modalWidth,
                maxHeight: modalMaxHeight,
                onClose: () => Navigator.of(dialogContext).maybePop(),
                onSelectResult: (hit) {
                  onSelectResult?.call(hit);
                  Navigator.of(dialogContext).pop(hit);
                },
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (dialogContext, animation, _, child) {
      if (reduced) return child;
      final curved = CurvedAnimation(parent: animation, curve: AppMotion.enter, reverseCurve: AppMotion.exit);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved),
          alignment: Alignment.topCenter,
          child: child,
        ),
      );
    },
  );

  // When no external handler is wired and the student launched a built-in
  // export command, open the quick export preview sheet automatically.
  if (selected != null && onSelectResult == null && context.mounted) {
    final cmdId = selected.document.metadata['commandId'];
    if (cmdId == 'export_cheatsheet_html' || cmdId == 'export_anki_deck') {
      await showEduCheatSheetPreviewSheet(
        context,
        entries: cheatSheetEntries,
        initialOptions: cheatSheetOptions,
        initialFormat: cmdId == 'export_anki_deck' ? EduExportFormat.ankiTsv : EduExportFormat.printableHtml,
      );
    }
  }

  return selected;
}

/// Wraps [child] with global `Cmd+K` (macOS) and `Ctrl+K` (Windows/Linux)
/// keyboard shortcuts that open [showEduCommandPalette].
class EduCommandPaletteShortcut extends StatelessWidget {
  const EduCommandPaletteShortcut({
    super.key,
    required this.index,
    required this.child,
    this.onSelectResult,
    this.cheatSheetEntries = const [],
    this.cheatSheetOptions = const EduCheatSheetOptions(),
  });

  final EduKnowledgeSearchIndex index;
  final Widget child;
  final ValueChanged<EduSearchHit>? onSelectResult;
  final List<EduCheatSheetEntry> cheatSheetEntries;
  final EduCheatSheetOptions cheatSheetOptions;

  void _open(BuildContext context) {
    showEduCommandPalette(
      context,
      index: index,
      onSelectResult: onSelectResult,
      cheatSheetEntries: cheatSheetEntries,
      cheatSheetOptions: cheatSheetOptions,
    );
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () => _open(context),
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): () => _open(context),
      },
      child: child,
    );
  }
}

/// Academic Studio centered spotlight search & command palette widget.
///
/// Features auto-focused bilingual BM25 search, category filter pills
/// (`全部` / `指令` / `白板` / `讲义` / `错题账本`), keyboard navigation
/// (`ArrowUp` / `ArrowDown` / `Enter` / `Escape`), highlighted match snippets,
/// shortcut badges (`⌘K`, `↑↓`, `↵`), and a quick exam cheat-sheet / Anki
/// export preview launcher.
class EduCommandPalette extends StatefulWidget {
  const EduCommandPalette({
    super.key,
    required this.index,
    this.onSelectResult,
    this.onClose,
    this.initialQuery = '',
    this.initialKind,
    this.cheatSheetEntries = const [],
    this.cheatSheetOptions = const EduCheatSheetOptions(),
    this.autofocus = true,
    this.maxResults = 30,
    this.maxWidth = 680,
    this.maxHeight = 540,
  });

  final EduKnowledgeSearchIndex index;
  final ValueChanged<EduSearchHit>? onSelectResult;
  final VoidCallback? onClose;
  final String initialQuery;
  final EduSearchKind? initialKind;
  final List<EduCheatSheetEntry> cheatSheetEntries;
  final EduCheatSheetOptions cheatSheetOptions;
  final bool autofocus;
  final int maxResults;
  final double maxWidth;
  final double maxHeight;

  @override
  State<EduCommandPalette> createState() => _EduCommandPaletteState();
}

class _EduCommandPaletteState extends State<EduCommandPalette> {
  late final TextEditingController _queryController;
  late final FocusNode _searchFocusNode;
  final ScrollController _listScrollController = ScrollController();

  EduSearchKind? _selectedKind;
  List<EduSearchHit> _hits = const [];
  Map<EduSearchKind, int> _kindCounts = const {};
  int _selectedIndex = 0;

  @override
  void initState() {
    super.initState();
    _selectedKind = widget.initialKind;
    _queryController = TextEditingController(text: widget.initialQuery);
    _searchFocusNode = FocusNode(debugLabel: 'EduCommandPaletteSearchInput', onKeyEvent: _handleKeyEvent);
    _queryController.addListener(_onQueryChanged);
    _refreshResults();
  }

  @override
  void didUpdateWidget(covariant EduCommandPalette oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index || oldWidget.maxResults != widget.maxResults) {
      _refreshResults();
    }
  }

  @override
  void dispose() {
    _queryController.removeListener(_onQueryChanged);
    _queryController.dispose();
    _searchFocusNode.dispose();
    _listScrollController.dispose();
    super.dispose();
  }

  void _onQueryChanged() {
    _refreshResults();
  }

  void _refreshResults() {
    final query = _queryController.text;
    final counts = widget.index.countByKind(query);
    final hits = widget.index.search(query, kind: _selectedKind, limit: widget.maxResults);
    setState(() {
      _kindCounts = counts;
      _hits = hits;
      _selectedIndex = hits.isEmpty ? 0 : _selectedIndex.clamp(0, hits.length - 1);
      // Reset highlight to the top hit when query or filter changes.
      if (_hits.isNotEmpty) _selectedIndex = 0;
    });
  }

  void _selectCategory(EduSearchKind? kind) {
    if (_selectedKind == kind) return;
    _selectedKind = kind;
    _refreshResults();
  }

  void _moveSelection(int delta) {
    if (_hits.isEmpty) return;
    final next = (_selectedIndex + delta) % _hits.length;
    final wrapped = next < 0 ? next + _hits.length : next;
    setState(() => _selectedIndex = wrapped);
    _scrollSelectedIntoView(wrapped);
  }

  void _scrollSelectedIntoView(int index) {
    if (!_listScrollController.hasClients) return;
    const estimatedRowExtent = 74.0;
    final targetTop = index * estimatedRowExtent;
    final targetBottom = targetTop + estimatedRowExtent;
    final position = _listScrollController.position;
    final viewTop = position.pixels;
    final viewBottom = viewTop + position.viewportDimension;
    if (targetTop < viewTop) {
      _listScrollController.jumpTo(targetTop.clamp(0.0, position.maxScrollExtent));
    } else if (targetBottom > viewBottom) {
      _listScrollController.jumpTo((targetBottom - position.viewportDimension).clamp(0.0, position.maxScrollExtent));
    }
  }

  void _activateHit(EduSearchHit hit) {
    if (widget.onSelectResult != null) {
      widget.onSelectResult!(hit);
      return;
    }
    final cmdId = hit.document.metadata['commandId'];
    if (cmdId == 'export_cheatsheet_html' || cmdId == 'export_anki_deck') {
      _openExportPreview(
        initialFormat: cmdId == 'export_anki_deck' ? EduExportFormat.ankiTsv : EduExportFormat.printableHtml,
      );
    }
  }

  void _openExportPreview({EduExportFormat initialFormat = EduExportFormat.printableHtml}) {
    showEduCheatSheetPreviewSheet(
      context,
      entries: widget.cheatSheetEntries,
      initialOptions: widget.cheatSheetOptions,
      initialFormat: initialFormat,
    );
  }

  void _dismiss() {
    if (widget.onClose != null) {
      widget.onClose!();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      _moveSelection(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _moveSelection(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (_hits.isNotEmpty) {
        _activateHit(_hits[_selectedIndex.clamp(0, _hits.length - 1)]);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      _dismiss();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  int get _totalCount {
    var sum = 0;
    for (final v in _kindCounts.values) {
      sum += v;
    }
    return sum;
  }

  @override
  Widget build(BuildContext context) {
    final palette = EduStudioPalette.of(context);
    final shadowInk = palette.isDark ? const Color(0xFF030806) : const Color(0xFF1A2229);

    return Focus(
      canRequestFocus: false,
      onKeyEvent: _handleKeyEvent,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth.isFinite
              ? math.min(constraints.maxWidth, widget.maxWidth)
              : widget.maxWidth;
          final height = constraints.maxHeight.isFinite
              ? math.min(constraints.maxHeight, widget.maxHeight)
              : widget.maxHeight;
          final isNarrow = width < 440;

          return SizedBox(
            width: width,
            height: height,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: palette.card,
                shape: AppShape.outlined(palette.hairline, radius: AppShape.xl, width: 1),
                shadows: [
                  BoxShadow(
                    color: shadowInk.withValues(alpha: palette.isDark ? 0.48 : 0.14),
                    blurRadius: 32,
                    offset: const Offset(0, 14),
                  ),
                  BoxShadow(
                    color: shadowInk.withValues(alpha: palette.isDark ? 0.24 : 0.05),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: AppShape.radiusXl,
                child: Column(
                  children: [
                    _buildSearchHeader(context, palette, isNarrow: isNarrow),
                    Divider(height: 1, thickness: 0.75, color: palette.hairline),
                    _buildFilterBar(context, palette),
                    Divider(height: 1, thickness: 0.75, color: palette.hairline),
                    Expanded(
                      child: _hits.isEmpty
                          ? _buildEmptyState(context, palette)
                          : _buildResultList(context, palette, isNarrow: isNarrow),
                    ),
                    Divider(height: 1, thickness: 0.75, color: palette.hairline),
                    _buildFooter(context, palette, isNarrow: isNarrow),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSearchHeader(BuildContext context, EduStudioPalette palette, {required bool isNarrow}) {
    final textTheme = Theme.of(context).textTheme;
    final hasQuery = _queryController.text.isNotEmpty;

    return Container(
      color: palette.surfaceLow,
      padding: EdgeInsets.symmetric(horizontal: isNarrow ? 12 : 16, vertical: 10),
      child: Row(
        children: [
          Icon(AppIcons.search, size: 19, color: palette.accent),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              key: const Key('edu_command_palette_input'),
              controller: _queryController,
              focusNode: _searchFocusNode,
              autofocus: widget.autofocus,
              maxLines: 1,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) {
                if (_hits.isNotEmpty) {
                  _activateHit(_hits[_selectedIndex.clamp(0, _hits.length - 1)]);
                }
              },
              style: textTheme.bodyLarge?.copyWith(color: palette.ink, height: 1.35),
              decoration: InputDecoration(
                isDense: true,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 4),
                hintText: isNarrow ? '搜索白板、讲义、错题或指令…' : '搜索白板步骤、讲义原页、错题账本或快捷指令…',
                hintStyle: textTheme.bodyMedium?.copyWith(color: palette.inkTertiary),
              ),
            ),
          ),
          if (hasQuery) ...[
            const SizedBox(width: 4),
            IconButton(
              key: const Key('edu_command_palette_clear'),
              tooltip: '清空搜索词',
              onPressed: () {
                _queryController.clear();
                _searchFocusNode.requestFocus();
              },
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              icon: Icon(AppIcons.clear, size: 16, color: palette.inkTertiary),
            ),
          ],
          const SizedBox(width: 6),
          _ShortcutKeyCap(label: '⌘K', palette: palette),
          if (widget.onClose != null) ...[
            const SizedBox(width: 6),
            IconButton(
              key: const Key('edu_command_palette_close'),
              tooltip: '关闭面板',
              onPressed: _dismiss,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              icon: Icon(AppIcons.close, size: 16, color: palette.inkSecondary),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFilterBar(BuildContext context, EduStudioPalette palette) {
    final pills = <({EduSearchKind? kind, String label, int count, Key key})>[
      (kind: null, label: '全部', count: _totalCount, key: const Key('edu_command_palette_filter_all')),
      for (final kind in EduSearchKind.values)
        (
          kind: kind,
          label: kind.label,
          count: _kindCounts[kind] ?? 0,
          key: Key('edu_command_palette_filter_${kind.name}'),
        ),
    ];

    return Container(
      color: palette.card,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < pills.length; i++) ...[
              if (i > 0) const SizedBox(width: 6),
              _CategoryFilterPill(
                key: pills[i].key,
                label: pills[i].label,
                count: pills[i].count,
                selected: _selectedKind == pills[i].kind,
                palette: palette,
                onTap: () => _selectCategory(pills[i].kind),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildResultList(BuildContext context, EduStudioPalette palette, {required bool isNarrow}) {
    return ListView.separated(
      controller: _listScrollController,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      itemCount: _hits.length,
      separatorBuilder: (_, _) => const SizedBox(height: 2),
      itemBuilder: (context, index) {
        final hit = _hits[index];
        final isSelected = index == _selectedIndex;
        return _EduCommandPaletteRow(
          key: Key('edu_command_palette_hit_${hit.document.id}'),
          hit: hit,
          selected: isSelected,
          palette: palette,
          isNarrow: isNarrow,
          onHover: () {
            if (_selectedIndex != index) {
              setState(() => _selectedIndex = index);
            }
          },
          onTap: () {
            setState(() => _selectedIndex = index);
            _activateHit(hit);
          },
        );
      },
    );
  }

  Widget _buildEmptyState(BuildContext context, EduStudioPalette palette) {
    final textTheme = Theme.of(context).textTheme;
    final query = _queryController.text.trim();
    final hasFilters = query.isNotEmpty || _selectedKind != null;

    return Center(
      key: const Key('edu_command_palette_empty'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: palette.surfaceContainer, borderRadius: AppShape.radiusMd),
              child: Icon(AppIcons.noResults, size: 22, color: palette.inkTertiary),
            ),
            const SizedBox(height: 12),
            Text(
              query.isEmpty ? '当前分类下暂无内容' : '未找到与「$query」匹配的条目',
              textAlign: TextAlign.center,
              style: textTheme.titleSmall?.copyWith(color: palette.ink),
            ),
            const SizedBox(height: 4),
            Text(
              '支持中文关键词、公式标识（如 sin / matrix）或快捷指令检索',
              textAlign: TextAlign.center,
              style: textTheme.bodySmall?.copyWith(color: palette.inkTertiary),
            ),
            if (hasFilters) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () {
                  _selectedKind = null;
                  _queryController.clear();
                  _refreshResults();
                  _searchFocusNode.requestFocus();
                },
                icon: const Icon(AppIcons.refresh, size: 14),
                label: const Text('清除筛选并显示全部'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFooter(BuildContext context, EduStudioPalette palette, {required bool isNarrow}) {
    final textTheme = Theme.of(context).textTheme;
    final hasExportData = widget.cheatSheetEntries.isNotEmpty;

    return Container(
      color: palette.surfaceLow,
      padding: EdgeInsets.symmetric(horizontal: isNarrow ? 10 : 14, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _ShortcutLegend(keyCap: '↑↓', label: '切换', palette: palette),
                  const SizedBox(width: 10),
                  _ShortcutLegend(keyCap: '↵', label: '执行', palette: palette),
                  if (!isNarrow) ...[
                    const SizedBox(width: 10),
                    _ShortcutLegend(keyCap: 'Esc', label: '关闭', palette: palette),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${_hits.length} 项',
            style: AppType.tabular(
              textTheme.labelSmall?.copyWith(color: palette.inkTertiary) ??
                  TextStyle(fontSize: 11, color: palette.inkTertiary),
            ),
          ),
          if (hasExportData) ...[
            const SizedBox(width: 8),
            Material(
              color: palette.accentContainer,
              shape: AppShape.outlined(palette.accent.withValues(alpha: 0.35), radius: AppShape.sm, width: 0.75),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: const Key('edu_command_palette_export_btn'),
                onTap: () => _openExportPreview(),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(AppIcons.share, size: 12, color: palette.onAccentContainer),
                      const SizedBox(width: 4),
                      Text(
                        isNarrow ? '导出预览' : '急救单页 / Anki',
                        style: textTheme.labelSmall?.copyWith(
                          color: palette.onAccentContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CategoryFilterPill extends StatelessWidget {
  const _CategoryFilterPill({
    super.key,
    required this.label,
    required this.count,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final EduStudioPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final bg = selected ? palette.accentContainer : palette.surfaceLow;
    final fg = selected ? palette.onAccentContainer : palette.inkSecondary;
    final border = selected ? palette.accent.withValues(alpha: 0.5) : palette.hairline;

    return Semantics(
      button: true,
      selected: selected,
      label: '$label $count 项',
      child: Material(
        color: bg,
        shape: AppShape.outlined(border, radius: AppShape.sm, width: 0.75),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: textTheme.labelMedium?.copyWith(
                    color: fg,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
                if (count > 0) ...[
                  const SizedBox(width: 5),
                  Text(
                    '$count',
                    style: AppType.tabular(
                      textTheme.labelSmall?.copyWith(color: fg.withValues(alpha: 0.78), fontWeight: FontWeight.w600) ??
                          TextStyle(fontSize: 11, color: fg),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EduCommandPaletteRow extends StatelessWidget {
  const _EduCommandPaletteRow({
    super.key,
    required this.hit,
    required this.selected,
    required this.palette,
    required this.isNarrow,
    required this.onHover,
    required this.onTap,
  });

  final EduSearchHit hit;
  final bool selected;
  final EduStudioPalette palette;
  final bool isNarrow;
  final VoidCallback onHover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final doc = hit.document;
    final kindStyle = _kindVisual(doc.kind, palette);
    final shortcut = doc.metadata['shortcut'] as String?;

    final titleBase =
        textTheme.titleSmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w600, height: 1.32) ??
        TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: palette.ink);

    final snippetBase =
        textTheme.bodySmall?.copyWith(color: palette.inkSecondary, height: 1.42) ??
        TextStyle(fontSize: 12, color: palette.inkSecondary);

    final highlightBg = palette.amberContainer;
    final highlightFg = palette.onAmberContainer;
    final titleHighlight = titleBase.copyWith(backgroundColor: highlightBg, color: highlightFg);
    final snippetHighlight = snippetBase.copyWith(
      backgroundColor: highlightBg,
      color: highlightFg,
      fontWeight: FontWeight.w600,
    );

    final rowBg = selected
        ? palette.accentContainer.withValues(alpha: palette.isDark ? 0.55 : 0.48)
        : Colors.transparent;
    final rowBorder = selected ? palette.accent.withValues(alpha: 0.45) : Colors.transparent;

    return MouseRegion(
      onEnter: (_) => onHover(),
      child: Material(
        color: rowBg,
        shape: AppShape.outlined(rowBorder, radius: AppShape.md, width: 0.75),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: isNarrow ? 10 : 12, vertical: 9),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 32,
                  height: 32,
                  margin: const EdgeInsets.only(top: 1),
                  decoration: BoxDecoration(color: kindStyle.bg, borderRadius: AppShape.radiusSm),
                  child: Icon(kindStyle.icon, size: 16, color: kindStyle.fg),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text.rich(
                              TextSpan(
                                children: buildEduSearchHighlightSpans(
                                  text: doc.title,
                                  ranges: hit.titleMatchRanges,
                                  baseStyle: titleBase,
                                  highlightStyle: titleHighlight,
                                ),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (doc.subject != null && doc.subject!.trim().isNotEmpty) ...[
                            const SizedBox(width: 6),
                            ConstrainedBox(
                              constraints: BoxConstraints(maxWidth: isNarrow ? 76 : 112),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: eduSubjectSpineColorFor(
                                    doc.subject!,
                                    dark: palette.isDark,
                                  ).withValues(alpha: palette.isDark ? 0.22 : 0.12),
                                  borderRadius: AppShape.radiusXs,
                                ),
                                child: Text(
                                  doc.subject!.trim(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.labelSmall?.copyWith(
                                    color: eduSubjectSpineColorFor(doc.subject!, dark: palette.isDark),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (doc.subtitle != null && doc.subtitle!.trim().isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          doc.subtitle!.trim(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.labelSmall?.copyWith(color: palette.inkTertiary),
                        ),
                      ],
                      if (hit.snippet.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text.rich(
                          TextSpan(
                            children: buildEduSearchHighlightSpans(
                              text: hit.snippet,
                              ranges: hit.matchRanges,
                              baseStyle: snippetBase,
                              highlightStyle: snippetHighlight,
                            ),
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (shortcut != null && shortcut.isNotEmpty)
                      _ShortcutKeyCap(label: shortcut, palette: palette)
                    else if (selected)
                      _ShortcutKeyCap(label: '↵', palette: palette, highlighted: true)
                    else
                      Text(doc.kind.label, style: textTheme.labelSmall?.copyWith(color: palette.inkTertiary)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

({IconData icon, Color bg, Color fg}) _kindVisual(EduSearchKind kind, EduStudioPalette palette) => switch (kind) {
  EduSearchKind.command => (icon: AppIcons.command, bg: palette.accentContainer, fg: palette.onAccentContainer),
  EduSearchKind.boardStep => (icon: AppIcons.diagram, bg: palette.masteryContainer, fg: palette.onMasteryContainer),
  EduSearchKind.materialPage => (icon: AppIcons.document, bg: palette.amberContainer, fg: palette.onAmberContainer),
  EduSearchKind.ledgerItem => (icon: AppIcons.todo, bg: palette.teacherRedContainer, fg: palette.onTeacherRedContainer),
};

class _ShortcutKeyCap extends StatelessWidget {
  const _ShortcutKeyCap({required this.label, required this.palette, this.highlighted = false});

  final String label;
  final EduStudioPalette palette;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final bg = highlighted ? palette.accent : palette.surfaceContainer;
    final fg = highlighted ? palette.onAccent : palette.inkSecondary;
    final border = highlighted ? palette.accent : palette.hairline;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: AppShape.radiusXs,
        border: Border.all(color: border, width: 0.75),
      ),
      child: Text(
        label,
        style: AppType.mono(size: 11, weight: FontWeight.w600, color: fg, height: 1.25),
      ),
    );
  }
}

class _ShortcutLegend extends StatelessWidget {
  const _ShortcutLegend({required this.keyCap, required this.label, required this.palette});

  final String keyCap;
  final String label;
  final EduStudioPalette palette;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _ShortcutKeyCap(label: keyCap, palette: palette),
        const SizedBox(width: 4),
        Text(label, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: palette.inkTertiary)),
      ],
    );
  }
}

/// Opens the quick exam cheat-sheet & Anki TSV preview modal sheet.
Future<void> showEduCheatSheetPreviewSheet(
  BuildContext context, {
  required List<EduCheatSheetEntry> entries,
  EduCheatSheetOptions initialOptions = const EduCheatSheetOptions(),
  EduExportFormat initialFormat = EduExportFormat.printableHtml,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: false,
    useSafeArea: true,
    builder: (sheetContext) {
      final size = MediaQuery.sizeOf(sheetContext);
      return SizedBox(
        height: math.min(620.0, size.height * 0.85),
        child: EduCheatSheetPreviewSheet(
          entries: entries,
          initialOptions: initialOptions,
          initialFormat: initialFormat,
        ),
      );
    },
  );
}

/// Interactive preview & 1-click copy sheet for [EduCheatSheetExporter]
/// outputs (`Markdown`, `2-Column Printable HTML`, `Anki TSV`).
class EduCheatSheetPreviewSheet extends StatefulWidget {
  const EduCheatSheetPreviewSheet({
    super.key,
    required this.entries,
    this.initialOptions = const EduCheatSheetOptions(),
    this.initialFormat = EduExportFormat.printableHtml,
  });

  final List<EduCheatSheetEntry> entries;
  final EduCheatSheetOptions initialOptions;
  final EduExportFormat initialFormat;

  @override
  State<EduCheatSheetPreviewSheet> createState() => _EduCheatSheetPreviewSheetState();
}

class _EduCheatSheetPreviewSheetState extends State<EduCheatSheetPreviewSheet> {
  late EduExportFormat _format;
  late bool _onlyWeakItems;
  bool _copied = false;

  @override
  void initState() {
    super.initState();
    _format = widget.initialFormat;
    _onlyWeakItems = widget.initialOptions.onlyWeakItems;
  }

  EduCheatSheetOptions get _effectiveOptions => widget.initialOptions.copyWith(onlyWeakItems: _onlyWeakItems);

  String _generateOutput() => switch (_format) {
    EduExportFormat.markdown => EduCheatSheetExporter.exportMarkdown(widget.entries, _effectiveOptions),
    EduExportFormat.printableHtml => EduCheatSheetExporter.exportPrintableHtml(widget.entries, _effectiveOptions),
    EduExportFormat.ankiTsv => EduCheatSheetExporter.exportAnkiTsv(widget.entries, _effectiveOptions),
  };

  Future<void> _copyOutput(String payload) async {
    await Clipboard.setData(ClipboardData(text: payload));
    if (!mounted) return;
    setState(() => _copied = true);
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = EduStudioPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final filtered = EduCheatSheetExporter.filterEntries(widget.entries, _effectiveOptions);
    final output = _generateOutput();

    return Container(
      color: palette.canvas,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
            child: Row(
              children: [
                Icon(AppIcons.shareFile, size: 18, color: palette.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '考前急救单页 & Anki 导出预览',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleMedium?.copyWith(color: palette.ink),
                  ),
                ),
                IconButton(
                  tooltip: '关闭预览',
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: Icon(AppIcons.close, size: 18, color: palette.inkSecondary),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < EduExportFormat.values.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  _FormatPill(
                    format: EduExportFormat.values[i],
                    selected: _format == EduExportFormat.values[i],
                    palette: palette,
                    onTap: () => setState(() {
                      _format = EduExportFormat.values[i];
                      _copied = false;
                    }),
                  ),
                ],
                const SizedBox(width: 10),
                FilterChip(
                  selected: _onlyWeakItems,
                  label: Text('仅薄弱项 (<${(_effectiveOptions.weakThreshold * 100).round()}%)'),
                  onSelected: (value) => setState(() {
                    _onlyWeakItems = value;
                    _copied = false;
                  }),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${_format.hint} · 已收录 ${filtered.length} 条（${output.length} 字符）',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(color: palette.inkSecondary),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 16),
              decoration: ShapeDecoration(
                color: palette.codeWellBg,
                shape: AppShape.outlined(palette.codeWellBorder, radius: AppShape.md, width: 0.75),
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: SelectableText(output, style: AppType.monoSmall(color: palette.ink)),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    key: const Key('edu_cheatsheet_copy_btn'),
                    onPressed: () => _copyOutput(output),
                    icon: Icon(_copied ? AppIcons.done : AppIcons.copy, size: 16),
                    label: Text(_copied ? '已复制到剪贴板' : '一键复制 ${_format.label} (${_format.fileExtension})'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FormatPill extends StatelessWidget {
  const _FormatPill({required this.format, required this.selected, required this.palette, required this.onTap});

  final EduExportFormat format;
  final bool selected;
  final EduStudioPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = selected ? palette.accentContainer : palette.surfaceLow;
    final fg = selected ? palette.onAccentContainer : palette.inkSecondary;
    final border = selected ? palette.accent.withValues(alpha: 0.5) : palette.hairline;

    return Material(
      color: bg,
      shape: AppShape.outlined(border, radius: AppShape.sm, width: 0.75),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Text(format.label, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: fg)),
        ),
      ),
    );
  }
}
