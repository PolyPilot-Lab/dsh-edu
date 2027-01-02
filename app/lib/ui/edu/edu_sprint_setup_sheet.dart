// Multi-subject exam-review setup sheet & 6-tier duration selector for DSH-EDU.
// Supports subject switching, real exam-review durations (30 分钟 / 2 小时 / 6 小时 /
// 1 天 / 2 天 / 1 周), clear review-cycle phrasing for multi-day tiers, and clean
// handling for empty / 0-question subjects.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../edu/edu_bookshelf_model.dart';
import '../../edu/edu_exam_plan.dart';
import '../../edu/edu_exam_splitter.dart';
import '../../edu/edu_workspace_bridge.dart';
import '../../feel/feel.dart';
import '../../state/edu_exam_plan_state.dart';
import '../../state/edu_host_scope.dart';
import '../../state/sessions_state.dart' show currentSessionProvider;
import '../../state/study_ledger_state.dart';
import '../common/app_dialog.dart';
import '../common/app_sheet.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_exam_gauge_sheet.dart';

/// One real-value exam-review duration preset.
@immutable
class EduExamReviewDuration {
  const EduExamReviewDuration({
    required this.minutes,
    required this.label,
    required this.subtitle,
    required this.isCycle,
  });

  final int minutes;
  final String label;
  final String subtitle;

  /// True for multi-day / week review cycles (`>= 1 天`) where work is paced in
  /// stages rather than continuous uninterrupted answering.
  final bool isCycle;
}

/// The six real-value exam-review durations: 30 分钟, 2 小时, 6 小时, 1 天, 2 天, 1 周.
const List<EduExamReviewDuration> kEduExamReviewDurations = [
  EduExamReviewDuration(
    minutes: 30,
    label: '30 分钟',
    subtitle: '单次集中练习，优先巩固薄弱题',
    isCycle: false,
  ),
  EduExamReviewDuration(
    minutes: 120,
    label: '2 小时',
    subtitle: '单元梳理与逐题闭卷练习',
    isCycle: false,
  ),
  EduExamReviewDuration(
    minutes: 360,
    label: '6 小时',
    subtitle: '分块推进，覆盖重点章节',
    isCycle: false,
  ),
  EduExamReviewDuration(
    minutes: 1440,
    label: '1 天',
    subtitle: '按日分段推进，可随时暂停',
    isCycle: true,
  ),
  EduExamReviewDuration(
    minutes: 2880,
    label: '2 天',
    subtitle: '分两天完成整轮练习与复盘',
    isCycle: true,
  ),
  EduExamReviewDuration(
    minutes: 10080,
    label: '1 周',
    subtitle: '按周统筹考前复习，间隔复测',
    isCycle: true,
  ),
];

/// Formats a positive review duration in minutes into concise written Chinese
/// (`30 分钟`, `2 小时`, `6 小时`, `1 天`, `2 天`, `1 周`).
String formatEduReviewDurationLabel(int minutes) {
  if (minutes <= 0) return '0 分钟';
  if (minutes >= 10080 && minutes % 10080 == 0) return '${minutes ~/ 10080} 周';
  if (minutes >= 1440) {
    final days = minutes ~/ 1440;
    final remHours = (minutes % 1440) ~/ 60;
    final remMins = minutes % 60;
    return [
      '$days 天',
      if (remHours > 0) '$remHours 小时',
      if (remMins > 0) '$remMins 分钟',
    ].join(' ');
  }
  if (minutes >= 60) {
    final hours = minutes ~/ 60;
    final remMins = minutes % 60;
    return remMins > 0 ? '$hours 小时 $remMins 分钟' : '$hours 小时';
  }
  return '$minutes 分钟';
}

