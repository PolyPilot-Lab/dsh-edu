// DSH-EDU personal study-studio bookshelf drawer body (「我的书桌 · 科目书架」).
// Organizes study work by Subject -> Materials + Whiteboard Snapshots + Study
// Ledger items, with a focused 「待独立过」 tab and raw chat sessions cleanly
// tucked behind the 「对话」 tab via [chatsFallback].

import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../feel/feel.dart';
import '../../state/study_ledger_state.dart';
import '../common/edge_fade.dart';
import '../common/expand_reveal.dart';
import '../common/pressable.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_bookshelf_material_actions.dart';
import 'edu_bookshelf_views.dart';

export 'edu_bookshelf_views.dart'
    show EduBookshelfViewMode, EduDrawerArchivedSubject, EduSubjectAction;

/// Top-level studio mode inside the EDU bookshelf drawer.
enum EduDrawerTab { bookshelf, pending, chats }

/// Lightweight drawer view model for an imported study material (paper, slides, notes).
@immutable
class EduDrawerMaterialItem {
  const EduDrawerMaterialItem({
    required this.id,
    this.subjectId,
    required this.fileName,
    required this.pageCount,
    required this.questionCount,
  });

  final String id;

  /// Persisted material IDs need only be unique within their subject.
  final String? subjectId;
  final String fileName;
  final int pageCount;
  final int questionCount;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduDrawerMaterialItem &&
          other.id == id &&
          other.subjectId == subjectId &&
          other.fileName == fileName &&
          other.pageCount == pageCount &&
          other.questionCount == questionCount;

  @override
  int get hashCode => Object.hash(id, subjectId, fileName, pageCount, questionCount);

  @override
  String toString() =>
      'EduDrawerMaterialItem(id: $id, fileName: $fileName, pageCount: $pageCount, questionCount: $questionCount)';
}

/// Lightweight drawer view model for a saved interactive whiteboard snapshot.
@immutable
class EduDrawerBoardItem {
  const EduDrawerBoardItem({
    required this.id,
    required this.title,
    required this.stepCount,
    required this.inkCount,
    this.revealedCount = 0,
    this.summary,
    this.labLabels = const [],
    this.sourceFileName,
    this.updatedAtLabel,
    this.sessionId,
  });

  final String id;
  final String? sessionId;
  String get rowKey => sessionId == null ? id : '${sessionId!.length}:$sessionId:$id';
  final String title;
  final int stepCount;
  final int inkCount;

  /// Number of steps revealed so far (0 or >= [stepCount] means full / untracked).
  final int revealedCount;

  /// Concise explanation summary of what this whiteboard covers.
  final String? summary;

  /// Interactive lab labels present on this board (e.g. `切线可动实验`).
  final List<String> labLabels;

  /// Optional linked source file/image name (e.g. `高数期末卷A.pdf`).
  final String? sourceFileName;

  /// Optional relative timestamp string (e.g. `刚刚`, `12分钟前`, `昨天`).
  final String? updatedAtLabel;

  bool get hasPartialProgress => revealedCount > 0 && stepCount > 0 && revealedCount < stepCount;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduDrawerBoardItem &&
          other.id == id &&
          other.sessionId == sessionId &&
          other.title == title &&
          other.stepCount == stepCount &&
          other.inkCount == inkCount &&
          other.revealedCount == revealedCount &&
          other.summary == summary &&
          listEquals(other.labLabels, labLabels) &&
          other.sourceFileName == sourceFileName &&
          other.updatedAtLabel == updatedAtLabel;

  @override
  int get hashCode => Object.hash(
    id,
    title,
    stepCount,
    inkCount,
    revealedCount,
    summary,
    Object.hashAll(labLabels),
    sourceFileName,
    updatedAtLabel,
    sessionId,
  );

  @override
  String toString() =>
      'EduDrawerBoardItem(id: $id, title: $title, stepCount: $stepCount, '
      'revealedCount: $revealedCount, inkCount: $inkCount)';
}

/// Formats a compact Chinese relative timestamp for whiteboard/study records.
String? formatEduRecordTimeLabel(DateTime? updatedAt, DateTime now) {
  if (updatedAt == null || updatedAt.millisecondsSinceEpoch <= 0) return null;
  final localUpdated = updatedAt.toLocal();
  final localNow = now.toLocal();
  final diff = localNow.difference(localUpdated);
  if (diff.isNegative || diff.inMinutes < 1) return '刚刚';
  if (diff.inMinutes < 60) return '${diff.inMinutes}分钟前';

  final today = DateTime(localNow.year, localNow.month, localNow.day);
  final day = DateTime(localUpdated.year, localUpdated.month, localUpdated.day);
  final dayDiff = today.difference(day).inDays;
  if (dayDiff == 0) {
    final hh = localUpdated.hour.toString().padLeft(2, '0');
    final mm = localUpdated.minute.toString().padLeft(2, '0');
    return '今天 $hh:$mm';
  }
  if (dayDiff == 1) return '昨天';
  if (dayDiff > 1 && dayDiff < 7) return '$dayDiff天前';
  if (localUpdated.year == localNow.year) {
    return '${localUpdated.month}/${localUpdated.day}';
  }
  return '${localUpdated.year}/${localUpdated.month}/${localUpdated.day}';
}

/// One subject notebook on the 「我的书桌 · 科目书架」 shelf.
@immutable
class EduDrawerSubjectGroup {
  const EduDrawerSubjectGroup({
    required this.id,
    required this.name,
    this.daysUntilExam,
    this.dueRetestCount = 0,
    this.materials = const [],
    this.boards = const [],
    this.ledgerItems = const [],
    this.spineColor,
    this.canRename = true,
  });

  final String id;
  final String name;
  final int? daysUntilExam;
  final int dueRetestCount;
  final List<EduDrawerMaterialItem> materials;
  final List<EduDrawerBoardItem> boards;
  final List<StudyLedgerItem> ledgerItems;

  /// Optional custom notebook spine tint; defaults to a deterministic warm
  /// studio bookcloth hue derived from [id] / [name].
  final Color? spineColor;

  /// Whether this subject is backed by a bookshelf book that supports renaming.
  final bool canRename;

  /// Ledger items that have not yet been independently passed or self-checked.
  List<StudyLedgerItem> get pendingLedgerItems => [
    for (final item in ledgerItems)
      if (item.pending) item,
  ];

  int get pendingCount => pendingLedgerItems.length;

  /// Whether this subject has anything waiting in the 「待独立过」 tab.
  bool get hasPendingWork => pendingCount > 0 || dueRetestCount > 0;

  /// Whether this notebook has no imported materials, boards, or ledger items yet.
  bool get isEmptyContent => materials.isEmpty && boards.isEmpty && ledgerItems.isEmpty;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduDrawerSubjectGroup &&
          other.id == id &&
          other.name == name &&
          other.daysUntilExam == daysUntilExam &&
          other.dueRetestCount == dueRetestCount &&
          other.spineColor == spineColor &&
          other.canRename == canRename &&
          listEquals(other.materials, materials) &&
          listEquals(other.boards, boards) &&
          listEquals(other.ledgerItems, ledgerItems);

  @override
  int get hashCode => Object.hash(
    id,
    name,
    daysUntilExam,
    dueRetestCount,
    spineColor,
    canRename,
    Object.hashAll(materials),
    Object.hashAll(boards),
    Object.hashAll(ledgerItems),
  );

  @override
  String toString() =>
      'EduDrawerSubjectGroup(id: $id, name: $name, daysUntilExam: $daysUntilExam, '
      'dueRetestCount: $dueRetestCount, materials: ${materials.length}, '
      'boards: ${boards.length}, ledgerItems: ${ledgerItems.length})';
}

/// The DSH-EDU 「我的书桌 · 科目书架」 drawer body.
///
/// Renders a 3-pill studio switch (「书架」 | 「待独立过 (N)」 | 「对话」),
/// a compact import/add-subject bar on 「书架」, expandable subject notebooks
/// with subtle cloth-spine color bars, a clutter-free 「待独立过」 view, and
/// cleanly passes through [chatsFallback] when 「对话」 is selected.
class EduBookshelfDrawerBody extends StatefulWidget {
  const EduBookshelfDrawerBody({
    super.key,
    required this.subjects,
    required this.chatsFallback,
    this.archivedSubjects = const [],
    this.initialTab = EduDrawerTab.bookshelf,
    this.selectedTab,
    this.onTabChanged,
    this.viewMode,
    this.onViewModeChanged,
    this.onGoDesk,
    this.onImportMaterial,
    this.onBatchImport,
    this.onAddSubject,
    this.onRenameSubject,
    this.onArchiveSubject,
    this.onUnarchiveSubject,
    this.onBatchImportToSubject,
    this.onTrySampleBoard,
    this.onOpenMaterial,
    this.onDeleteMaterial,
    this.onDeleteMaterials,
    this.onOpenBoard,
    this.onOpenLedgerItem,
    this.onStartRetest,
    this.onStartMicroRetest,
    this.initialExpandedSubjectIds,
    this.showStudioHeader = true,
  });

