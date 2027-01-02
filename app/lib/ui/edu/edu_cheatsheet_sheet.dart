// Interactive Cloze-Cover "考前急救一页纸" modal sheet powered by
// [EduCheatSheetExporter].
//
// Features weakest-first ordering, interactive tap-to-reveal Cloze masking
// with honest session self-check counters (never faking closed-book pass),
// formula / first-step / exam-trap sections, and 1-tap offline export to
// 2-column A4 printable HTML, Markdown, and Anki 2.1+ TSV.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../edu/edu_cheatsheet_exporter.dart';
import '../../feel/feel.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_studio_tokens.dart';

/// Filter mode for entries displayed and exported in [EduCheatSheetSheet].
enum EduCheatSheetFilter {
  all('全部'),
  weakAndTraps('仅薄弱与易错'),
  formulasAndFirstSteps('含公式与第一步');

  const EduCheatSheetFilter(this.label);

  final String label;
}

/// Offline export format selectable in [EduCheatSheetSheet].
enum EduCheatSheetExportKind {
  printableHtml('A4 打印版 HTML', 'A4 HTML', '.html'),
  markdown('Markdown 救命单', 'Markdown', '.md'),
  ankiTsv('Anki 闪卡 TSV', 'Anki TSV', '.tsv');

  const EduCheatSheetExportKind(this.label, this.shortLabel, this.extension);

  final String label;
  final String shortLabel;
  final String extension;
}

/// Optional offline file-save hook for [EduCheatSheetSheet].
/// Return a short confirmation message/path on save, or `null` if cancelled.
typedef EduCheatSheetSaveCallback =
    Future<String?> Function(EduCheatSheetExportKind kind, String fileName, String content);

/// Opens the interactive Cloze cram sheet as a right-edge drawer on wide
/// screens (`>= 760px`) or a warm-paper modal bottom sheet on narrow phones.
Future<void> showEduCheatSheetSheet(
  BuildContext context, {
  required List<EduCheatSheetEntry> entries,
  EduCheatSheetOptions options = const EduCheatSheetOptions(),
  EduCheatSheetFilter initialFilter = EduCheatSheetFilter.all,
  bool initialClozeEnabled = true,
  EduCheatSheetExportKind initialExportKind = EduCheatSheetExportKind.printableHtml,
  EduCheatSheetSaveCallback? onSaveExport,
  ValueChanged<EduCheatSheetEntry>? onOpenEntry,
}) {
  final size = MediaQuery.sizeOf(context);
  final reduced = AppMotion.reduced(context);

  if (size.width >= 760) {
    final drawerWidth = math.min(620.0, size.width * 0.64);
    final barrierLabel = MaterialLocalizations.of(context).modalBarrierDismissLabel;
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: barrierLabel,
      barrierColor: Colors.black.withValues(alpha: 0.34),
      transitionDuration: reduced ? Duration.zero : AppMotion.emphasized,
      pageBuilder: (dialogContext, _, _) => Align(
        alignment: Alignment.centerRight,
        child: SizedBox(
          width: drawerWidth,
          height: double.infinity,
          child: EduCheatSheetSheet(
            entries: entries,
            options: options,
            initialFilter: initialFilter,
            initialClozeEnabled: initialClozeEnabled,
            initialExportKind: initialExportKind,
            isSideDrawer: true,
            onSaveExport: onSaveExport,
            onOpenEntry: onOpenEntry,
          ),
        ),
      ),
      transitionBuilder: (dialogContext, animation, _, child) {
        if (reduced) return child;
        final slide = Tween<Offset>(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: animation, curve: AppMotion.sheetRise, reverseCurve: AppMotion.sheetFall));
        return SlideTransition(position: slide, child: child);
      },
    );
  }

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: false,
    backgroundColor: Colors.transparent,
    elevation: 0,
    sheetAnimationStyle: reduced
        ? AnimationStyle.noAnimation
        : const AnimationStyle(
            duration: AppMotion.sheetIn,
            reverseDuration: AppMotion.sheetOut,
            curve: AppMotion.sheetRise,
            reverseCurve: AppMotion.sheetFall,
          ),
    builder: (sheetContext) => FractionallySizedBox(
      heightFactor: 0.92,
      child: EduCheatSheetSheet(
        entries: entries,
        options: options,
        initialFilter: initialFilter,
        initialClozeEnabled: initialClozeEnabled,
        initialExportKind: initialExportKind,
        isSideDrawer: false,
        onSaveExport: onSaveExport,
        onOpenEntry: onOpenEntry,
      ),
    ),
  );
}

enum _ClozeSelfCheck { recalled, peeked }

final class _IndexedEntry {
  const _IndexedEntry({required this.id, required this.entry});

  final String id;
  final EduCheatSheetEntry entry;
}