/// Builds a clear, formal Chinese draft when no extracted questions exist yet for
/// the selected subject (or bookshelf).
String buildEduReviewFallbackPrompt({
  String? subjectName,
  required int minutes,
}) {
  final cleanSubject = subjectName?.trim() ?? '';
  final duration = formatEduReviewDurationLabel(minutes);
  final isCycle = minutes >= 1440;
  final subjectPart = cleanSubject.isEmpty ? '' : '科目：$cleanSubject，';
  if (isCycle) {
    return '考前复习（$subjectPart计划周期：$duration，分阶段推进）：请先按重点章节与薄弱题型规划复习顺序，先出第 1 题闭卷复测，暂不提供答案。';
  }
  return '考前复习（$subjectPart计划时长：$duration）：请先围绕核心考点与薄弱题型逐题闭卷复测，先出第 1 题，暂不提供答案。';
}

/// Candidate subject shown inside [EduSprintSetupSheet].
@immutable
class EduSprintSubjectOption {
  const EduSprintSubjectOption({
    required this.id,
    required this.displayName,
    required this.ledgerSubject,
    required this.questions,
    this.weakQuestionIds = const {},
    this.passedQuestionIds = const {},
    this.pendingCount = 0,
    this.dueRetestCount = 0,
    this.daysUntilExam,
    this.examDateIso,
    this.materials = const [],
    this.examRoute,
  });

  final String id;
  final String displayName;
  final String ledgerSubject;
  final List<EduParsedQuestion> questions;
  final Set<String> weakQuestionIds;
  final Set<String> passedQuestionIds;
  final int pendingCount;
  final int dueRetestCount;
  final int? daysUntilExam;
  final String? examDateIso;
  final List<EduMaterialRecord> materials;
  final EduCramRoutePlan? examRoute;

  int get totalQuestions => questions.length;
  bool get hasQuestions => questions.isNotEmpty;

  /// Returns a derived option whose question queue is prioritized according to
  /// [plan] (`includedBlocks` in dependency-closed ROI order).
  EduSprintSubjectOption applyExamPlan(EduExamPlanResult plan) {
    final ordered = plan.route.reviewQueue(questions);
    final orderedIds = {for (final q in ordered) q.id};
    return EduSprintSubjectOption(
      id: id,
      displayName: displayName,
      ledgerSubject: ledgerSubject,
      questions: ordered,
      examRoute: plan.route,
      weakQuestionIds: Set<String>.unmodifiable(weakQuestionIds.intersection(orderedIds)),
      passedQuestionIds: Set<String>.unmodifiable(passedQuestionIds.intersection(orderedIds)),
      pendingCount: pendingCount,
      dueRetestCount: dueRetestCount,
      daysUntilExam: daysUntilExam,
      examDateIso: examDateIso,
      materials: materials,
    );
  }

  /// A route option is already budgeted for its card. Only ordinary sprints
  /// need ledger triage and the two-thirds first-pass cap.
  List<EduParsedQuestion> planQueue(int minutes) {
    if (examRoute != null || questions.isEmpty) return questions;
    final effectiveMinutes = minutes < 1 ? 30 : minutes;
    final planned = planExamSprint(
      questions: questions,
      minutes: effectiveMinutes,
      assistedOrWrongIds: weakQuestionIds,
      passedIds: passedQuestionIds,
    );
    return planned.isNotEmpty ? planned : <EduParsedQuestion>[questions.first];
  }

  int plannedQuestionCount(int minutes) => planQueue(minutes).length;

  int plannedWeakCount(int minutes) =>
      planQueue(minutes).where((q) => weakQuestionIds.contains(q.id)).length;
}

/// Selection returned by [showEduSprintSetupSheet].
@immutable
class EduSprintSetupChoice {
  const EduSprintSetupChoice({
    required this.subject,
    required this.minutes,
    this.examPlan,
  });

  /// Selected subject option, or `null` when the bookshelf has no subjects yet.
  final EduSprintSubjectOption? subject;

  /// Real selected review duration in minutes (`30`, `120`, `360`, `1440`, `2880`, `10080`).
  final int minutes;

  /// Optional prioritized cram route applied via [EduExamGaugeSheet].
  final EduExamPlanResult? examPlan;
}

Map<String, StudyLedgerItem> _ledgerLookup(StudyLedger ledger) {
  final byKey = <String, StudyLedgerItem>{
    for (final item in ledger.items) item.key: item,
  };
  for (final item in ledger.items) {
    final original = item.variantOf;
    if (original != null &&
        item.status == StudyItemStatus.independentPass &&
        !item.assisted &&
        !item.seenAnswer) {
      byKey.putIfAbsent(original, () => item);
    }
  }
  return byKey;
}