  final List<EduDrawerSubjectGroup> subjects;

  /// Archived subject books rendered inside the collapsible bottom recovery zone.
  final List<EduDrawerArchivedSubject> archivedSubjects;

  /// Preserved raw chat session list shown verbatim when [EduDrawerTab.chats] is active.
  final Widget chatsFallback;

  /// Starting tab when [selectedTab] is null (uncontrolled mode).
  final EduDrawerTab initialTab;

  /// Optional controlled tab value; when non-null, tab changes are delegated to [onTabChanged].
  final EduDrawerTab? selectedTab;

  final ValueChanged<EduDrawerTab>? onTabChanged;

  /// Optional controlled list/grid view mode; when null, managed locally and
  /// persisted via [SharedPreferences] (`edu_bookshelf.view_mode.v1`).
  final EduBookshelfViewMode? viewMode;

  final ValueChanged<EduBookshelfViewMode>? onViewModeChanged;

  /// Optional 1-tap return to the 「我的书桌」 home desk when browsing inside a conversation.
  final VoidCallback? onGoDesk;

  final VoidCallback? onImportMaterial;
  final VoidCallback? onBatchImport;
  final VoidCallback? onAddSubject;
  final Future<bool> Function(EduDrawerSubjectGroup subject)? onRenameSubject;
  final Future<bool> Function(EduDrawerSubjectGroup subject)? onArchiveSubject;
  final Future<bool> Function(EduDrawerArchivedSubject subject)? onUnarchiveSubject;
  final Future<void> Function(EduDrawerSubjectGroup subject)? onBatchImportToSubject;
  final VoidCallback? onTrySampleBoard;
  final ValueChanged<EduDrawerMaterialItem>? onOpenMaterial;
  final Future<bool> Function(String subjectId, EduDrawerMaterialItem material)? onDeleteMaterial;
  final Future<bool> Function(Map<String, List<EduDrawerMaterialItem>> materialsBySubject)? onDeleteMaterials;
  final ValueChanged<EduDrawerBoardItem>? onOpenBoard;
  final ValueChanged<StudyLedgerItem>? onOpenLedgerItem;
  final ValueChanged<EduDrawerSubjectGroup>? onStartRetest;

  /// Start a local check or draft a request for a fresh variant.
  final VoidCallback? onStartMicroRetest;

  /// Which subject notebooks start expanded. When null, the first subject starts
  /// expanded so the active desk reveals its contents right away.
  final Set<String>? initialExpandedSubjectIds;

  /// Whether to render the compact 「我的书桌 · 科目书架」 studio eyebrow above the tabs.
  final bool showStudioHeader;

  @override
  State<EduBookshelfDrawerBody> createState() => _EduBookshelfDrawerBodyState();
}

class _EduBookshelfDrawerBodyState extends State<EduBookshelfDrawerBody> {
  late EduDrawerTab _tab;
  late Set<String> _expandedIds;
  bool _userTouchedExpansion = false;
  EduBookshelfViewMode _viewMode = EduBookshelfViewMode.list;
  bool _userToggledViewMode = false;
  bool _selectingMaterials = false;
  bool _deletingMaterials = false;
  final Map<String, Set<String>> _selectedMaterials = <String, Set<String>>{};

  EduDrawerTab get _activeTab => widget.selectedTab ?? _tab;

  EduBookshelfViewMode get _effectiveViewMode => widget.viewMode ?? _viewMode;

  bool get _canManageMaterials => widget.onDeleteMaterial != null || widget.onDeleteMaterials != null;

  bool get _canManageSubjects =>
      widget.onRenameSubject != null || widget.onArchiveSubject != null || widget.onBatchImportToSubject != null;

  Future<void> _hydrateViewMode() async {
    final loaded = await loadEduBookshelfViewMode();
    if (!mounted || _userToggledViewMode || widget.viewMode != null) return;
    if (loaded != _viewMode) {
      setState(() => _viewMode = loaded);
    }
  }

  void _toggleViewMode() {
    final next = _effectiveViewMode == EduBookshelfViewMode.list
        ? EduBookshelfViewMode.grid
        : EduBookshelfViewMode.list;
    _userToggledViewMode = true;
    Feel.tick();
    if (widget.viewMode == null) {
      setState(() => _viewMode = next);
    }
    unawaited(saveEduBookshelfViewMode(next));
    widget.onViewModeChanged?.call(next);
  }

  void _handleSubjectAction(EduDrawerSubjectGroup subject, EduSubjectAction action) {
    if (!mounted) return;
    switch (action) {
      case EduSubjectAction.rename:
        final cb = widget.onRenameSubject;
        if (cb != null) unawaited(cb(subject));
      case EduSubjectAction.archive:
        final cb = widget.onArchiveSubject;
        if (cb != null) unawaited(cb(subject));
      case EduSubjectAction.batchImport:
        final cb = widget.onBatchImportToSubject;
        if (cb != null) {
          unawaited(
            cb(subject).whenComplete(() {
              if (mounted) {
                setState(() => _expandedIds.add(subject.id));
              }
            }),
          );
        }
    }
  }

  int get _selectedMaterialCount {
    var total = 0;
    for (final ids in _selectedMaterials.values) {
      total += ids.length;
    }
    return total;
  }

  int get _totalMaterialCount {
    var total = 0;
    for (final subject in widget.subjects) {
      total += subject.materials.length;
    }
    return total;
  }

  bool _isMaterialSelected(String subjectId, String materialId) =>
      _selectedMaterials[subjectId]?.contains(materialId) ?? false;

  void _pruneMaterialSelection() {
    if (_selectedMaterials.isEmpty && !_selectingMaterials) return;
    final validBySubject = <String, Set<String>>{
      for (final s in widget.subjects)
        if (s.materials.isNotEmpty) s.id: {for (final m in s.materials) m.id},
    };
    _selectedMaterials.removeWhere((subjectId, ids) {
      final valid = validBySubject[subjectId];
      if (valid == null) return true;
      ids.removeWhere((id) => !valid.contains(id));
      return ids.isEmpty;
    });
    if (!_canManageMaterials || validBySubject.isEmpty) {
      _selectingMaterials = false;
      _selectedMaterials.clear();
    }
  }

  void _enterMaterialSelection(String subjectId, String materialId) {
    if (!_canManageMaterials) return;
    Feel.tick();
    setState(() {
      _selectingMaterials = true;
      (_selectedMaterials[subjectId] ??= <String>{}).add(materialId);
    });
  }

  void _toggleMaterialSelection(String subjectId, String materialId) {
    Feel.tick();
    setState(() {
      final ids = _selectedMaterials[subjectId];
      if (ids != null && ids.remove(materialId)) {
        if (ids.isEmpty) _selectedMaterials.remove(subjectId);
      } else {
        (_selectedMaterials[subjectId] ??= <String>{}).add(materialId);
      }
    });
  }

  void _toggleSelectAllMaterials() {
    final total = _totalMaterialCount;
    if (total == 0) return;
    Feel.tick();
    setState(() {
      if (_selectedMaterialCount == total) {
        _selectedMaterials.clear();
      } else {
        _selectedMaterials.clear();
        for (final subject in widget.subjects) {
          if (subject.materials.isNotEmpty) {
            _selectedMaterials[subject.id] = {for (final m in subject.materials) m.id};
          }
        }
      }
    });
  }

  void _exitMaterialSelection() {
    if (!_selectingMaterials && _selectedMaterials.isEmpty) return;
    Feel.tick();
    setState(() {
      _selectingMaterials = false;
      _selectedMaterials.clear();
    });
  }

  void _handleMaterialAction(String subjectId, EduDrawerMaterialItem material, EduMaterialAction action) {
    if (!mounted) return;
    switch (action) {
      case EduMaterialAction.viewSource:
        widget.onOpenMaterial?.call(material);
      case EduMaterialAction.multiSelect:
        _enterMaterialSelection(subjectId, material.id);
      case EduMaterialAction.delete:
        unawaited(_handleSingleMaterialDelete(subjectId, material));
    }
  }

  Future<void> _handleSingleMaterialDelete(String subjectId, EduDrawerMaterialItem material) async {
    if (_deletingMaterials) return;
    setState(() => _deletingMaterials = true);
    try {
      if (widget.onDeleteMaterial case final onDelete?) {
        await onDelete(subjectId, material);
      } else if (widget.onDeleteMaterials case final onDeleteBatch?) {
        await onDeleteBatch({subjectId: [material]});
      }
    } finally {
      if (mounted) setState(() => _deletingMaterials = false);
    }
  }