/// Interactive Cloze-cover cram sheet widget. Can be launched via
/// [showEduCheatSheetSheet] or embedded directly in tests and studio panes.
class EduCheatSheetSheet extends StatefulWidget {
  const EduCheatSheetSheet({
    super.key,
    required this.entries,
    this.options = const EduCheatSheetOptions(),
    this.initialFilter = EduCheatSheetFilter.all,
    this.initialClozeEnabled = true,
    this.initialExportKind = EduCheatSheetExportKind.printableHtml,
    this.isSideDrawer = false,
    this.onSaveExport,
    this.onOpenEntry,
  });

  final List<EduCheatSheetEntry> entries;
  final EduCheatSheetOptions options;
  final EduCheatSheetFilter initialFilter;
  final bool initialClozeEnabled;
  final EduCheatSheetExportKind initialExportKind;
  final bool isSideDrawer;
  final EduCheatSheetSaveCallback? onSaveExport;
  final ValueChanged<EduCheatSheetEntry>? onOpenEntry;

  @override
  State<EduCheatSheetSheet> createState() => _EduCheatSheetSheetState();
}

class _EduCheatSheetSheetState extends State<EduCheatSheetSheet> {
  static const _globalClozeId = '__global__';

  late EduCheatSheetFilter _filter;
  late bool _clozeEnabled;
  late EduCheatSheetExportKind _exportKind;

  final Set<String> _revealedFields = <String>{};
  final Map<String, _ClozeSelfCheck> _selfChecks = <String, _ClozeSelfCheck>{};

  int _exportGen = 0;
  bool _saving = false;
  String? _exportStatus;
  bool _exportStatusIsError = false;

  @override
  void initState() {
    super.initState();
    _filter = widget.initialFilter;
    _clozeEnabled = widget.initialClozeEnabled;
    _exportKind = widget.initialExportKind;
  }