bool _isWeakLedgerItem(StudyLedgerItem item) =>
    item.assisted ||
    item.seenAnswer ||
    item.status == StudyItemStatus.viewed ||
    item.status == StudyItemStatus.assistedOrGap ||
    item.status == StudyItemStatus.needsReview;

List<EduParsedQuestion> _fallbackQuestionsFromPending(List<StudyLedgerItem> pending) => [
  for (var i = 0; i < pending.length; i++)
    EduParsedQuestion(
      id: pending[i].key,
      ledgerKey: pending[i].key,
      numberLabel: '${i + 1}',
      // Free-form notes and source references may contain the worked answer.
      stem: '请围绕「${pending[i].key}」出一道换结构新题，暂不提供提示与答案，等我闭卷作答后再核验。',
      sourceFile: '学习账本',
      pageLabel: '待独立过',
      topic: pending[i].subject,
      difficulty: 2,
      answerStatus: EduAnswerStatus.missingSource,
    ),
];

/// Builds all non-archived subjects (including 0-question subjects so learners
/// can switch freely and see clear empty-state guidance) plus ledger-only subjects.
List<EduSprintSubjectOption> buildEduSprintSubjectOptions({
  required EduBookshelfState bookshelf,
  required StudyLedger ledger,
  DateTime? now,
}) {
  final effectiveNow = now ?? DateTime.now();
  final byKey = _ledgerLookup(ledger);
  final archivedNorms = <String>{
    for (final book in bookshelf.archivedBooks) ...[
      book.normalizedName,
      if (book.ledgerSubject != null) normalizeEduSubjectName(book.effectiveLedgerSubject),
    ],
  }..removeWhere((n) => n.isEmpty);

  final options = <EduSprintSubjectOption>[];
  final coveredSubjectNorms = <String>{};

  for (final book in bookshelf.activeBooks) {
    final matchKeys = <String>{
      book.normalizedName,
      if (book.ledgerSubject != null) normalizeEduSubjectName(book.effectiveLedgerSubject),
    }..removeWhere((n) => n.isEmpty);
    coveredSubjectNorms.addAll(matchKeys);

    final pendingForBook = <StudyLedgerItem>[];
    var dueCount = 0;
    for (final item in ledger.items) {
      final norm = normalizeEduSubjectName(item.subject);
      if (!matchKeys.contains(norm)) continue;
      if (item.status.pending) pendingForBook.add(item);
      if (item.isDueForRetest(effectiveNow)) dueCount++;
    }

    final parsedQuestions = eduSprintQuestionsForBook(book);
    final questions = parsedQuestions.isNotEmpty
        ? parsedQuestions
        : _fallbackQuestionsFromPending(pendingForBook);

    final ledgerSubject = book.effectiveLedgerSubject;
    final weakIds = <String>{};
    final passedIds = <String>{};
    for (final q in questions) {
      final item = byKey[eduLedgerKeyForQuestion(subject: ledgerSubject, question: q)];
      if (item == null) continue;
      if (_isWeakLedgerItem(item)) {
        weakIds.add(q.id);
        passedIds.remove(q.id);
      } else if (item.status == StudyItemStatus.independentPass) {
        passedIds.add(q.id);
      }
    }

    options.add(
      EduSprintSubjectOption(
        id: book.id,
        displayName: book.name,
        ledgerSubject: ledgerSubject,
        questions: List<EduParsedQuestion>.unmodifiable(questions),
        weakQuestionIds: Set<String>.unmodifiable(weakIds),
        passedQuestionIds: Set<String>.unmodifiable(passedIds),
        pendingCount: pendingForBook.length,
        dueRetestCount: dueCount,
        daysUntilExam: book.daysUntilExam(effectiveNow),
        examDateIso: book.examDateIso,
        materials: book.materials,
      ),
    );
  }

  // Include non-archived ledger-only subjects with pending work.
  final ledgerOnlyPending = <String, List<StudyLedgerItem>>{};
  for (final item in ledger.pendingItems) {
    final norm = normalizeEduSubjectName(item.subject);
    if (norm.isEmpty || archivedNorms.contains(norm) || coveredSubjectNorms.contains(norm)) {
      continue;
    }
    ledgerOnlyPending.putIfAbsent(item.subject, () => <StudyLedgerItem>[]).add(item);
  }
  for (final entry in ledgerOnlyPending.entries) {
    final subjectName = entry.key;
    final pending = entry.value;
    final questions = _fallbackQuestionsFromPending(pending);
    final weakIds = {
      for (final item in pending)
        if (_isWeakLedgerItem(item)) item.key,
    };
    final dueCount = pending.where((item) => item.isDueForRetest(effectiveNow)).length;
    options.add(
      EduSprintSubjectOption(
        id: 'ledger:$subjectName',
        displayName: subjectName,
        ledgerSubject: subjectName,
        questions: List<EduParsedQuestion>.unmodifiable(questions),
        weakQuestionIds: Set<String>.unmodifiable(weakIds),
        pendingCount: pending.length,
        dueRetestCount: dueCount,
      ),
    );
  }

  // Place subjects with questions ahead of 0-question subjects while keeping the
  // active subject first if it has questions (or first overall if none do).
  final activeId = bookshelf.activeSubjectId;
  options.sort((a, b) {
    final aActiveWithQ = a.id == activeId && a.hasQuestions;
    final bActiveWithQ = b.id == activeId && b.hasQuestions;
    if (aActiveWithQ != bActiveWithQ) return aActiveWithQ ? -1 : 1;
    if (a.hasQuestions != b.hasQuestions) return a.hasQuestions ? -1 : 1;
    if (a.id == activeId && b.id != activeId) return -1;
    if (b.id == activeId && a.id != activeId) return 1;
    return 0;
  });

  return List<EduSprintSubjectOption>.unmodifiable(options);
}