  Future<void> _handleBatchMaterialDelete() async {
    if (_deletingMaterials || _selectedMaterialCount == 0) return;
    final bySubject = <String, List<EduDrawerMaterialItem>>{};
    for (final subject in widget.subjects) {
      final selectedIds = _selectedMaterials[subject.id];
      if (selectedIds == null || selectedIds.isEmpty) continue;
      final items = [
        for (final material in subject.materials)
          if (selectedIds.contains(material.id)) material,
      ];
      if (items.isNotEmpty) bySubject[subject.id] = items;
    }
    if (bySubject.isEmpty) return;

    setState(() => _deletingMaterials = true);
    var deleted = false;
    try {
      if (widget.onDeleteMaterials case final onDeleteBatch?) {
        deleted = await onDeleteBatch(bySubject);
      } else if (widget.onDeleteMaterial case final onDelete?) {
        for (final entry in bySubject.entries) {
          for (final material in entry.value) {
            if (await onDelete(entry.key, material)) deleted = true;
          }
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _deletingMaterials = false;
          if (deleted) {
            _selectingMaterials = false;
            _selectedMaterials.clear();
          }
        });
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _tab = widget.selectedTab ?? widget.initialTab;
    if (widget.initialExpandedSubjectIds != null) {
      _expandedIds = {...widget.initialExpandedSubjectIds!};
    } else if (widget.subjects.isNotEmpty) {
      _expandedIds = {widget.subjects.first.id};
    } else {
      _expandedIds = <String>{};
    }
    if (widget.viewMode == null) {
      unawaited(_hydrateViewMode());
    }
  }

  @override
  void didUpdateWidget(covariant EduBookshelfDrawerBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedTab != null) {
      _tab = widget.selectedTab!;
      if (_tab != EduDrawerTab.bookshelf && _selectingMaterials) {
        _selectingMaterials = false;
        _selectedMaterials.clear();
      }
    }
    final validIds = {for (final s in widget.subjects) s.id};
    _expandedIds.removeWhere((id) => !validIds.contains(id));
    _pruneMaterialSelection();
    if (!_userTouchedExpansion) {
      if (widget.initialExpandedSubjectIds != null) {
        _expandedIds = {
          for (final id in widget.initialExpandedSubjectIds!)
            if (validIds.contains(id)) id,
        };
      } else if (_expandedIds.isEmpty && widget.subjects.isNotEmpty) {
        _expandedIds.add(widget.subjects.first.id);
      }
    }
  }

  void _selectTab(EduDrawerTab next) {
    if (next == _activeTab) return;
    Feel.tick();
    if (next != EduDrawerTab.bookshelf && _selectingMaterials) {
      setState(() {
        _selectingMaterials = false;
        _selectedMaterials.clear();
        if (widget.selectedTab == null) _tab = next;
      });
    } else if (widget.selectedTab == null) {
      setState(() => _tab = next);
    }
    widget.onTabChanged?.call(next);
  }

  void _toggleSubject(String id) {
    Feel.tick();
    setState(() {
      _userTouchedExpansion = true;
      if (!_expandedIds.remove(id)) {
        _expandedIds.add(id);
      }
    });
  }

  int get _totalPendingCount {
    var count = 0;
    for (final s in widget.subjects) {
      count += s.pendingCount;
    }
    return count;
  }

  int get _totalDueRetestCount {
    var count = 0;
    for (final s in widget.subjects) {
      count += s.dueRetestCount;
    }
    return count;
  }

  /// Tab badge count for 「待独立过 (N)」: pending ledger items, falling back to
  /// due retests when all ledger items are passed so overdue reviews stay visible.
  int get _pendingTabBadgeCount {
    final pending = _totalPendingCount;
    return pending > 0 ? pending : _totalDueRetestCount;
  }

  @override
  Widget build(BuildContext context) {
    final tab = _activeTab;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showStudioHeader)
          _StudioHeader(subjectCount: widget.subjects.length, onGoDesk: widget.onGoDesk),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
          child: _StudioTabSwitch(
            selected: tab,
            pendingCount: _pendingTabBadgeCount,
            onSelect: _selectTab,
          ),
        ),
        if (tab == EduDrawerTab.bookshelf)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
            child: _selectingMaterials
                ? EduMaterialSelectionHeader(
                    selectedCount: _selectedMaterialCount,
                    allSelected: _totalMaterialCount > 0 && _selectedMaterialCount == _totalMaterialCount,
                    hasAnyMaterials: _totalMaterialCount > 0,
                    onToggleSelectAll: _toggleSelectAllMaterials,
                    onDone: _exitMaterialSelection,
                  )
                : _TopActionBar(
                    onImportMaterial: widget.onImportMaterial,
                    onBatchImport: widget.onBatchImport,
                    onAddSubject: widget.onAddSubject,
                    viewMode: _effectiveViewMode,
                    onToggleViewMode: _toggleViewMode,
                  ),
          ),
        Expanded(
          child: switch (tab) {
            EduDrawerTab.bookshelf => _buildBookshelfTab(context),
            EduDrawerTab.pending => _buildPendingTab(context),
            EduDrawerTab.chats => widget.chatsFallback,
          },
        ),
        if (tab == EduDrawerTab.bookshelf && _selectingMaterials)
          EduMaterialSelectionBottomBar(
            selectedCount: _selectedMaterialCount,
            busy: _deletingMaterials,
            onBatchDelete: () => unawaited(_handleBatchMaterialDelete()),
          ),
      ],
    );
  }

  Widget _buildBookshelfTab(BuildContext context) {
    final hasArchived = widget.archivedSubjects.isNotEmpty;
    if (widget.subjects.isEmpty && !hasArchived) {
      return _BookshelfEmptyView(
        onImportMaterial: widget.onImportMaterial,
        onTrySampleBoard: widget.onTrySampleBoard,
      );
    }
    if (widget.subjects.isEmpty) {
      return ListView(
        key: const ValueKey('edu-bookshelf-list'),
        physics: AppMotion.scrollPhysics(context),
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 16),
        children: [
          _BookshelfEmptyCard(
            onImportMaterial: widget.onImportMaterial,
            onTrySampleBoard: widget.onTrySampleBoard,
          ),
          const SizedBox(height: 10),
          EduArchivedSubjectsSection(
            archivedSubjects: widget.archivedSubjects,
            onUnarchive: widget.onUnarchiveSubject,
          ),
        ],
      );
    }
    final totalItems = widget.subjects.length + (hasArchived ? 1 : 0);
    return ListView.separated(
      key: const ValueKey('edu-bookshelf-list'),
      physics: AppMotion.scrollPhysics(context),
      padding: const EdgeInsets.fromLTRB(10, 2, 10, 16),
      itemCount: totalItems,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        if (hasArchived && index == widget.subjects.length) {
          return EduArchivedSubjectsSection(
            archivedSubjects: widget.archivedSubjects,
            onUnarchive: widget.onUnarchiveSubject,
          );
        }
        final subject = widget.subjects[index];
        final canRename = widget.onRenameSubject != null && subject.canRename;
        final canArchive = widget.onArchiveSubject != null;
        final canBatchImport = widget.onBatchImportToSubject != null;
        return _SubjectBookCard(
          key: ValueKey('edu-subject-card-${subject.id}'),
          subject: subject,
          expanded: _expandedIds.contains(subject.id),
          viewMode: _effectiveViewMode,
          selectingMaterials: _selectingMaterials,
          canManageMaterials: _canManageMaterials,
          canManageSubject: _canManageSubjects && (canRename || canArchive || canBatchImport),
          canRenameSubject: canRename,
          canArchiveSubject: canArchive,
          canBatchImportSubject: canBatchImport,
          isMaterialSelected: (materialId) => _isMaterialSelected(subject.id, materialId),
          onToggle: () => _toggleSubject(subject.id),
          onSubjectAction: (action) => _handleSubjectAction(subject, action),
          onImportMaterial: widget.onImportMaterial,
          onOpenMaterial: widget.onOpenMaterial,
          onToggleMaterialSelection: (materialId) => _toggleMaterialSelection(subject.id, materialId),
          onMaterialAction: (material, action) => _handleMaterialAction(subject.id, material, action),
          onOpenBoard: widget.onOpenBoard,
          onOpenLedgerItem: widget.onOpenLedgerItem,
          onStartRetest: widget.onStartRetest,
        );
      },
    );
  }

  Widget _buildPendingTab(BuildContext context) {
    final groups = [
      for (final s in widget.subjects)
        if (s.hasPendingWork) s,
    ];
    if (groups.isEmpty) {
      return const _PendingAllClearView();
    }
    final showMicroRetestBanner = widget.onStartMicroRetest != null;
    final totalPending = groups.fold<int>(0, (sum, g) => sum + g.pendingCount);
    final totalDue = groups.fold<int>(0, (sum, g) => sum + g.dueRetestCount);
    final itemCount = groups.length + (showMicroRetestBanner ? 1 : 0);

    return ListView.separated(
      key: const ValueKey('edu-pending-list'),
      physics: AppMotion.scrollPhysics(context),
      padding: const EdgeInsets.fromLTRB(10, 2, 10, 16),
      itemCount: itemCount,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        if (showMicroRetestBanner && index == 0) {
          return _PendingMicroRetestBanner(
            totalPending: totalPending,
            totalDue: totalDue,
            onTap: widget.onStartMicroRetest!,
          );
        }
        final subject = groups[showMicroRetestBanner ? index - 1 : index];
        return _PendingSubjectSection(
          subject: subject,
          onOpenLedgerItem: widget.onOpenLedgerItem,
          onStartRetest: widget.onStartRetest,
        );
      },
    );
  }
}