  @override
  void didUpdateWidget(covariant EduCheatSheetSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.entries != oldWidget.entries || widget.options != oldWidget.options) {
      _exportGen++;
      _exportStatus = null;
      _exportStatusIsError = false;
      final validIds = {for (final item in _sortedAllEntries()) item.id};
      _selfChecks.removeWhere((id, _) => !validIds.contains(id));
      _revealedFields.removeWhere((fieldKey) {
        if (fieldKey.startsWith('$_globalClozeId::')) return false;
        final sep = fieldKey.indexOf('::');
        if (sep <= 0) return true;
        return !validIds.contains(fieldKey.substring(0, sep));
      });
    }
  }

  List<_IndexedEntry> _sortedAllEntries() {
    final sorted = EduCheatSheetExporter.filterEntries(
      widget.entries,
      widget.options.copyWith(onlyWeakItems: false),
    );
    final seen = <String, int>{};
    return [
      for (final entry in sorted)
        () {
          final base = '${entry.subject}|${entry.title}|${entry.boardId ?? ''}|${entry.sourceRef ?? ''}';
          final occ = (seen[base] ?? 0) + 1;
          seen[base] = occ;
          return _IndexedEntry(id: '$base#$occ', entry: entry);
        }(),
    ];
  }

  bool _matchesFilter(EduCheatSheetEntry entry, EduCheatSheetFilter filter) => switch (filter) {
    EduCheatSheetFilter.all => true,
    EduCheatSheetFilter.weakAndTraps =>
      entry.clampedMastery < widget.options.weakThreshold || entry.hasTrapWarning,
    EduCheatSheetFilter.formulasAndFirstSteps => entry.hasFormula || entry.hasFirstStepHint,
  };

  int get _recalledCount => _selfChecks.values.where((v) => v == _ClozeSelfCheck.recalled).length;

  int get _peekedCount => _selfChecks.values.where((v) => v == _ClozeSelfCheck.peeked).length;

  String _fieldKey(String entryId, String field) => '$entryId::$field';

  bool _isFieldRevealed(String entryId, String field) =>
      !_clozeEnabled || _revealedFields.contains(_fieldKey(entryId, field));

  void _revealSingleField(String entryId, String field) {
    Feel.tick();
    setState(() {
      _revealedFields.add(_fieldKey(entryId, field));
      // Peeking a hidden field before claiming recall honestly logs a peek and
      // prevents upgrading this entry to recalled within the current round.
      _selfChecks.putIfAbsent(entryId, () => _ClozeSelfCheck.peeked);
    });
  }

  void _revealGlobalField(String field) {
    Feel.tick();
    setState(() {
      _revealedFields.add(_fieldKey(_globalClozeId, field));
    });
  }

  void _setFilter(EduCheatSheetFilter next, List<_IndexedEntry> visibleIndexed) {
    if (_filter == next) return;
    Feel.tick();
    setState(() {
      _recordOpenEntries(visibleIndexed);
      _filter = next;
      _exportGen++;
      _exportStatus = null;
      _exportStatusIsError = false;
    });
  }

  static List<String> _dedupeList(List<String> values) {
    final out = <String>[];
    final seen = <String>{};
    for (final raw in values) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      if (seen.add(trimmed.toLowerCase())) out.add(trimmed);
    }
    return out;
  }

  void _revealAllFieldsFor(String entryId) {
    _revealedFields
      ..add(_fieldKey(entryId, 'formula'))
      ..add(_fieldKey(entryId, 'firstStep'))
      ..add(_fieldKey(entryId, 'keyIdea'))
      ..add(_fieldKey(entryId, 'trap'));
  }

  void _markRecalled(String entryId) {
    if (_selfChecks[entryId] == _ClozeSelfCheck.peeked) return;
    Feel.tick();
    setState(() {
      _selfChecks[entryId] = _ClozeSelfCheck.recalled;
      _revealAllFieldsFor(entryId);
    });
  }

  void _markPeeked(String entryId) {
    Feel.tick();
    setState(() {
      _selfChecks[entryId] = _ClozeSelfCheck.peeked;
      _revealAllFieldsFor(entryId);
    });
  }

  // Leaving an unmasked view counts only entries exposed by that filter.
  void _recordOpenEntries(List<_IndexedEntry> entries) {
    if (_clozeEnabled) return;
    for (final item in entries) {
      _selfChecks.putIfAbsent(item.id, () => _ClozeSelfCheck.peeked);
    }
  }

  void _resetClozeRound() {
    Feel.tick();
    setState(() {
      _revealedFields.clear();
      _selfChecks.clear();
    });
  }

  String _buildExportPayload(List<EduCheatSheetEntry> visibleEntries) {
    final exportOptions = widget.options.copyWith(onlyWeakItems: false);
    return switch (_exportKind) {
      EduCheatSheetExportKind.printableHtml => EduCheatSheetExporter.exportPrintableHtml(visibleEntries, exportOptions),
      EduCheatSheetExportKind.markdown => EduCheatSheetExporter.exportMarkdown(visibleEntries, exportOptions),
      EduCheatSheetExportKind.ankiTsv => EduCheatSheetExporter.exportAnkiTsv(visibleEntries, exportOptions),
    };
  }

  String _buildExportFileName() {
    final raw = widget.options.examTitle.trim();
    var stem = raw
        .replaceAll(RegExp(r'[\x00-\x1F\x7F/\\:*?"<>|\s]+'), '_')
        .replaceAll(RegExp(r'\.{2,}'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^[\s._]+|[\s._]+$'), '');
    if (stem.isEmpty) stem = 'edu_cram_sheet';
    final runes = stem.runes;
    if (runes.length > 40) {
      stem = String.fromCharCodes(runes.take(40)).replaceAll(RegExp(r'^[\s._]+|[\s._]+$'), '');
    }
    if (stem.isEmpty) stem = 'edu_cram_sheet';
    return '$stem${_exportKind.extension}';
  }

  Future<void> _copyExport(List<EduCheatSheetEntry> visibleEntries) async {
    Feel.tick();
    final gen = ++_exportGen;
    final kind = _exportKind;
    final payload = _buildExportPayload(visibleEntries);
    try {
      await Clipboard.setData(ClipboardData(text: payload));
      if (!mounted || gen != _exportGen) return;
      setState(() {
        _exportStatus = '已复制 ${kind.label}（${visibleEntries.length} 条）';
        _exportStatusIsError = false;
      });
    } on Object {
      if (!mounted || gen != _exportGen) return;
      setState(() {
        _exportStatus = '剪贴板写入失败，请重试';
        _exportStatusIsError = true;
      });
    }
  }

  Future<void> _saveExport(List<EduCheatSheetEntry> visibleEntries) async {
    final callback = widget.onSaveExport;
    if (callback == null || _saving) return;
    Feel.tick();
    final gen = ++_exportGen;
    final kind = _exportKind;
    final fileName = _buildExportFileName();
    final payload = _buildExportPayload(visibleEntries);
    setState(() {
      _saving = true;
      _exportStatus = null;
      _exportStatusIsError = false;
    });
    try {
      final savedNotice = await callback(kind, fileName, payload);
      if (!mounted) return;
      setState(() {
        _saving = false;
        if (gen == _exportGen && savedNotice != null && savedNotice.trim().isNotEmpty) {
          _exportStatus = savedNotice.trim();
          _exportStatusIsError = false;
        }
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _saving = false;
        if (gen == _exportGen) {
          _exportStatus = '文件保存失败，可改用一键复制';
          _exportStatusIsError = true;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = EduStudioPalette.of(context);
    final allEntries = _sortedAllEntries();
    final visibleIndexed = [
      for (final item in allEntries)
        if (_matchesFilter(item.entry, _filter)) item,
    ];
    final visibleEntries = [for (final item in visibleIndexed) item.entry];
    final counts = <EduCheatSheetFilter, int>{
      for (final f in EduCheatSheetFilter.values) f: allEntries.where((i) => _matchesFilter(i.entry, f)).length,
    };

    final borderRadius = widget.isSideDrawer
        ? const BorderRadius.horizontal(left: Radius.circular(AppShape.lg))
        : const BorderRadius.vertical(top: Radius.circular(AppShape.xl));

    return Material(
      color: palette.canvas,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: borderRadius,
        side: BorderSide(color: palette.hairline, width: 0.75),
      ),
      child: SafeArea(
        top: widget.isSideDrawer,
        bottom: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 440;
            final tightHeight = constraints.maxHeight < 480;
            final padH = compact ? AppSpace.md : AppSpace.xl;

            if (tightHeight) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!widget.isSideDrawer) _buildDragPill(palette),
                  Expanded(
                    child: ListView(
                      padding: EdgeInsets.zero,
                      children: [
                        _buildHeader(context, palette, padH, compact, visibleEntries.length),
                        _buildControlsBar(context, palette, padH, counts, visibleIndexed),
                        if (_clozeEnabled) _buildSelfCheckBanner(context, palette, padH),
                        Divider(height: 1, thickness: 0.75, color: palette.hairline),
                        if (visibleIndexed.isEmpty)
                          _buildEmptyStateContent(context, palette, padH, allEntries.isNotEmpty, visibleIndexed)
                        else
                          Padding(
                            padding: EdgeInsets.fromLTRB(padH, AppSpace.md, padH, AppSpace.lg),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              mainAxisSize: MainAxisSize.min,
                              children: _buildEntryListChildren(context, palette, visibleIndexed),
                            ),
                          ),
                        Divider(height: 1, thickness: 0.75, color: palette.hairline),
                        _buildExportBar(context, palette, padH, compact, visibleEntries),
                      ],
                    ),
                  ),
                ],
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!widget.isSideDrawer) _buildDragPill(palette),
                _buildHeader(context, palette, padH, compact, visibleEntries.length),
                _buildControlsBar(context, palette, padH, counts, visibleIndexed),
                if (_clozeEnabled) _buildSelfCheckBanner(context, palette, padH),
                Divider(height: 1, thickness: 0.75, color: palette.hairline),
                Expanded(
                  child: visibleIndexed.isEmpty
                      ? _buildEmptyState(context, palette, padH, allEntries.isNotEmpty, visibleIndexed)
                      : _buildEntryList(context, palette, padH, visibleIndexed),
                ),
                Divider(height: 1, thickness: 0.75, color: palette.hairline),
                _buildExportBar(context, palette, padH, compact, visibleEntries),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildDragPill(EduStudioPalette palette) => Padding(
    padding: const EdgeInsets.only(top: AppSpace.sm, bottom: AppSpace.xs),
    child: Center(
      child: Container(
        width: 36,
        height: 4,
        decoration: BoxDecoration(
          color: palette.inkDisabled.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(99),
        ),
      ),
    ),
  );

  Widget _buildHeader(
    BuildContext context,
    EduStudioPalette palette,
    double padH,
    bool compact,
    int visibleCount,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final title = widget.options.examTitle.trim().isEmpty ? '考前急救一页纸' : widget.options.examTitle.trim();

    return Padding(
      padding: EdgeInsets.fromLTRB(padH, AppSpace.sm, padH - 4, AppSpace.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            margin: const EdgeInsets.only(top: 1),
            decoration: BoxDecoration(
              color: palette.accentContainer,
              borderRadius: AppShape.radiusSm,
            ),
            child: Icon(AppIcons.shareFile, size: 18, color: palette.onAccentContainer),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleMedium?.copyWith(
                    color: palette.ink,
                    fontWeight: FontWeight.w700,
                    height: 1.28,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '按最薄弱优先排序 · 当前显示 $visibleCount 条 · 100% 离线可用',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(color: palette.inkTertiary),
                ),
              ],
            ),
          ),
          IconButton(
            key: const ValueKey('edu-cheatsheet-close'),
            tooltip: '关闭考前急救单',
            onPressed: () {
              Feel.tick();
              Navigator.of(context).maybePop();
            },
            icon: Icon(AppIcons.close, size: 18, color: palette.inkSecondary),
          ),
        ],
      ),
    );
  }

  Widget _buildControlsBar(
    BuildContext context,
    EduStudioPalette palette,
    double padH,
    Map<EduCheatSheetFilter, int> counts,
    List<_IndexedEntry> visibleIndexed,
  ) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(padH, 0, padH, AppSpace.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Material(
                color: _clozeEnabled ? palette.accentContainer : palette.surfaceLow,
                shape: AppShape.outlined(
                  _clozeEnabled ? palette.accent.withValues(alpha: 0.55) : palette.hairline,
                  radius: AppShape.sm,
                  width: 0.9,
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const ValueKey('edu-cheatsheet-cloze-toggle'),
                  onTap: () {
                    Feel.tick();
                    setState(() {
                      _recordOpenEntries(visibleIndexed);
                      _clozeEnabled = !_clozeEnabled;
                    });
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _clozeEnabled ? AppIcons.hideSecret : AppIcons.showSecret,
                          size: 14,
                          color: _clozeEnabled ? palette.onAccentContainer : palette.inkSecondary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _clozeEnabled ? '挡住重点考自己 · 已开启' : '挡住重点考自己',
                          style: textTheme.labelMedium?.copyWith(
                            color: _clozeEnabled ? palette.onAccentContainer : palette.inkSecondary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              for (final filter in EduCheatSheetFilter.values)
                _FilterPill(
                  key: ValueKey('edu-cheatsheet-filter-${filter.name}'),
                  label: filter.label,
                  count: counts[filter] ?? 0,
                  selected: _filter == filter,
                  palette: palette,
                  onTap: () => _setFilter(filter, visibleIndexed),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSelfCheckBanner(BuildContext context, EduStudioPalette palette, double padH) {
    final textTheme = Theme.of(context).textTheme;
    final hasProgress = _revealedFields.isNotEmpty || _selfChecks.isNotEmpty;

    return Container(
      key: const ValueKey('edu-cheatsheet-tally'),
      margin: EdgeInsets.fromLTRB(padH, 0, padH, AppSpace.sm),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: palette.surfaceLow,
        borderRadius: AppShape.radiusMd,
        border: Border.all(color: palette.hairline, width: 0.75),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 6,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(AppIcons.todo, size: 14, color: palette.accent),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '独立想起 $_recalledCount / 翻看提示 $_peekedCount',
                  style: AppType.tabular(
                    textTheme.labelMedium?.copyWith(color: palette.ink, fontWeight: FontWeight.w700) ??
                        TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: palette.ink),
                  ),
                ),
              ),
            ],
          ),
          Text(
            '考前自检统计 · 不计入「独立过」',
            style: textTheme.labelSmall?.copyWith(color: palette.inkTertiary),
          ),
          if (hasProgress)
            TextButton.icon(
              key: const ValueKey('edu-cheatsheet-reset'),
              onPressed: _resetClozeRound,
              style: TextButton.styleFrom(
                foregroundColor: palette.accent,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: const Icon(AppIcons.refresh, size: 13),
              label: const Text('重置自测'),
            ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(
    BuildContext context,
    EduStudioPalette palette,
    double padH,
    bool hasAnyEntries,
    List<_IndexedEntry> visibleIndexed,
  ) => Center(
    child: SingleChildScrollView(
      child: _buildEmptyStateContent(context, palette, padH, hasAnyEntries, visibleIndexed),
    ),
  );

  Widget _buildEmptyStateContent(
    BuildContext context,
    EduStudioPalette palette,
    double padH,
    bool hasAnyEntries,
    List<_IndexedEntry> visibleIndexed,
  ) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: padH, vertical: AppSpace.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(color: palette.surfaceContainer, borderRadius: AppShape.radiusMd),
            child: Icon(AppIcons.document, size: 22, color: palette.inkTertiary),
          ),
          const SizedBox(height: 12),
          Text(
            hasAnyEntries ? '当前筛选下暂无条目' : '暂无可整理的考前急救条目',
            textAlign: TextAlign.center,
            style: textTheme.titleSmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            hasAnyEntries ? '可切回「全部」查看已整理的公式与笔记。' : '完成讲解或错题记录后，这里会自动汇总最薄弱的公式与陷阱。',
            textAlign: TextAlign.center,
            style: textTheme.bodySmall?.copyWith(color: palette.inkTertiary),
          ),
          if (hasAnyEntries && _filter != EduCheatSheetFilter.all) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const ValueKey('edu-cheatsheet-empty-show-all'),
              onPressed: () => _setFilter(EduCheatSheetFilter.all, visibleIndexed),
              icon: const Icon(AppIcons.refresh, size: 14),
              label: const Text('查看全部条目'),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _buildEntryListChildren(
    BuildContext context,
    EduStudioPalette palette,
    List<_IndexedEntry> visibleIndexed,
  ) {
    final globalFirstSteps = _dedupeList(widget.options.firstStepHints);
    final globalTraps = _dedupeList(widget.options.examTrapWarnings);
    return [
      if (globalFirstSteps.isNotEmpty || globalTraps.isNotEmpty) ...[
        _buildGlobalHighlightsCard(context, palette, globalFirstSteps, globalTraps),
        const SizedBox(height: AppSpace.md),
      ],
      for (var i = 0; i < visibleIndexed.length; i++) ...[
        _buildEntryCard(context, palette, visibleIndexed[i], i),
        if (i < visibleIndexed.length - 1) const SizedBox(height: 10),
      ],
    ];
  }

  Widget _buildEntryList(
    BuildContext context,
    EduStudioPalette palette,
    double padH,
    List<_IndexedEntry> visibleIndexed,
  ) => ListView(
    padding: EdgeInsets.fromLTRB(padH, AppSpace.md, padH, AppSpace.lg),
    children: _buildEntryListChildren(context, palette, visibleIndexed),
  );

  Widget _buildGlobalHighlightsCard(
    BuildContext context,
    EduStudioPalette palette,
    List<String> firstSteps,
    List<String> traps,
  ) {
    final textTheme = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: AppShape.radiusMd,
        border: Border.all(color: palette.hairline, width: 0.75),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (firstSteps.isNotEmpty) ...[
            Row(
              children: [
                Icon(AppIcons.tip, size: 14, color: palette.accent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '第一步触发词速览',
                    style: textTheme.labelMedium?.copyWith(color: palette.accent, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            _buildClozeSection(
              context: context,
              palette: palette,
              pillKey: const ValueKey('edu-cheatsheet-global-cloze-firstStep'),
              revealed: _isFieldRevealed(_globalClozeId, 'firstStep'),
              hiddenLabel: '点击揭晓第一步触发词速览',
              onReveal: () => _revealGlobalField('firstStep'),
              revealedChild: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final hint in firstSteps)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Text('• $hint', style: textTheme.bodySmall?.copyWith(color: palette.ink, height: 1.4)),
                    ),
                ],
              ),
            ),
          ],
          if (firstSteps.isNotEmpty && traps.isNotEmpty) const SizedBox(height: 8),
          if (traps.isNotEmpty) ...[
            Row(
              children: [
                Icon(AppIcons.warning, size: 14, color: palette.teacherRed),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '考场易错陷阱总览',
                    style: textTheme.labelMedium?.copyWith(color: palette.teacherRed, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            _buildClozeSection(
              context: context,
              palette: palette,
              pillKey: const ValueKey('edu-cheatsheet-global-cloze-trap'),
              revealed: _isFieldRevealed(_globalClozeId, 'trap'),
              hiddenLabel: '点击揭晓考场易错陷阱总览',
              onReveal: () => _revealGlobalField('trap'),
              revealedChild: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final trap in traps)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Text(
                        '⚠ $trap',
                        style: textTheme.bodySmall?.copyWith(color: palette.onTeacherRedContainer, height: 1.4),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEntryCard(
    BuildContext context,
    EduStudioPalette palette,
    _IndexedEntry indexed,
    int index,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final entry = indexed.entry;
    final entryId = indexed.id;
    final subjectColor = eduSubjectSpineColorFor(entry.subject, dark: palette.isDark);
    final pct = (entry.clampedMastery * 100).round();
    final (Color badgeBg, Color badgeFg) = pct < 50
        ? (palette.teacherRedContainer, palette.onTeacherRedContainer)
        : pct < (widget.options.weakThreshold * 100).round()
        ? (palette.amberContainer, palette.onAmberContainer)
        : (palette.masteryContainer, palette.onMasteryContainer);

    final firstSteps = entry.effectiveFirstStepHints;
    final traps = entry.effectiveTrapWarnings;
    final checkMark = _selfChecks[entryId];

    return Container(
      key: ValueKey('edu-cheatsheet-card-$index'),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: AppShape.radiusMd,
        border: Border.all(color: palette.hairline, width: 0.85),
      ),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 4, color: subjectColor),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 120),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: subjectColor.withValues(alpha: palette.isDark ? 0.22 : 0.12),
                              borderRadius: AppShape.radiusXs,
                            ),
                            child: Text(
                              entry.subject.trim().isEmpty ? '未分科' : entry.subject.trim(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.labelSmall?.copyWith(color: subjectColor, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            entry.title.trim(),
                            style: textTheme.titleSmall?.copyWith(
                              color: palette.ink,
                              fontWeight: FontWeight.w700,
                              height: 1.32,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(color: badgeBg, borderRadius: AppShape.radiusXs),
                          child: Text(
                            '$pct%',
                            style: AppType.tabular(
                              textTheme.labelSmall?.copyWith(color: badgeFg, fontWeight: FontWeight.w700) ??
                                  TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: badgeFg),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (widget.options.includeSourceRefs &&
                        entry.sourceRef != null &&
                        entry.sourceRef!.trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        '出处：${entry.sourceRef!.trim()}',
                        style: textTheme.labelSmall?.copyWith(color: palette.inkTertiary),
                      ),
                    ],
                    if (entry.hasFormula) ...[
                      const SizedBox(height: 8),
                      _buildClozeSection(
                        context: context,
                        palette: palette,
                        pillKey: ValueKey('edu-cheatsheet-cloze-$index-formula'),
                        revealed: _isFieldRevealed(entryId, 'formula'),
                        hiddenLabel: '点击揭晓核心公式',
                        onReveal: () => _revealSingleField(entryId, 'formula'),
                        revealedChild: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: palette.codeWellBg,
                            borderRadius: AppShape.radiusSm,
                            border: Border.all(color: palette.codeWellBorder, width: 0.75),
                          ),
                          child: Text(
                            entry.formula!.trim(),
                            style: AppType.mono(size: 12.5, color: palette.ink, height: 1.4),
                          ),
                        ),
                      ),
                    ],
                    if (firstSteps.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      _buildClozeSection(
                        context: context,
                        palette: palette,
                        pillKey: ValueKey('edu-cheatsheet-cloze-$index-firstStep'),
                        revealed: _isFieldRevealed(entryId, 'firstStep'),
                        hiddenLabel: '点击揭晓第一步触发词',
                        onReveal: () => _revealSingleField(entryId, 'firstStep'),
                        revealedChild: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                          decoration: BoxDecoration(
                            color: palette.accentContainer.withValues(alpha: palette.isDark ? 0.45 : 0.65),
                            borderRadius: AppShape.radiusSm,
                            border: Border.all(color: palette.accent.withValues(alpha: 0.35), width: 0.75),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 1),
                                child: Icon(AppIcons.tip, size: 13, color: palette.onAccentContainer),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '第一步：${firstSteps.join('；')}',
                                  style: textTheme.bodySmall?.copyWith(
                                    color: palette.onAccentContainer,
                                    fontWeight: FontWeight.w600,
                                    height: 1.42,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    if (entry.keyIdea.trim().isNotEmpty) ...[
                      const SizedBox(height: 8),
                      _buildClozeSection(
                        context: context,
                        palette: palette,
                        pillKey: ValueKey('edu-cheatsheet-cloze-$index-keyIdea'),
                        revealed: _isFieldRevealed(entryId, 'keyIdea'),
                        hiddenLabel: '点击揭晓核心思路与结论',
                        onReveal: () => _revealSingleField(entryId, 'keyIdea'),
                        revealedChild: Text(
                          entry.keyIdea.trim(),
                          style: textTheme.bodySmall?.copyWith(color: palette.ink, height: 1.48),
                        ),
                      ),
                    ],
                    if (traps.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      _buildClozeSection(
                        context: context,
                        palette: palette,
                        pillKey: ValueKey('edu-cheatsheet-cloze-$index-trap'),
                        revealed: _isFieldRevealed(entryId, 'trap'),
                        hiddenLabel: '点击揭晓易错陷阱',
                        onReveal: () => _revealSingleField(entryId, 'trap'),
                        revealedChild: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                          decoration: BoxDecoration(
                            color: palette.teacherRedContainer,
                            borderRadius: AppShape.radiusSm,
                            border: Border.all(color: palette.teacherRed.withValues(alpha: 0.35), width: 0.75),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 1),
                                child: Icon(AppIcons.warning, size: 13, color: palette.teacherRed),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '易错提醒：${traps.join('；')}',
                                  style: textTheme.bodySmall?.copyWith(
                                    color: palette.onTeacherRedContainer,
                                    height: 1.42,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    if (_clozeEnabled || widget.onOpenEntry != null) ...[
                      const SizedBox(height: 9),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (_clozeEnabled) ...[
                            _SelfCheckPill(
                              key: ValueKey('edu-cheatsheet-recalled-$index'),
                              icon: AppIcons.done,
                              label: checkMark == _ClozeSelfCheck.recalled ? '✓ 已记独立想起' : '独立想起',
                              selected: checkMark == _ClozeSelfCheck.recalled,
                              enabled: checkMark != _ClozeSelfCheck.peeked,
                              accentBg: palette.masteryContainer,
                              accentFg: palette.onMasteryContainer,
                              accentBorder: palette.mastery,
                              palette: palette,
                              onTap: () => _markRecalled(entryId),
                            ),
                            _SelfCheckPill(
                              key: ValueKey('edu-cheatsheet-peeked-$index'),
                              icon: AppIcons.showSecret,
                              label: checkMark == _ClozeSelfCheck.peeked ? '已记翻看提示' : '翻看提示',
                              selected: checkMark == _ClozeSelfCheck.peeked,
                              enabled: true,
                              accentBg: palette.amberContainer,
                              accentFg: palette.onAmberContainer,
                              accentBorder: palette.amber,
                              palette: palette,
                              onTap: () => _markPeeked(entryId),
                            ),
                          ],
                          if (widget.onOpenEntry != null)
                            TextButton.icon(
                              onPressed: () {
                                Feel.tick();
                                widget.onOpenEntry!(entry);
                              },
                              style: TextButton.styleFrom(
                                foregroundColor: palette.accent,
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              icon: const Icon(AppIcons.openLink, size: 13),
                              label: const Text('定位原白板'),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildClozeSection({
    required BuildContext context,
    required EduStudioPalette palette,
    required Key pillKey,
    required bool revealed,
    required String hiddenLabel,
    required VoidCallback onReveal,
    required Widget revealedChild,
  }) {
    if (revealed) return revealedChild;
    final textTheme = Theme.of(context).textTheme;
    return Material(
      color: palette.surfaceContainer,
      shape: AppShape.outlined(palette.outline.withValues(alpha: 0.45), radius: AppShape.sm, width: 0.85),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: pillKey,
        onTap: onReveal,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              Icon(AppIcons.hideSecret, size: 14, color: palette.inkSecondary),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  hiddenLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelMedium?.copyWith(
                    color: palette.inkSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                '轻点揭晓',
                style: textTheme.labelSmall?.copyWith(color: palette.accent, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildExportBar(
    BuildContext context,
    EduStudioPalette palette,
    double padH,
    bool compact,
    List<EduCheatSheetEntry> visibleEntries,
  ) {
    final textTheme = Theme.of(context).textTheme;
    return Container(
      color: palette.surfaceLow,
      padding: EdgeInsets.fromLTRB(padH, 10, padH, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final kind in EduCheatSheetExportKind.values)
                _ExportKindPill(
                  key: ValueKey('edu-cheatsheet-export-kind-${kind.name}'),
                  label: compact ? kind.shortLabel : kind.label,
                  selected: _exportKind == kind,
                  palette: palette,
                  onTap: () {
                    if (_exportKind == kind) return;
                    Feel.tick();
                    setState(() {
                      _exportKind = kind;
                      _exportGen++;
                      _exportStatus = null;
                      _exportStatusIsError = false;
                    });
                  },
                ),
            ],
          ),
          if (_exportStatus != null) ...[
            const SizedBox(height: 6),
            Text(
              _exportStatus!,
              key: const ValueKey('edu-cheatsheet-export-status'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: textTheme.labelSmall?.copyWith(
                color: _exportStatusIsError ? palette.teacherRed : palette.mastery,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                key: const ValueKey('edu-cheatsheet-copy-btn'),
                onPressed: () => _copyExport(visibleEntries),
                icon: const Icon(AppIcons.copy, size: 15),
                label: Text('复制 ${_exportKind.shortLabel}'),
              ),
              if (widget.onSaveExport != null)
                OutlinedButton.icon(
                  key: const ValueKey('edu-cheatsheet-save-btn'),
                  onPressed: _saving ? null : () => _saveExport(visibleEntries),
                  icon: const Icon(AppIcons.save, size: 15),
                  label: Text(_saving ? '保存中…' : '保存 ${_exportKind.extension}'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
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
    final bg = selected ? palette.ink : palette.surfaceLow;
    final fg = selected ? palette.canvas : palette.inkSecondary;
    final border = selected ? palette.ink : palette.hairline;

    return Material(
      color: bg,
      shape: AppShape.outlined(border, radius: AppShape.sm, width: 0.75),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: textTheme.labelMedium?.copyWith(
                  color: fg,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                '$count',
                style: AppType.tabular(
                  textTheme.labelSmall?.copyWith(color: fg.withValues(alpha: 0.8), fontWeight: FontWeight.w600) ??
                      TextStyle(fontSize: 11, color: fg),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SelfCheckPill extends StatelessWidget {
  const _SelfCheckPill({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.enabled,
    required this.accentBg,
    required this.accentFg,
    required this.accentBorder,
    required this.palette,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool enabled;
  final Color accentBg;
  final Color accentFg;
  final Color accentBorder;
  final EduStudioPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = selected
        ? accentBg
        : enabled
        ? palette.surfaceLow
        : palette.surfaceContainer.withValues(alpha: 0.5);
    final fg = selected
        ? accentFg
        : enabled
        ? palette.inkSecondary
        : palette.inkDisabled;
    final border = selected
        ? accentBorder.withValues(alpha: 0.65)
        : enabled
        ? palette.hairline
        : palette.hairline.withValues(alpha: 0.5);

    return Material(
      color: bg,
      shape: AppShape.outlined(border, radius: AppShape.sm, width: 0.8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: fg),
              const SizedBox(width: 5),
              Text(
                label,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: fg,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExportKindPill extends StatelessWidget {
  const _ExportKindPill({
    super.key,
    required this.label,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final EduStudioPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = selected ? palette.accentContainer : palette.card;
    final fg = selected ? palette.onAccentContainer : palette.inkSecondary;
    final border = selected ? palette.accent.withValues(alpha: 0.55) : palette.hairline;

    return Material(
      color: bg,
      shape: AppShape.outlined(border, radius: AppShape.sm, width: 0.8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: fg,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