/// Opens the multi-subject Exam-Review Setup Sheet and returns the learner's choice.
Future<EduSprintSetupChoice?> showEduSprintSetupSheet(
  BuildContext context, {
  required List<EduSprintSubjectOption> options,
  String? initialSubjectId,
  bool Function()? isCurrent,
}) => showAppSheet<EduSprintSetupChoice>(
  context,
  isScrollControlled: true,
  builder: (sheetCtx) => EduSprintSetupSheet(
    options: options,
    initialSubjectId: initialSubjectId,
    isCurrent: isCurrent,
    onSelected: (choice) => Navigator.of(sheetCtx).pop(choice),
    onClose: () => Navigator.of(sheetCtx).pop(),
  ),
);

/// Multi-subject exam-review setup sheet presenting the six real-value review
/// durations (`30 分钟`, `2 小时`, `6 小时`, `1 天`, `2 天`, `1 周`), live subject
/// switching, and clear empty-state copy when no parsed questions exist yet.
class EduSprintSetupSheet extends StatefulWidget {
  const EduSprintSetupSheet({
    super.key,
    required this.options,
    required this.onSelected,
    this.initialSubjectId,
    this.onClose,
    this.isCurrent,
  });

  final List<EduSprintSubjectOption> options;
  final String? initialSubjectId;
  final ValueChanged<EduSprintSetupChoice> onSelected;
  final VoidCallback? onClose;
  final bool Function()? isCurrent;

  @override
  State<EduSprintSetupSheet> createState() => _EduSprintSetupSheetState();
}

class _EduSprintSetupSheetState extends State<EduSprintSetupSheet> {
  late int _selectedIndex;
  late final ProviderContainer? _container;
  late final bool Function() _originCurrent;
  int _request = 0;
  bool _saving = false;
  final _savedPlans = <String, EduExamPlan>{};
  final Map<String, EduExamPlanResult> _appliedPlansBySubjectId = <String, EduExamPlanResult>{};
  final Map<String, EduTopicPileSummary> _pileSummariesBySubjectId = <String, EduTopicPileSummary>{};