// ── Curated notebook spine palette & theme helpers ───────────────────────────

const _lightBookSpines = [
  Color(0xFF4A6FA5), // 靛青 Slate Indigo
  Color(0xFF4C7D63), // 苔松 Sage Pine
  Color(0xFFB86F4B), // 赭石 Terracotta Ochre
  Color(0xFF7A5E96), // 暮紫 Plum Dusk
  Color(0xFFAD7E3B), // 琥珀 Warm Amber
  Color(0xFF3E7C85), // 湖青 Deep Teal
  Color(0xFFA8586B), // 绯梅 Muted Rose
  Color(0xFF5C677A), // 墨岩 Charcoal Slate
];

const _darkBookSpines = [
  Color(0xFF7DA6DE),
  Color(0xFF7BB897),
  Color(0xFFDE9674),
  Color(0xFFB095CC),
  Color(0xFFDBB16B),
  Color(0xFF6EB2BC),
  Color(0xFFD4879A),
  Color(0xFF96A2B5),
];

DshColors _dshColors(BuildContext context) =>
    Theme.of(context).extension<DshColors>() ??
    (Theme.of(context).brightness == Brightness.dark ? DshColors.dark : DshColors.light);

Color _spineColorFor(BuildContext context, EduDrawerSubjectGroup subject) {
  if (subject.spineColor case final custom?) return custom;
  final dark = Theme.of(context).brightness == Brightness.dark;
  final palette = dark ? _darkBookSpines : _lightBookSpines;
  final key = subject.id.isNotEmpty ? subject.id : subject.name;
  return palette[DshColors.identityIndex(key, palette.length)];
}

Color _statusBadgeColor(BuildContext context, StudyItemStatus status) {
  final colors = _dshColors(context);
  return switch (status) {
    StudyItemStatus.independentPass => colors.success,
    StudyItemStatus.selfChecked => colors.info,
    StudyItemStatus.missingSource => colors.warning,
    StudyItemStatus.assistedOrGap || StudyItemStatus.needsReview => colors.warning,
    StudyItemStatus.unattempted || StudyItemStatus.viewed => colors.textTertiary,
  };
}

IconData _materialIconFor(String fileName) => eduMaterialFileVisual(fileName).icon;

String _materialMeta(EduDrawerMaterialItem item) {
  final parts = <String>[
    if (item.pageCount > 0) '${item.pageCount}页',
    if (item.questionCount > 0) '${item.questionCount}题',
  ];
  return parts.isEmpty ? '已导入' : parts.join(' · ');
}

(String, Color, Color) _examPillStyle(BuildContext context, int days) {
  final colors = _dshColors(context);
  final label = switch (days) {
    < 0 => '考试已过',
    0 => '今日考试',
    _ => '$days 天后考',
  };
  if (days >= 0 && days <= 3) {
    return (label, colors.dangerContainer, colors.onDangerContainer);
  }
  if (days > 3 && days <= 7) {
    return (label, colors.warningContainer, colors.onWarningContainer);
  }
  if (days < 0) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return (
      label,
      dark ? Colors.white.withValues(alpha: 0.08) : scheme.onSurface.withValues(alpha: 0.06),
      colors.textTertiary,
    );
  }
  return (label, colors.infoContainer, colors.onInfoContainer);
}

// ── Studio header & 3-pill segmented switch ──────────────────────────────────

class _StudioHeader extends StatelessWidget {
  const _StudioHeader({required this.subjectCount, this.onGoDesk});

  final int subjectCount;
  final VoidCallback? onGoDesk;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = _dshColors(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final goDeskTap = feelTap(onGoDesk);
    return Padding(
      key: const ValueKey('edu-bookshelf-header'),
      padding: EdgeInsets.fromLTRB(14, 6, goDeskTap != null ? 10 : 14, 2),
      child: Row(
        children: [
          Icon(AppIcons.skill, size: 14, color: scheme.primary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '我的书桌 · 科目书架',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.2,
              ),
            ),
          ),
          if (subjectCount > 0) ...[
            const SizedBox(width: 6),
            Text(
              '$subjectCount 科',
              maxLines: 1,
              softWrap: false,
              style: AppType.tabular(
                theme.textTheme.labelSmall!.copyWith(color: colors.textTertiary),
              ),
            ),
          ],
          if (goDeskTap != null) ...[
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 96),
              child: Semantics(
                button: true,
                label: '我的书桌',
                onTap: goDeskTap,
                excludeSemantics: true,
                child: Pressable(
                  scale: 0.96,
                  behavior: HitTestBehavior.translucent,
                  child: Material(
                    color: scheme.primary.withValues(alpha: dark ? 0.17 : 0.10),
                    shape: StadiumBorder(
                      side: BorderSide(
                        color: scheme.primary.withValues(alpha: dark ? 0.30 : 0.22),
                        width: 0.5,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: const ValueKey('edu-drawer-go-desk'),
                      onTap: goDeskTap,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(AppIcons.school, size: 12, color: scheme.primary),
                              const SizedBox(width: 3),
                              Text(
                                '我的书桌',
                                maxLines: 1,
                                softWrap: false,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontSize: 11,
                                  height: 1.2,
                                  fontWeight: FontWeight.w600,
                                  color: scheme.primary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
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

/// Clean 3-pill studio switch: 「书架」 | 「待独立过 (N)」 | 「对话」.
/// Gives 「待独立过 (N)」 extra flex width and uses scaleDown fitting so narrow
/// 260dp drawers and large system font sizes never wrap or overflow.
class _StudioTabSwitch extends StatelessWidget {
  const _StudioTabSwitch({
    required this.selected,
    required this.pendingCount,
    required this.onSelect,
  });

  final EduDrawerTab selected;
  final int pendingCount;
  final ValueChanged<EduDrawerTab> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final surfaces = DshSurfaces.maybeOf(context);
    final trackColor = dark ? Colors.white.withValues(alpha: 0.07) : scheme.onSurface.withValues(alpha: 0.055);
    final hairline = surfaces?.pill.hairline ?? scheme.onSurface.withValues(alpha: dark ? 0.08 : 0.06);
    final pendingLabel = pendingCount > 0 ? '待独立过 ($pendingCount)' : '待独立过';

    final items = <(EduDrawerTab, String, int)>[
      (EduDrawerTab.bookshelf, '书架', 2),
      (EduDrawerTab.pending, pendingLabel, 4),
      (EduDrawerTab.chats, '对话', 2),
    ];

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: ShapeDecoration(
        color: trackColor,
        shape: StadiumBorder(side: BorderSide(color: hairline, width: 0.5)),
      ),
      child: Row(
        children: [
          for (final (tab, label, flex) in items)
            Expanded(
              flex: flex,
              child: _StudioTabPill(
                key: ValueKey('edu-drawer-tab-${tab.name}'),
                label: label,
                selected: tab == selected,
                accentDot: tab == EduDrawerTab.pending && pendingCount > 0 && tab != selected,
                onTap: () => onSelect(tab),
              ),
            ),
        ],
      ),
    );
  }
}

class _StudioTabPill extends StatelessWidget {
  const _StudioTabPill({
    super.key,
    required this.label,
    required this.selected,
    required this.accentDot,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool accentDot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = _dshColors(context);
    final dark = theme.brightness == Brightness.dark;
    final duration = AppMotion.of(context, AppMotion.quick);
    final activeBg = dark ? Colors.white.withValues(alpha: 0.16) : Colors.white;

    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: AnimatedContainer(
            duration: duration,
            curve: AppMotion.std,
            constraints: const BoxConstraints(minHeight: 30),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: ShapeDecoration(
              color: selected ? activeBg : Colors.transparent,
              shape: const StadiumBorder(),
              shadows: selected && !dark
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.07),
                        blurRadius: 5,
                        offset: const Offset(0, 1),
                      ),
                    ]
                  : null,
            ),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (accentDot) ...[
                      Container(
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(color: colors.warning, shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 4),
                    ],
                    Text(
                      label,
                      maxLines: 1,
                      softWrap: false,
                      style: AppType.tabular(
                        theme.textTheme.labelMedium!.copyWith(
                          fontSize: 12.5,
                          height: 1.2,
                          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                          color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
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
  }
}

// ── Compact top action bar ───────────────────────────────────────────────────

class _TopActionBar extends StatelessWidget {
  const _TopActionBar({
    required this.onImportMaterial,
    required this.onBatchImport,
    required this.onAddSubject,
    required this.viewMode,
    required this.onToggleViewMode,
  });

  final VoidCallback? onImportMaterial;
  final VoidCallback? onBatchImport;
  final VoidCallback? onAddSubject;
  final EduBookshelfViewMode viewMode;
  final VoidCallback onToggleViewMode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final surfaces = DshSurfaces.maybeOf(context);
    final importFill = scheme.primary.withValues(alpha: dark ? 0.17 : 0.10);
    final importBorder = scheme.primary.withValues(alpha: dark ? 0.30 : 0.22);
    final secondaryFill = surfaces?.pill.fill ?? (dark ? Colors.white.withValues(alpha: 0.06) : Colors.white.withValues(alpha: 0.65));
    final secondaryBorder = surfaces?.pill.hairline ?? scheme.onSurface.withValues(alpha: dark ? 0.09 : 0.08);
    final importTap = feelTap(onImportMaterial);
    final addSubjectTap = feelTap(onAddSubject);

    return Row(
      children: [
        Expanded(
          child: Semantics(
            button: true,
            label: '导入卷子/课件',
            onTap: importTap,
            excludeSemantics: true,
            child: Pressable(
              scale: 0.985,
              enabled: importTap != null,
              behavior: HitTestBehavior.translucent,
              child: Material(
                color: importFill,
                shape: AppShape.outlined(importBorder, radius: AppShape.sm, width: 0.6),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const ValueKey('edu-drawer-import-material'),
                  onTap: importTap,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 34),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(AppIcons.add, size: 15, color: scheme.primary),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              '导入卷子/课件',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: scheme.primary,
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
          ),
        ),
        if (onBatchImport case final batchTap?) ...[
          const SizedBox(width: 6),
          EduBookshelfBatchImportButton(onTap: batchTap),
        ],
        const SizedBox(width: 6),
        Tooltip(
          message: '新科目',
          child: Semantics(
            button: true,
            label: '新科目',
            onTap: addSubjectTap,
            excludeSemantics: true,
            child: Pressable(
              scale: 0.95,
              enabled: addSubjectTap != null,
              behavior: HitTestBehavior.translucent,
              child: Material(
                color: secondaryFill,
                shape: AppShape.outlined(secondaryBorder, radius: AppShape.sm, width: 0.6),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const ValueKey('edu-drawer-add-subject'),
                  onTap: addSubjectTap,
                  child: SizedBox(
                    width: 34,
                    height: 34,
                    child: Center(
                      child: Icon(AppIcons.newFolder, size: 17, color: scheme.onSurfaceVariant),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        EduBookshelfViewToggleButton(mode: viewMode, onToggle: onToggleViewMode),
      ],
    );
  }
}

// ── Expandable Subject Book Card ─────────────────────────────────────────────

class _SubjectBookCard extends StatelessWidget {
  const _SubjectBookCard({
    super.key,
    required this.subject,
    required this.expanded,
    required this.viewMode,
    required this.selectingMaterials,
    required this.canManageMaterials,
    required this.canManageSubject,
    required this.canRenameSubject,
    required this.canArchiveSubject,
    required this.canBatchImportSubject,
    required this.isMaterialSelected,
    required this.onToggle,
    required this.onSubjectAction,
    required this.onImportMaterial,
    required this.onOpenMaterial,
    required this.onToggleMaterialSelection,
    required this.onMaterialAction,
    required this.onOpenBoard,
    required this.onOpenLedgerItem,
    required this.onStartRetest,
  });

  final EduDrawerSubjectGroup subject;
  final bool expanded;
  final EduBookshelfViewMode viewMode;
  final bool selectingMaterials;
  final bool canManageMaterials;
  final bool canManageSubject;
  final bool canRenameSubject;
  final bool canArchiveSubject;
  final bool canBatchImportSubject;
  final bool Function(String materialId) isMaterialSelected;
  final VoidCallback onToggle;
  final ValueChanged<EduSubjectAction> onSubjectAction;
  final VoidCallback? onImportMaterial;
  final ValueChanged<EduDrawerMaterialItem>? onOpenMaterial;
  final ValueChanged<String> onToggleMaterialSelection;
  final void Function(EduDrawerMaterialItem material, EduMaterialAction action) onMaterialAction;
  final ValueChanged<EduDrawerBoardItem>? onOpenBoard;
  final ValueChanged<StudyLedgerItem>? onOpenLedgerItem;
  final ValueChanged<EduDrawerSubjectGroup>? onStartRetest;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = _dshColors(context);
    final dark = theme.brightness == Brightness.dark;
    final surfaces = DshSurfaces.maybeOf(context);
    final spine = _spineColorFor(context, subject);

    final baseFill =
        surfaces?.card.fill ?? (dark ? Colors.white.withValues(alpha: 0.055) : Colors.white.withValues(alpha: 0.78));
    final cardFill = Color.alphaBlend(
      spine.withValues(alpha: expanded ? (dark ? 0.075 : 0.04) : (dark ? 0.025 : 0.012)),
      baseFill,
    );
    final borderColor = expanded
        ? spine.withValues(alpha: dark ? 0.34 : 0.26)
        : (surfaces?.card.hairline ?? scheme.onSurface.withValues(alpha: dark ? 0.08 : 0.07));
    final duration = AppMotion.of(context, AppMotion.quick);

    return AnimatedContainer(
      duration: duration,
      curve: AppMotion.std,
      decoration: ShapeDecoration(
        color: cardFill,
        shape: AppShape.outlined(borderColor, radius: AppShape.md, width: expanded ? 0.8 : 0.5),
      ),
      child: Material(
        type: MaterialType.transparency,
        shape: Squircle.border(AppShape.md),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            // Full-height notebook cloth spine along the left edge.
            Positioned.directional(
              textDirection: Directionality.of(context),
              start: 0,
              top: 0,
              bottom: 0,
              width: 4,
              child: AnimatedContainer(
                key: ValueKey('edu-subject-spine-${subject.id}'),
                duration: duration,
                color: expanded ? spine : spine.withValues(alpha: 0.76),
              ),
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _SubjectCardHeader(
                    subject: subject,
                    expanded: expanded,
                    spineColor: spine,
                    showManageMenu: canManageSubject && !selectingMaterials,
                    canRename: canRenameSubject,
                    canArchive: canArchiveSubject,
                    canBatchImport: canBatchImportSubject,
                    onToggle: onToggle,
                    onSubjectAction: onSubjectAction,
                    onStartRetest: onStartRetest,
                  ),
                  ExpandReveal(
                    open: expanded,
                    child: Builder(
                      builder: (_) => _SubjectCardBody(
                        subject: subject,
                        spineColor: spine,
                        dividerColor: colors.textDisabled.withValues(alpha: dark ? 0.18 : 0.22),
                        viewMode: viewMode,
                        selectingMaterials: selectingMaterials,
                        canManageMaterials: canManageMaterials,
                        isMaterialSelected: isMaterialSelected,
                        onImportMaterial: onImportMaterial,
                        onOpenMaterial: onOpenMaterial,
                        onToggleMaterialSelection: onToggleMaterialSelection,
                        onMaterialAction: onMaterialAction,
                        onOpenBoard: onOpenBoard,
                        onOpenLedgerItem: onOpenLedgerItem,
                      ),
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

class _SubjectCardHeader extends StatelessWidget {
  const _SubjectCardHeader({
    required this.subject,
    required this.expanded,
    required this.spineColor,
    required this.showManageMenu,
    required this.canRename,
    required this.canArchive,
    required this.canBatchImport,
    required this.onToggle,
    required this.onSubjectAction,
    required this.onStartRetest,
  });

  final EduDrawerSubjectGroup subject;
  final bool expanded;
  final Color spineColor;
  final bool showManageMenu;
  final bool canRename;
  final bool canArchive;
  final bool canBatchImport;
  final VoidCallback onToggle;
  final ValueChanged<EduSubjectAction> onSubjectAction;
  final ValueChanged<EduDrawerSubjectGroup>? onStartRetest;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = _dshColors(context);
    final pending = subject.pendingCount;
    final examDays = subject.daysUntilExam;
    final retest = subject.dueRetestCount;

    final semanticParts = <String>[
      subject.name,
      if (examDays != null) _examPillStyle(context, examDays).$1,
      if (retest > 0) '$retest 题待复测',
      if (pending > 0) '$pending 题待独立过',
    ];

    return EduSubjectHeaderShell(
      subjectId: subject.id,
      subjectName: subject.name,
      showManageMenu: showManageMenu,
      canRename: canRename,
      canArchive: canArchive,
      canBatchImport: canBatchImport,
      onAction: onSubjectAction,
      builder: (context, longPress) => Semantics(
        button: true,
        expanded: expanded,
        label: semanticParts.join('，'),
        onTap: onToggle,
        onLongPress: longPress,
        child: InkWell(
          key: ValueKey('edu-subject-header-${subject.id}'),
          onTap: onToggle,
          onLongPress: longPress,
          enableFeedback: longPress == null,
          child: Padding(
            padding: EdgeInsets.fromLTRB(10, 9, showManageMenu ? 2 : 8, 9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        subject.name,
                        key: ValueKey('ledger-subject-${subject.name}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontSize: 14.5,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    AnimatedRotation(
                      turns: expanded ? 0 : -0.25,
                      duration: AppMotion.of(context, AppMotion.collapse),
                      curve: AppMotion.collapseCurve,
                      child: Icon(AppIcons.expand, size: 16, color: colors.textTertiary),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (examDays != null) _ExamCountdownPill(subjectId: subject.id, days: examDays),
                    if (retest > 0)
                      _DueRetestPill(
                        key: ValueKey('edu-subject-retest-${subject.id}'),
                        count: retest,
                        onTap: onStartRetest == null ? null : () => onStartRetest!(subject),
                      ),
                    _SubjectSummaryLabel(subject: subject, spineColor: spineColor),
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

class _ExamCountdownPill extends StatelessWidget {
  const _ExamCountdownPill({required this.subjectId, required this.days});

  final String subjectId;
  final int days;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (label, bg, fg) = _examPillStyle(context, days);
    return Container(
      key: ValueKey('edu-subject-exam-$subjectId'),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: ShapeDecoration(color: bg, shape: const StadiumBorder()),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(AppIcons.calendar, size: 11, color: fg),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.tabular(
                theme.textTheme.labelSmall!.copyWith(
                  fontSize: 11,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DueRetestPill extends StatelessWidget {
  const _DueRetestPill({super.key, required this.count, this.onTap});

  final int count;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = _dshColors(context);
    final label = '$count 题待复测';
    final tap = feelTap(onTap);

    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: ShapeDecoration(color: colors.warningContainer, shape: const StadiumBorder()),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(AppIcons.refresh, size: 11, color: colors.onWarningContainer),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.tabular(
                theme.textTheme.labelSmall!.copyWith(
                  fontSize: 11,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                  color: colors.onWarningContainer,
                ),
              ),
            ),
          ),
        ],
      ),
    );

    if (tap == null) return pill;
    return Material(
      type: MaterialType.transparency,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(onTap: tap, child: pill),
    );
  }
}

class _SubjectSummaryLabel extends StatelessWidget {
  const _SubjectSummaryLabel({required this.subject, required this.spineColor});

  final EduDrawerSubjectGroup subject;
  final Color spineColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = _dshColors(context);
    final pending = subject.pendingCount;
    final String text;
    final Color color;
    if (pending > 0) {
      text = '$pending 题待独立过';
      color = colors.textTertiary;
    } else if (subject.ledgerItems.isNotEmpty) {
      text = '✓ 已全部独立过';
      color = colors.success;
    } else if (subject.materials.isNotEmpty || subject.boards.isNotEmpty) {
      final parts = <String>[
        if (subject.materials.isNotEmpty) '${subject.materials.length} 份资料',
        if (subject.boards.isNotEmpty) '${subject.boards.length} 块白板',
      ];
      text = parts.join(' · ');
      color = colors.textTertiary;
    } else {
      text = '新科目 · 待添资料';
      color = colors.textTertiary;
    }

    return Text(
      text,
      key: ValueKey('edu-subject-pending-${subject.id}'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppType.tabular(
        theme.textTheme.bodySmall!.copyWith(fontSize: 11.5, height: 1.25, color: color),
      ),
    );
  }
}

// ── Expanded Subject Body: Materials + Boards + Ledger Items ─────────────────

class _SubjectCardBody extends StatelessWidget {
  const _SubjectCardBody({
    required this.subject,
    required this.spineColor,
    required this.dividerColor,
    required this.viewMode,
    required this.selectingMaterials,
    required this.canManageMaterials,
    required this.isMaterialSelected,
    required this.onImportMaterial,
    required this.onOpenMaterial,
    required this.onToggleMaterialSelection,
    required this.onMaterialAction,
    required this.onOpenBoard,
    required this.onOpenLedgerItem,
  });

  final EduDrawerSubjectGroup subject;
  final Color spineColor;
  final Color dividerColor;
  final EduBookshelfViewMode viewMode;
  final bool selectingMaterials;
  final bool canManageMaterials;
  final bool Function(String materialId) isMaterialSelected;
  final VoidCallback? onImportMaterial;
  final ValueChanged<EduDrawerMaterialItem>? onOpenMaterial;
  final ValueChanged<String> onToggleMaterialSelection;
  final void Function(EduDrawerMaterialItem material, EduMaterialAction action) onMaterialAction;
  final ValueChanged<EduDrawerBoardItem>? onOpenBoard;
  final ValueChanged<StudyLedgerItem>? onOpenLedgerItem;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = _dshColors(context);
    final scheme = theme.colorScheme;

    if (subject.isEmptyContent) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Divider(height: 1, thickness: 0.5, indent: 10, endIndent: 10, color: dividerColor),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '还没有导入资料或题单',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                  ),
                ),
                if (onImportMaterial != null) ...[
                  const SizedBox(width: 6),
                  GestureDetector(
                    onTap: feelTap(onImportMaterial),
                    child: Text(
                      '去导入',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Divider(height: 1, thickness: 0.5, indent: 10, endIndent: 10, color: dividerColor),
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 8, 0, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (subject.materials.isNotEmpty) ...[
                _SectionEyebrow(icon: AppIcons.document, label: '卷子与课件', count: subject.materials.length),
                const SizedBox(height: 5),
                if (viewMode == EduBookshelfViewMode.grid)
                  EduMaterialGrid(
                    key: ValueKey('edu-bookshelf-material-grid-${subject.id}'),
                    tiles: [
                      for (final material in subject.materials)
                        EduMaterialGridTile(
                          materialId: material.id,
                          fileName: material.fileName,
                          meta: _materialMeta(material),
                          spineColor: spineColor,
                          selecting: selectingMaterials,
                          selected: isMaterialSelected(material.id),
                          canManage: canManageMaterials,
                          onTap: selectingMaterials
                              ? () => onToggleMaterialSelection(material.id)
                              : (onOpenMaterial == null ? null : () => onOpenMaterial!(material)),
                          onAction: canManageMaterials
                              ? (action) => onMaterialAction(material, action)
                              : null,
                        ),
                    ],
                  )
                else
                  HorizontalEdgeFade(
                    key: ValueKey('edu-bookshelf-material-list-${subject.id}'),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Row(
                        children: [
                          for (var i = 0; i < subject.materials.length; i++) ...[
                            if (i > 0) const SizedBox(width: 6),
                            _MaterialChip(
                              material: subject.materials[i],
                              spineColor: spineColor,
                              selecting: selectingMaterials,
                              selected: isMaterialSelected(subject.materials[i].id),
                              canManage: canManageMaterials,
                              onTap: selectingMaterials
                                  ? () => onToggleMaterialSelection(subject.materials[i].id)
                                  : (onOpenMaterial == null ? null : () => onOpenMaterial!(subject.materials[i])),
                              onAction: canManageMaterials
                                  ? (action) => onMaterialAction(subject.materials[i], action)
                                  : null,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
              ],
              if (subject.boards.isNotEmpty) ...[
                if (subject.materials.isNotEmpty) const SizedBox(height: 10),
                _SectionEyebrow(icon: AppIcons.write, label: '白板笔记', count: subject.boards.length),
                const SizedBox(height: 3),
                for (final board in subject.boards)
                  _BoardSnapshotRow(
                    board: board,
                    spineColor: spineColor,
                    onTap: onOpenBoard == null ? null : () => onOpenBoard!(board),
                  ),
              ],
              if (subject.ledgerItems.isNotEmpty) ...[
                if (subject.materials.isNotEmpty || subject.boards.isNotEmpty) const SizedBox(height: 10),
                _SectionEyebrow(icon: AppIcons.todo, label: '题目账本', count: subject.ledgerItems.length),
                const SizedBox(height: 2),
                for (final item in subject.ledgerItems)
                  _LedgerItemRow(
                    rowKey: ValueKey('edu-ledger-item-${item.key}'),
                    badgeKey: ValueKey('edu-ledger-badge-${item.key}'),
                    compatRowKey: ValueKey('ledger-item-${item.key}'),
                    compatBadgeKey: ValueKey('ledger-badge-${item.key}'),
                    item: item,
                    onTap: onOpenLedgerItem == null ? null : () => onOpenLedgerItem!(item),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _SectionEyebrow extends StatelessWidget {
  const _SectionEyebrow({required this.icon, required this.label, required this.count});

  final IconData icon;
  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = _dshColors(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          Icon(icon, size: 12, color: colors.textTertiary),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: colors.textTertiary,
                letterSpacing: 0.2,
              ),
            ),
          ),
          Text(
            '$count',
            style: AppType.tabular(
              theme.textTheme.labelSmall!.copyWith(fontSize: 11, color: colors.textTertiary),
            ),
          ),
        ],
      ),
    );
  }
}

class _MaterialChip extends StatelessWidget {
  const _MaterialChip({
    required this.material,
    required this.spineColor,
    required this.selecting,
    required this.selected,
    required this.canManage,
    required this.onTap,
    required this.onAction,
  });

  final EduDrawerMaterialItem material;
  final Color spineColor;
  final bool selecting;
  final bool selected;
  final bool canManage;
  final VoidCallback? onTap;
  final ValueChanged<EduMaterialAction>? onAction;

  @override
  Widget build(BuildContext context) => EduMaterialChipShell(
    materialId: material.id,
    fileName: material.fileName,
    meta: _materialMeta(material),
    icon: _materialIconFor(material.fileName),
    spineColor: spineColor,
    selecting: selecting,
    selected: selected,
    canManage: canManage,
    onTap: onTap,
    onAction: onAction,
  );
}

class _BoardSnapshotRow extends StatelessWidget {
  const _BoardSnapshotRow({
    required this.board,
    required this.spineColor,
    required this.onTap,
  });

  final EduDrawerBoardItem board;
  final Color spineColor;
  final VoidCallback? onTap;

  static String? _sourceExt(String? fileName) {
    if (fileName == null) return null;
    final base = fileName.trim().split(RegExp(r'[/\\]')).last;
    final dot = base.lastIndexOf('.');
    if (dot <= 0 || dot >= base.length - 1) return null;
    final ext = base.substring(dot + 1).trim();
    if (ext.isEmpty || ext.length > 5) return null;
    return ext.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = _dshColors(context);
    final dark = theme.brightness == Brightness.dark;
    final tap = feelTap(onTap);
    final summary = board.summary?.trim();
    final hasSummary = summary != null && summary.isNotEmpty;
    final sourceFile = board.sourceFileName?.trim();
    final hasSource = sourceFile != null && sourceFile.isNotEmpty;
    final timeLabel = board.updatedAtLabel?.trim();
    final hasTime = timeLabel != null && timeLabel.isNotEmpty;
    final hasRichMeta =
        hasSummary || hasSource || board.labLabels.isNotEmpty || board.hasPartialProgress || hasTime;
    final stepLabel = board.hasPartialProgress
        ? '已讲 ${board.revealedCount}/${board.stepCount}步'
        : '${board.stepCount}步';
    final semanticParts = <String>[
      board.title,
      if (hasSummary) summary,
      stepLabel,
      if (board.inkCount > 0) '${board.inkCount} 笔手写',
      if (board.labLabels.isNotEmpty) board.labLabels.first,
      if (hasSource) sourceFile,
      if (hasTime) timeLabel,
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      child: Semantics(
        button: tap != null,
        label: semanticParts.join('，'),
        onTap: tap,
        excludeSemantics: true,
        child: Pressable(
          scale: 0.985,
          enabled: tap != null,
          behavior: HitTestBehavior.translucent,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: ValueKey('edu-board-${board.rowKey}'),
              onTap: tap,
              customBorder: Squircle.border(AppShape.sm),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: hasRichMeta ? 46 : 38),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6, vertical: hasRichMeta ? 7 : 6),
                  child: Row(
                    crossAxisAlignment: hasRichMeta ? CrossAxisAlignment.start : CrossAxisAlignment.center,
                    children: [
                      Padding(
                        padding: EdgeInsets.only(top: hasRichMeta ? 1.5 : 0),
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: ShapeDecoration(
                            color: spineColor.withValues(alpha: dark ? 0.20 : 0.12),
                            shape: Squircle.border(AppShape.xs),
                          ),
                          child: Center(
                            child: Icon(AppIcons.write, size: 13, color: spineColor),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: hasRichMeta
                            ? Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          board.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.bodyMedium?.copyWith(
                                            fontSize: 13.5,
                                            height: 1.25,
                                            fontWeight: FontWeight.w500,
                                            color: scheme.onSurface,
                                          ),
                                        ),
                                      ),
                                      if (hasTime) ...[
                                        const SizedBox(width: 6),
                                        Text(
                                          timeLabel,
                                          key: ValueKey('edu-board-time-${board.rowKey}'),
                                          maxLines: 1,
                                          softWrap: false,
                                          style: AppType.tabular(
                                            theme.textTheme.labelSmall!.copyWith(
                                              fontSize: 10.5,
                                              color: colors.textTertiary,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  if (hasSummary) ...[
                                    const SizedBox(height: 2.5),
                                    Text(
                                      summary,
                                      key: ValueKey('edu-board-summary-${board.rowKey}'),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        fontSize: 11.5,
                                        height: 1.32,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 4.5),
                                  Wrap(
                                    spacing: 5,
                                    runSpacing: 4,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      _BoardMetaPill(
                                        key: ValueKey('edu-board-progress-${board.rowKey}'),
                                        label: stepLabel,
                                        bg: dark
                                            ? Colors.white.withValues(alpha: 0.08)
                                            : scheme.onSurface.withValues(alpha: 0.06),
                                        fg: colors.textTertiary,
                                      ),
                                      if (board.inkCount > 0)
                                        _BoardMetaPill(
                                          key: ValueKey('edu-board-ink-${board.rowKey}'),
                                          icon: AppIcons.edit,
                                          label: '${board.inkCount}笔',
                                          bg: spineColor.withValues(alpha: dark ? 0.20 : 0.12),
                                          fg: spineColor,
                                          bold: true,
                                        ),
                                      if (board.labLabels.isNotEmpty)
                                        _BoardMetaPill(
                                          key: ValueKey('edu-board-lab-${board.rowKey}'),
                                          icon: AppIcons.featured,
                                          label: board.labLabels.first,
                                          bg: colors.infoContainer.withValues(alpha: dark ? 0.55 : 0.85),
                                          fg: colors.onInfoContainer,
                                        ),
                                      if (hasSource)
                                        _BoardSourceBadge(
                                          key: ValueKey('edu-board-source-${board.rowKey}'),
                                          fileName: sourceFile,
                                          ext: _sourceExt(sourceFile),
                                          spineColor: spineColor,
                                        ),
                                    ],
                                  ),
                                ],
                              )
                            : Row(
                                children: [
                                  Expanded(
                                    flex: 3,
                                    child: Text(
                                      board.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyMedium?.copyWith(
                                        fontSize: 13.5,
                                        height: 1.3,
                                        color: scheme.onSurface,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    flex: 2,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            stepLabel,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: AppType.tabular(
                                              theme.textTheme.labelSmall!.copyWith(
                                                fontSize: 11,
                                                color: colors.textTertiary,
                                              ),
                                            ),
                                          ),
                                        ),
                                        if (board.inkCount > 0) ...[
                                          const SizedBox(width: 5),
                                          _BoardMetaPill(
                                            key: ValueKey('edu-board-ink-${board.rowKey}'),
                                            icon: AppIcons.edit,
                                            label: '${board.inkCount}笔',
                                            bg: spineColor.withValues(alpha: dark ? 0.20 : 0.12),
                                            fg: spineColor,
                                            bold: true,
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ],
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

class _BoardMetaPill extends StatelessWidget {
  const _BoardMetaPill({
    super.key,
    this.icon,
    required this.label,
    required this.bg,
    required this.fg,
    this.bold = false,
  });

  final IconData? icon;
  final String label;
  final Color bg;
  final Color fg;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.5),
      decoration: ShapeDecoration(color: bg, shape: const StadiumBorder()),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 10, color: fg),
            const SizedBox(width: 2.5),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.tabular(
                theme.textTheme.labelSmall!.copyWith(
                  fontSize: 10.5,
                  height: 1.15,
                  fontWeight: bold ? FontWeight.w600 : FontWeight.w500,
                  color: fg,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BoardSourceBadge extends StatelessWidget {
  const _BoardSourceBadge({
    super.key,
    required this.fileName,
    required this.ext,
    required this.spineColor,
  });

  final String fileName;
  final String? ext;
  final Color spineColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 168),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
        decoration: ShapeDecoration(
          color: dark ? Colors.white.withValues(alpha: 0.07) : scheme.onSurface.withValues(alpha: 0.055),
          shape: const StadiumBorder(),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(_materialIconFor(fileName), size: 10.5, color: spineColor),
            if (ext != null) ...[
              const SizedBox(width: 2.5),
              Text(
                ext!,
                maxLines: 1,
                softWrap: false,
                style: AppType.tabular(
                  theme.textTheme.labelSmall!.copyWith(
                    fontSize: 9.5,
                    height: 1.1,
                    fontWeight: FontWeight.w700,
                    color: spineColor,
                  ),
                ),
              ),
            ],
            const SizedBox(width: 3),
            Flexible(
              child: Text(
                fileName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 10.5,
                  height: 1.15,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LedgerItemRow extends StatelessWidget {
  const _LedgerItemRow({
    required this.rowKey,
    required this.badgeKey,
    this.compatRowKey,
    this.compatBadgeKey,
    required this.item,
    required this.onTap,
  });

  final Key rowKey;
  final Key badgeKey;
  final Key? compatRowKey;
  final Key? compatBadgeKey;
  final StudyLedgerItem item;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final badge = item.status.badge;
    final badgeColor = _statusBadgeColor(context, item.status);
    final tap = feelTap(onTap);
    Widget badgeWidget = Text(
      badge,
      key: badgeKey,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.end,
      style: theme.textTheme.bodySmall?.copyWith(
        fontSize: 12,
        color: badgeColor,
        fontWeight: item.status == StudyItemStatus.independentPass
            ? FontWeight.w600
            : FontWeight.w400,
      ),
    );
    if (compatBadgeKey != null) {
      badgeWidget = KeyedSubtree(key: compatBadgeKey, child: badgeWidget);
    }

    Widget inkWell = InkWell(
      key: rowKey,
      onTap: tap,
      customBorder: Squircle.border(AppShape.sm),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 38),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontSize: 13.5,
                    height: 1.35,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                flex: 2,
                child: badgeWidget,
              ),
            ],
          ),
        ),
      ),
    );
    if (compatRowKey != null) {
      inkWell = KeyedSubtree(key: compatRowKey, child: inkWell);
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Semantics(
        button: tap != null,
        label: '${item.title}，$badge',
        onTap: tap,
        excludeSemantics: true,
        child: Pressable(
          scale: 0.985,
          enabled: tap != null,
          behavior: HitTestBehavior.translucent,
          child: Material(
            type: MaterialType.transparency,
            child: inkWell,
          ),
        ),
      ),
    );
  }
}

// ── 「待独立过」 Tab: zero-clutter pending / due-retest view ───────────────────

class _PendingMicroRetestBanner extends StatelessWidget {
  const _PendingMicroRetestBanner({
    required this.totalPending,
    required this.totalDue,
    required this.onTap,
  });

  final int totalPending;
  final int totalDue;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final subtitle = [
      if (totalDue > 0) '$totalDue 题到期复测',
      if (totalPending > 0) '$totalPending 题待独立过',
      '可核验题本地练，其余拟换题草稿',
    ].join(' · ');

    return Material(
      color: scheme.primaryContainer.withValues(alpha: dark ? 0.32 : 0.48),
      shape: AppShape.outlined(
        scheme.primary.withValues(alpha: dark ? 0.45 : 0.35),
        radius: AppShape.md,
        width: 0.8,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('edu-pending-micro-retest-cta'),
        onTap: () {
          Feel.tick();
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                alignment: Alignment.center,
                child: Icon(AppIcons.play, size: 16, color: scheme.primary),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '闭卷复测',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 11.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Icon(AppIcons.disclosure, size: 15, color: scheme.primary),
            ],
          ),
        ),
      ),
    );
  }
}

class _PendingSubjectSection extends StatelessWidget {
  const _PendingSubjectSection({
    required this.subject,
    required this.onOpenLedgerItem,
    required this.onStartRetest,
  });

  final EduDrawerSubjectGroup subject;
  final ValueChanged<StudyLedgerItem>? onOpenLedgerItem;
  final ValueChanged<EduDrawerSubjectGroup>? onStartRetest;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = _dshColors(context);
    final dark = theme.brightness == Brightness.dark;
    final surfaces = DshSurfaces.maybeOf(context);
    final spine = _spineColorFor(context, subject);
    final pendingItems = subject.pendingLedgerItems;
    final cardFill =
        surfaces?.card.fill ?? (dark ? Colors.white.withValues(alpha: 0.05) : Colors.white.withValues(alpha: 0.72));
    final hairline = surfaces?.card.hairline ?? scheme.onSurface.withValues(alpha: dark ? 0.08 : 0.07);

    return DecoratedBox(
      decoration: ShapeDecoration(
        color: cardFill,
        shape: AppShape.outlined(hairline, radius: AppShape.md, width: 0.5),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
              child: Row(
                children: [
                  Container(
                    width: 3,
                    height: 14,
                    decoration: BoxDecoration(color: spine, borderRadius: BorderRadius.circular(2)),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: KeyedSubtree(
                      key: ValueKey('ledger-subject-${subject.name}'),
                      child: Text(
                        subject.name,
                        key: ValueKey('edu-pending-subject-${subject.id}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (pendingItems.isNotEmpty)
                    Flexible(
                      flex: 0,
                      child: Text(
                        '${pendingItems.length} 题待独立过',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.tabular(
                          theme.textTheme.labelSmall!.copyWith(color: colors.textTertiary),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (subject.dueRetestCount > 0 || onStartRetest != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 2, 6, 4),
                child: _PendingRetestRow(
                  subject: subject,
                  onTap: onStartRetest == null ? null : () => onStartRetest!(subject),
                ),
              ),
            for (final item in pendingItems)
              _LedgerItemRow(
                rowKey: ValueKey('edu-pending-item-${item.key}'),
                badgeKey: ValueKey('edu-pending-badge-${item.key}'),
                compatRowKey: ValueKey('ledger-item-${item.key}'),
                compatBadgeKey: ValueKey('ledger-badge-${item.key}'),
                item: item,
                onTap: onOpenLedgerItem == null ? null : () => onOpenLedgerItem!(item),
              ),
          ],
        ),
      ),
    );
  }
}

class _PendingRetestRow extends StatelessWidget {
  const _PendingRetestRow({required this.subject, required this.onTap});

  final EduDrawerSubjectGroup subject;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = _dshColors(context);
    final tap = feelTap(onTap);
    final label = subject.dueRetestCount > 0 ? '${subject.dueRetestCount} 题待复测 · 拟换题草稿' : '拟换结构复测草稿';

    return Material(
      color: colors.warningContainer,
      shape: Squircle.border(AppShape.sm),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('edu-pending-retest-${subject.id}'),
        onTap: tap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            children: [
              Icon(AppIcons.refresh, size: 13, color: colors.onWarningContainer),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.tabular(
                    theme.textTheme.labelMedium!.copyWith(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: colors.onWarningContainer,
                    ),
                  ),
                ),
              ),
              if (tap != null) ...[
                const SizedBox(width: 4),
                Icon(AppIcons.disclosure, size: 13, color: colors.onWarningContainer),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ── Warm empty states ────────────────────────────────────────────────────────

class _BookshelfEmptyView extends StatelessWidget {
  const _BookshelfEmptyView({
    required this.onImportMaterial,
    required this.onTrySampleBoard,
  });

  final VoidCallback? onImportMaterial;
  final VoidCallback? onTrySampleBoard;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        key: const ValueKey('edu-bookshelf-empty'),
        physics: AppMotion.scrollPhysics(context),
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 20),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: (constraints.maxHeight - 36).clamp(0, double.infinity)),
          child: Center(
            child: _BookshelfEmptyCard(
              onImportMaterial: onImportMaterial,
              onTrySampleBoard: onTrySampleBoard,
            ),
          ),
        ),
      ),
    );
  }
}

class _BookshelfEmptyCard extends StatelessWidget {
  const _BookshelfEmptyCard({
    required this.onImportMaterial,
    required this.onTrySampleBoard,
  });

  final VoidCallback? onImportMaterial;
  final VoidCallback? onTrySampleBoard;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = _dshColors(context);
    final dark = theme.brightness == Brightness.dark;
    final surfaces = DshSurfaces.maybeOf(context);
    final cardBg = dark
        ? Colors.white.withValues(alpha: 0.045)
        : (surfaces?.card.fill ?? Colors.white.withValues(alpha: 0.72));
    final hairline = surfaces?.card.hairline ?? scheme.onSurface.withValues(alpha: dark ? 0.08 : 0.07);
    final importTap = feelTap(onImportMaterial);
    final sampleTap = feelTap(onTrySampleBoard);

    return DecoratedBox(
      decoration: ShapeDecoration(
        color: cardBg,
        shape: AppShape.outlined(hairline, radius: AppShape.lg, width: 0.6),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: ShapeDecoration(
                color: scheme.primary.withValues(alpha: dark ? 0.18 : 0.11),
                shape: Squircle.border(AppShape.md),
              ),
              child: Center(
                child: Icon(AppIcons.skill, size: 22, color: scheme.primary),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '把今天要学的摆上书桌',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              '导入一份卷子或课件，按科目收好题目账本与白板笔记，逐题独立过关。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.textTertiary,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: Pressable(
                scale: 0.985,
                enabled: importTap != null,
                behavior: HitTestBehavior.translucent,
                child: Material(
                  color: scheme.primary,
                  shape: Squircle.border(AppShape.sm),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: const ValueKey('edu-empty-import-cta'),
                    onTap: importTap,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 38),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(AppIcons.add, size: 15, color: scheme.onPrimary),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                '导入第一份资料',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: scheme.onPrimary,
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
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: Pressable(
                scale: 0.985,
                enabled: sampleTap != null,
                behavior: HitTestBehavior.translucent,
                child: Material(
                  color: Colors.transparent,
                  shape: AppShape.outlined(
                    scheme.onSurface.withValues(alpha: dark ? 0.16 : 0.12),
                    radius: AppShape.sm,
                    width: 0.7,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: const ValueKey('edu-empty-sample-board-cta'),
                    onTap: sampleTap,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 36),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(AppIcons.write, size: 15, color: scheme.onSurfaceVariant),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                '试试示例白板',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w500,
                                  color: scheme.onSurfaceVariant,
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
            ),
          ],
        ),
      ),
    );
  }
}

class _PendingAllClearView extends StatelessWidget {
  const _PendingAllClearView();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = _dshColors(context);
    final dark = theme.brightness == Brightness.dark;
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        key: const ValueKey('edu-pending-empty'),
        physics: AppMotion.scrollPhysics(context),
        padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: (constraints.maxHeight - 48).clamp(0, double.infinity)),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: ShapeDecoration(
                    color: colors.success.withValues(alpha: dark ? 0.18 : 0.12),
                    shape: const CircleBorder(),
                  ),
                  child: Center(
                    child: Icon(AppIcons.success, size: 22, color: colors.success),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '没有待独立过的题',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  '当前科目下的题目都已过关，可以回到书架继续新内容。',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.4),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