  @override
  void initState() {
    super.initState();
    final container = _container = _maybeContainer();
    final host = container?.read(eduHostScopeProvider);
    final session = container?.read(currentSessionProvider);
    final revision = container?.read(currentSessionProvider.notifier).selectionRevision;
    _originCurrent = () =>
        mounted &&
        ModalRoute.isCurrentOf(context) != false &&
        (widget.isCurrent?.call() ?? true) &&
        identical(container, _maybeContainer()) &&
        container?.read(eduHostScopeProvider) == host &&
        container?.read(currentSessionProvider) == session &&
        container?.read(currentSessionProvider.notifier).selectionRevision == revision;
    if (widget.options.isEmpty) {
      _selectedIndex = 0;
      return;
    }
    final activeIdx = widget.initialSubjectId == null
        ? -1
        : widget.options.indexWhere((o) => o.id == widget.initialSubjectId);
    if (activeIdx >= 0 && widget.options[activeIdx].hasQuestions) {
      _selectedIndex = activeIdx;
    } else {
      final firstWithQ = widget.options.indexWhere((o) => o.hasQuestions);
      _selectedIndex = firstWithQ >= 0 ? firstWithQ : (activeIdx >= 0 ? activeIdx : 0);
    }
  }

  @override
  void didUpdateWidget(covariant EduSprintSetupSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.options != widget.options) {
      _request++;
      _appliedPlansBySubjectId.clear();
      _savedPlans.clear();
      _pileSummariesBySubjectId.clear();
    }
  }

  EduSprintSubjectOption? get _selectedRaw =>
      widget.options.isEmpty ? null : widget.options[_selectedIndex.clamp(0, widget.options.length - 1)];

  EduExamPlanResult? get _selectedAppliedPlan {
    final raw = _selectedRaw;
    return raw == null ? null : _appliedPlansBySubjectId[raw.id];
  }

  EduSprintSubjectOption? get _selected {
    final raw = _selectedRaw;
    if (raw == null) return null;
    final plan = _appliedPlansBySubjectId[raw.id];
    return plan == null ? raw : raw.applyExamPlan(plan);
  }

  EduTopicPileSummary _pileSummaryFor(EduSprintSubjectOption option) => _pileSummariesBySubjectId.putIfAbsent(
    option.id,
    () => countExamTopicPiles(materials: option.materials, questions: option.questions),
  );

  ProviderContainer? _maybeContainer() {
    try {
      return ProviderScope.containerOf(context, listen: false);
    } on StateError {
      return null;
    }
  }

  Future<void> _openGaugePlanner(EduSprintSubjectOption rawOption) async {
    if (_saving || !_originCurrent()) return;
    Feel.tick();
    final request = ++_request;
    final container = _container;
    final ready = container?.read(eduExamPlanProvider.notifier).ready;
    bool current() =>
        request == _request &&
        _originCurrent() &&
        identical(ready, container?.read(eduExamPlanProvider.notifier).ready);
    if (ready != null) await ready;
    if (!mounted || !current()) return;
    final existingPersisted = container?.read(eduExamPlanProvider).planFor(rawOption.id);
    final seedPlan = existingPersisted ?? (container == null ? _savedPlans[rawOption.id] : null);

    final result = await showEduExamGaugeSheet(
      context,
      subjectId: rawOption.id,
      subjectName: rawOption.displayName,
      questions: rawOption.questions,
      materials: rawOption.materials,
      initialPlan: seedPlan,
      initialBudgetMinutes: seedPlan?.route?.totalBudgetMinutes ?? 120,
      examDateIso: rawOption.examDateIso,
      now: container?.read(eduExamPlanClockProvider)(),
    );
    if (result == null || !current()) return;
    if (rawOption.applyExamPlan(result).questions.isEmpty) {
      await _showPlanNotice(
        title: '路线未匹配到可练题目',
        content: '当前路线未匹配到可练题目，请调整考点归类或重新摸底。',
      );
      return;
    }
    final outcome = await _save(rawOption, result, seedPlan, current);
    if (!current()) return;
    if (outcome.conflicted) {
      await _handleRevisionConflict(rawOption.id);
      return;
    }
    final saved = outcome.saved;
    if (saved == null) return;

    setState(() {
      _savedPlans[rawOption.id] = saved;
      _appliedPlansBySubjectId[rawOption.id] = result;
      _pileSummariesBySubjectId[rawOption.id] = result.topicPiles;
    });
  }

  Future<({EduExamPlan? saved, bool conflicted})> _save(
    EduSprintSubjectOption option,
    EduExamPlanResult result,
    EduExamPlan? seed,
    bool Function() current,
  ) async {
    final plan = EduExamPlan(
      subjectId: option.id,
      subjectName: option.displayName,
      examDateIso: option.examDateIso ?? result.route.examDateIso,
      topicPiles: result.topicPiles,
      blocks: result.blocks,
      route: result.route,
      completedBlockIds: seed?.completedBlockIds ?? const {},
      planRevision: (seed?.planRevision ?? 0) + 1,
      updatedAt: '',
    );
    final controller = _container?.read(eduExamPlanProvider.notifier);
    if (controller == null) return (saved: plan, conflicted: false);
    _saving = true;
    try {
      while (current()) {
        try {
          final committed = await controller.confirmPlan(plan, seed: seed, isCurrent: current);
          if (committed != null) return (saved: committed, conflicted: false);
          return (saved: null, conflicted: current());
        } on Exception {
          if (!mounted || !current()) return (saved: null, conflicted: false);
          final retry = await showAppDialog<bool>(
            context: context,
            builder: (dialog) => AlertDialog(
              title: const Text('路线保存失败'),
              content: const Text('本次调整尚未应用。要重新保存吗？'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('取消')),
                FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('重试')),
              ],
            ),
          );
          if (retry != true) return (saved: null, conflicted: false);
        }
      }
      return (saved: null, conflicted: false);
    } finally {
      _saving = false;
    }
  }

  Future<void> _handleRevisionConflict(String subjectId) async {
    if (!mounted) return;
    setState(() {
      _appliedPlansBySubjectId.remove(subjectId);
      _savedPlans.remove(subjectId);
    });
    await _showPlanNotice(
      title: '复习计划已更新',
      content: '复习计划已在其他位置更新，请重新确认路线或直接选择时长。',
    );
  }

  Future<void> _showPlanNotice({required String title, required String content}) async {
    if (!mounted) return;
    await showAppDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          FilledButton(
            key: const ValueKey('edu-sprint-plan-notice-ok'),
            onPressed: () => Navigator.pop(dialog),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  String _examLabel(int days) => switch (days) {
    < 0 => '考试已过',
    0 => '今日考试',
    _ => '$days 天后考',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final scheme = theme.colorScheme;
    final selectedRaw = _selectedRaw;
    final selected = _selected;
    final appliedPlan = _selectedAppliedPlan;

    final headerTitle = selected == null ? '考前复习' : '${selected.displayName} · 考前复习';
    final String subtitleText;
    if (selected == null) {
      subtitleText = '当前暂无已导入题库，选择复习时长后可直接开始考前复习';
    } else if (!selected.hasQuestions) {
      subtitleText = '当前科目暂无已拆出题目，选择复习时长后将按该科目制定复习安排';
    } else {
      final metaParts = <String>[
        '共 ${selected.totalQuestions} 题',
        if (selected.pendingCount > 0) '待独立过 ${selected.pendingCount} 题',
        if (selected.dueRetestCount > 0) '到期复测 ${selected.dueRetestCount} 题',
        if (selected.daysUntilExam case final days?) _examLabel(days),
      ];
      subtitleText = appliedPlan == null
          ? '${metaParts.join(' · ')} · 遮答案逐题练习，优先安排薄弱题'
          : '当前路线 ${appliedPlan.selectedBudgetMinutes} 分钟 · ${selected.totalQuestions} 题，按所选时长重新排题';
    }

    final now = appliedPlan == null ? null : _container?.read(eduExamPlanClockProvider)() ?? DateTime.now();
    Widget durationCard(EduExamReviewDuration preset) {
      final plan = appliedPlan?.forDuration(preset.minutes, now: now);
      final option = plan == null ? selectedRaw : selectedRaw!.applyExamPlan(plan);
      final choice = EduSprintSetupChoice(subject: option, minutes: preset.minutes, examPlan: plan);
      return _ReviewDurationCard(
        preset: preset,
        selectedSubject: option,
        onTap: plan != null && !option!.hasQuestions ? null : () => _pick(choice),
      );
    }

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.82),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(AppIcons.commandTimeout, size: 18, color: scheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        headerTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: widget.onClose ?? () => Navigator.of(context).maybePop(),
                      icon: const Icon(AppIcons.close, size: 18),
                    ),
                  ],
                ),
                Text(
                  subtitleText,
                  style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
                ),
                if (widget.options.length > 1) ...[
                  const SizedBox(height: 12),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (var i = 0; i < widget.options.length; i++) ...[
                          if (i > 0) const SizedBox(width: 8),
                          _SubjectPickerPill(
                            option: widget.options[i],
                            selected: i == _selectedIndex,
                            onTap: () {
                              if (i == _selectedIndex) return;
                              Feel.tick();
                              _request++;
                              setState(() => _selectedIndex = i);
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                if (selected == null || !selected.hasQuestions) ...[
                  const SizedBox(height: 12),
                  Container(
                    key: const ValueKey('edu-sprint-empty-notice'),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(AppShape.md),
                      border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.7)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(AppIcons.school, size: 16, color: scheme.primary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            selected == null
                                ? '尚未导入试卷或讲义题库。可先选择复习时长开始规划，或在书架导入资料后自动排题。'
                                : '「${selected.displayName}」暂无已拆出题目。选择下方时长后将直接生成该科目的考前复习安排。',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ] else if (selectedRaw != null && selectedRaw.hasQuestions) ...[
                  const SizedBox(height: 12),
                  _ExamGaugeEntryStrip(
                    pileSummary: _pileSummaryFor(selectedRaw),
                    appliedPlan: appliedPlan,
                    questionCount: selected.totalQuestions,
                    onOpen: () => _openGaugePlanner(selectedRaw),
                    onReset: appliedPlan == null
                        ? null
                        : () {
                            Feel.tick();
                            _request++;
                            setState(() => _appliedPlansBySubjectId.remove(selectedRaw.id));
                          },
                  ),
                ],
                const SizedBox(height: 14),
                Text(
                  '选择复习时长或复习周期',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: dsh.textTertiary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final twoCol = constraints.maxWidth >= 340;
                    if (!twoCol) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < kEduExamReviewDurations.length; i++) ...[
                            if (i > 0) const SizedBox(height: 8),
                            durationCard(kEduExamReviewDurations[i]),
                          ],
                        ],
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < kEduExamReviewDurations.length; i += 2) ...[
                          if (i > 0) const SizedBox(height: 8),
                          IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(child: durationCard(kEduExamReviewDurations[i])),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: i + 1 < kEduExamReviewDurations.length
                                      ? durationCard(kEduExamReviewDurations[i + 1])
                                      : const SizedBox.shrink(),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
                const SizedBox(height: 10),
                Text(
                  '说明：1 天、2 天、1 周按复习周期分阶段推进，可随时暂停与查看复习单，无需连续作答。',
                  style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary, height: 1.35),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _pick(EduSprintSetupChoice choice) async {
    if (_saving) return;
    if (!_originCurrent()) {
      widget.onClose?.call();
      return;
    }
    Feel.tick();
    final request = ++_request;
    final plan = choice.examPlan;
    if (plan != null) {
      final option = choice.subject!;
      final seed = _savedPlans[option.id];
      bool current() => request == _request && _originCurrent();
      if (_container != null &&
          (seed == null || !identical(_container.read(eduExamPlanProvider).planFor(option.id), seed))) {
        await _handleRevisionConflict(option.id);
        return;
      }
      if (seed != null && plan.route != seed.route) {
        final outcome = await _save(option, plan, seed, current);
        if (!current()) return;
        if (outcome.conflicted) {
          await _handleRevisionConflict(option.id);
          return;
        }
        final saved = outcome.saved;
        if (saved == null) return;
        _savedPlans[option.id] = saved;
      }
    }
    widget.onSelected(choice);
  }
}

class _ExamGaugeEntryStrip extends StatelessWidget {
  const _ExamGaugeEntryStrip({
    required this.pileSummary,
    required this.appliedPlan,
    required this.questionCount,
    required this.onOpen,
    this.onReset,
  });

  final EduTopicPileSummary pileSummary;
  final EduExamPlanResult? appliedPlan;
  final int questionCount;
  final VoidCallback onOpen;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final applied = appliedPlan;
    final badgeText = applied != null
        ? '已排路线 · 优先 ${applied.route.includedBlocks.length} 考点（$questionCount 题）'
        : '${pileSummary.piles.length} 个考点 · ${pileSummary.totalPapers} 份卷';

    return Material(
      color: applied != null ? scheme.primaryContainer.withValues(alpha: 0.45) : scheme.surfaceContainerLow,
      shape: AppShape.outlined(
        applied != null ? scheme.primary.withValues(alpha: 0.55) : scheme.outlineVariant.withValues(alpha: 0.7),
        radius: AppShape.md,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('edu-sprint-gauge-entry-strip'),
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(AppIcons.plan, size: 17, color: scheme.primary),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '往年考点摞 & 15秒摸底排路线',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      badgeText,
                      key: const ValueKey('edu-sprint-gauge-entry-badge'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: applied != null ? scheme.onPrimaryContainer : dsh.textTertiary,
                        fontWeight: applied != null ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
              if (onReset != null) ...[
                const SizedBox(width: 4),
                TextButton(
                  key: const ValueKey('edu-sprint-gauge-reset'),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: onReset,
                  child: const Text('还原'),
                ),
              ],
              const SizedBox(width: 2),
              Icon(AppIcons.disclosure, size: 16, color: dsh.textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}

class _SubjectPickerPill extends StatelessWidget {
  const _SubjectPickerPill({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final EduSprintSubjectOption option;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final badge = !option.hasQuestions
        ? '暂无题'
        : option.pendingCount > 0
        ? '待过 ${option.pendingCount}'
        : '${option.totalQuestions} 题';

    return Material(
      color: selected ? scheme.primaryContainer : scheme.surfaceContainerLow,
      shape: StadiumBorder(
        side: BorderSide(
          color: selected
              ? scheme.primary.withValues(alpha: 0.65)
              : scheme.outlineVariant.withValues(alpha: 0.7),
          width: selected ? 1.2 : 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('edu-sprint-subject-${option.id}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 148),
                child: Text(
                  option.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: selected ? scheme.onPrimaryContainer : scheme.onSurface,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                badge,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: selected ? scheme.primary : dsh.textTertiary,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReviewDurationCard extends StatelessWidget {
  const _ReviewDurationCard({
    required this.preset,
    required this.selectedSubject,
    required this.onTap,
  });

  final EduExamReviewDuration preset;
  final EduSprintSubjectOption? selectedSubject;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);

    final route = selectedSubject?.examRoute;
    final String? planTag;
    if (onTap == null) {
      planTag = '暂无可排题目';
    } else if (selectedSubject != null && selectedSubject!.hasQuestions) {
      final planned = selectedSubject!.plannedQuestionCount(preset.minutes);
      final weak = selectedSubject!.plannedWeakCount(preset.minutes);
      planTag = weak > 0 ? '安排 $planned 题 · 含 $weak 薄弱' : '安排 $planned 题';
    } else if (preset.isCycle) {
      planTag = '复习周期';
    } else {
      planTag = null;
    }

    return Material(
      color: scheme.surfaceContainerLow,
      shape: AppShape.outlined(
        scheme.outlineVariant.withValues(alpha: 0.7),
        radius: AppShape.md,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('edu-sprint-duration-${preset.minutes}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      preset.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (preset.isCycle) ...[
                    const SizedBox(width: 4),
                    Text(
                      '周期',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              Text(
                route != null
                    ? '复习 ${route.reviewBudgetMinutes} 分钟 · 自测 ${route.selfTestReserveMinutes} 分钟'
                    : preset.subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary, height: 1.3),
              ),
              if (planTag != null) ...[
                const SizedBox(height: 7),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    planTag,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
