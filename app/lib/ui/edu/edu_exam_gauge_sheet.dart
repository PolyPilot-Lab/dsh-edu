// 3-step native Flutter modal sheet for DSH-EDU Finals Cram Planning:
// Step 1: Program-counted past-paper topic piles (stacked bars, >1 filter, manual move)
// Step 2: 15-second first-step intuition gauge with prerequisite auto-skip & chip override
// Step 3: Dependency-closed 80/20 cram route & multi-day milestones

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../edu/edu_bookshelf_model.dart';
import '../../edu/edu_exam_plan.dart';
import '../../edu/edu_exam_splitter.dart';
import '../../feel/feel.dart';
import '../common/app_sheet.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_studio_tokens.dart';

/// Result returned when the learner confirms their prioritized cram route in
/// [showEduExamGaugeSheet].
@immutable
class EduExamPlanResult {
  const EduExamPlanResult({
    required this.topicPiles,
    required this.blocks,
    required this.route,
    required this.selectedBudgetMinutes,
    required this.zeroBaseMode,
    this.forgettingRiskByTopic = const {},
    this.repeatSlipTopics = const {},
  });

  final EduTopicPileSummary topicPiles;
  final List<EduGaugeBlock> blocks;
  final EduCramRoutePlan route;
  final int selectedBudgetMinutes;
  final bool zeroBaseMode;
  final Map<String, double> forgettingRiskByTopic;
  final Set<String> repeatSlipTopics;

  List<String> get prioritizedQuestionIds => route.prioritizedQuestionIds;

  List<String> get includedTopics => [for (final b in route.includedBlocks) b.topic];

  EduExamPlanResult forDuration(int minutes, {DateTime? now}) {
    final budget = recommendedStudyBudgetMinutesForTier(minutes);
    if (budget == selectedBudgetMinutes && minutes < 1440 && route.milestones.length <= 1) return this;
    return EduExamPlanResult(
      topicPiles: topicPiles,
      blocks: blocks,
      route: planDeadlineCramRoute(
        blocks: blocks,
        totalBudgetMinutes: budget,
        durationTierMinutes: minutes,
        examDateIso: route.examDateIso,
        zeroBaseMode: zeroBaseMode,
        now: now,
        forgettingRiskByTopic: forgettingRiskByTopic,
        repeatSlipTopics: repeatSlipTopics,
      ),
      selectedBudgetMinutes: budget,
      zeroBaseMode: zeroBaseMode,
      forgettingRiskByTopic: forgettingRiskByTopic,
      repeatSlipTopics: repeatSlipTopics,
    );
  }
}

/// Opens the 3-step Past-Paper Topic Piles + 15s First-Step Gauge + Cram Route
/// sheet and returns the prioritized [EduExamPlanResult] when confirmed.
Future<EduExamPlanResult?> showEduExamGaugeSheet(
  BuildContext context, {
  required String subjectName,
  String? subjectId,
  List<EduParsedQuestion> questions = const [],
  List<EduMaterialRecord> materials = const [],
  EduExamPlan? initialPlan,
  int initialBudgetMinutes = 120,
  int? durationTierMinutes,
  String? examDateIso,
  DateTime? now,
  Map<String, List<String>> prerequisitesByTopic = const {},
  Map<String, String> firstStepHintsByTopic = const {},
  Map<String, double> forgettingRiskByTopic = const {},
  Set<String> repeatSlipTopics = const {},
  bool initialZeroBaseMode = false,
}) => showAppSheet<EduExamPlanResult>(
  context,
  isScrollControlled: true,
  builder: (sheetCtx) => EduExamGaugeSheet(
    subjectName: subjectName,
    subjectId: subjectId,
    questions: questions,
    materials: materials,
    initialPlan: initialPlan,
    initialBudgetMinutes: initialBudgetMinutes,
    durationTierMinutes: durationTierMinutes,
    examDateIso: examDateIso,
    now: now,
    prerequisitesByTopic: prerequisitesByTopic,
    firstStepHintsByTopic: firstStepHintsByTopic,
    forgettingRiskByTopic: forgettingRiskByTopic,
    repeatSlipTopics: repeatSlipTopics,
    initialZeroBaseMode: initialZeroBaseMode,
    onCompleted: (result) => Navigator.of(sheetCtx).pop(result),
    onClose: () => Navigator.of(sheetCtx).pop(),
  ),
);

/// Interactive 3-step native Flutter sheet for past-paper topic pile analysis,
/// 15-second first-step intuition gauging, and 80/20 cram route planning.
class EduExamGaugeSheet extends StatefulWidget {
  const EduExamGaugeSheet({
    super.key,
    required this.subjectName,
    required this.onCompleted,
    this.subjectId,
    this.questions = const [],
    this.materials = const [],
    this.initialPlan,
    this.initialBudgetMinutes = 120,
    this.durationTierMinutes,
    this.examDateIso,
    this.now,
    this.prerequisitesByTopic = const {},
    this.firstStepHintsByTopic = const {},
    this.forgettingRiskByTopic = const {},
    this.repeatSlipTopics = const {},
    this.initialZeroBaseMode = false,
    this.onClose,
  });

  final String subjectName;
  final String? subjectId;
  final List<EduParsedQuestion> questions;
  final List<EduMaterialRecord> materials;
  final EduExamPlan? initialPlan;
  final int initialBudgetMinutes;
  final int? durationTierMinutes;
  final String? examDateIso;
  final DateTime? now;
  final Map<String, List<String>> prerequisitesByTopic;
  final Map<String, String> firstStepHintsByTopic;
  final Map<String, double> forgettingRiskByTopic;
  final Set<String> repeatSlipTopics;
  final bool initialZeroBaseMode;
  final ValueChanged<EduExamPlanResult> onCompleted;
  final VoidCallback? onClose;

  @override
  State<EduExamGaugeSheet> createState() => _EduExamGaugeSheetState();
}

class _EduExamGaugeSheetState extends State<EduExamGaugeSheet> {
  int _step = 0; // 0: 往年考点摞, 1: 15秒第一步摸底, 2: 提分路线图
  late EduTopicPileSummary _summary;
  bool _highFreqOnly = false;
  final Set<String> _expandedPileIds = <String>{};

  late List<EduGaugeBlock> _blocks;
  final Map<String, EduGaugeBlock> _gaugedById = <String, EduGaugeBlock>{};
  late EduGaugeEvaluation _evaluation;
  bool _showFirstStepHint = false;
  String? _autoSkipNotice;

  late int _budgetMinutes;
  late bool _zeroBaseMode;
  late EduCramRoutePlan _route;

  @override
  void initState() {
    super.initState();
    final initialPlan = widget.initialPlan;
    final hasFreshSource = widget.materials.isNotEmpty || widget.questions.isNotEmpty;
    if (initialPlan != null && initialPlan.topicPiles.piles.isNotEmpty) {
      if (!hasFreshSource) {
        _summary = initialPlan.topicPiles;
      } else {
        final manualOverrides = <String, String>{
          for (final pile in initialPlan.topicPiles.piles)
            for (final ref in pile.questionRefs) ref.questionId: pile.topic,
        };
        final fresh = countExamTopicPiles(
          materials: widget.materials,
          questions: widget.questions,
          manualTopicOverrides: manualOverrides,
        );
        _summary = fresh.piles.isNotEmpty ? fresh : initialPlan.topicPiles;
      }
    } else {
      _summary = countExamTopicPiles(
        materials: widget.materials,
        questions: widget.questions,
      );
    }

    _budgetMinutes = widget.initialBudgetMinutes > 0
        ? widget.initialBudgetMinutes
        : (initialPlan?.route?.totalBudgetMinutes ?? 120);
    _zeroBaseMode = initialPlan?.route?.zeroBaseMode ?? widget.initialZeroBaseMode;

    final seedBlocks = initialPlan?.blocks ?? const <EduGaugeBlock>[];
    for (final b in seedBlocks) {
      _gaugedById[b.id] = b;
    }
    _blocks = buildGaugeBlocksFromPiles(
      _summary,
      prerequisitesByTopic: widget.prerequisitesByTopic,
      firstStepHintsByTopic: widget.firstStepHintsByTopic,
      existingBlocks: seedBlocks,
    );
    _evaluation = evaluateGaugeWithPrereqSkip(blocks: _blocks);
    _blocks = _evaluation.blocks;
    for (final b in _blocks) {
      _gaugedById[b.id] = b;
    }
    _route = _computeRoute();
  }

  EduTopicPileSummary get _visibleSummary =>
      _highFreqOnly ? _summary.onlyHighFrequency() : _summary;

  String? get _effectiveExamDateIso => widget.examDateIso ?? widget.initialPlan?.examDateIso;

  EduCramRoutePlan _computeRoute() => planDeadlineCramRoute(
    blocks: _blocks,
    totalBudgetMinutes: _budgetMinutes,
    examDateIso: _effectiveExamDateIso,
    now: widget.now,
    durationTierMinutes: widget.durationTierMinutes,
    zeroBaseMode: _zeroBaseMode,
    forgettingRiskByTopic: widget.forgettingRiskByTopic,
    repeatSlipTopics: widget.repeatSlipTopics,
  );

  void _recordGaugedBlocks(List<EduGaugeBlock> blocks) {
    for (final b in blocks) {
      _gaugedById[b.id] = b;
    }
  }

  void _syncBlocksFromVisiblePiles() {
    _recordGaugedBlocks(_blocks);
    final mergedExisting = <String, EduGaugeBlock>{
      ..._gaugedById,
      for (final b in _blocks) b.id: b,
    };
    final nextBlocks = buildGaugeBlocksFromPiles(
      _visibleSummary,
      prerequisitesByTopic: widget.prerequisitesByTopic,
      firstStepHintsByTopic: widget.firstStepHintsByTopic,
      existingBlocks: mergedExisting.values.toList(),
    );
    final eval = evaluateGaugeWithPrereqSkip(blocks: nextBlocks);
    _blocks = eval.blocks;
    _recordGaugedBlocks(_blocks);
    _evaluation = eval;
    _showFirstStepHint = false;
    _route = _computeRoute();
  }

  void _enterStep(int nextStep) {
    if (nextStep > 0 && _visibleSummary.piles.isEmpty) return;
    Feel.tick();
    setState(() {
      if (nextStep == 1) {
        _syncBlocksFromVisiblePiles();
      } else if (nextStep == 2) {
        if (_step == 0) _syncBlocksFromVisiblePiles();
        _route = _computeRoute();
      }
      _step = nextStep;
    });
  }

  void _answerCurrentBlock(EduGaugeBlock block, EduGaugeStatus status) {
    Feel.tick();
    final beforeSkipped = _evaluation.autoSkippedIds;
    final nextEval = evaluateGaugeWithPrereqSkip(
      blocks: _blocks,
      answers: {block.id: status},
    );
    final newlySkipped = nextEval.autoSkippedIds.difference(beforeSkipped);
    setState(() {
      _evaluation = nextEval;
      _blocks = nextEval.blocks;
      _recordGaugedBlocks(_blocks);
      _showFirstStepHint = false;
      if (newlySkipped.isNotEmpty) {
        _autoSkipNotice = '前置考点「${block.topic}」忘光了，已自动跳过 ${newlySkipped.length} 个后续依赖块（点标签可手动改回）';
      } else if (nextEval.autoSkippedIds.isEmpty) {
        _autoSkipNotice = null;
      }
      _route = _computeRoute();
    });
  }

  Future<void> _pickMoveTarget(EduTopicPile sourcePile, EduTopicQuestionRef ref) async {
    final otherTopics = [
      for (final p in _summary.piles)
        if (p.topic != sourcePile.topic) p.topic,
    ];
    final chosen = await showDialog<String>(
      context: context,
      builder: (_) => _MoveQuestionDialog(
        sourceTopic: sourcePile.topic,
        numberLabel: ref.numberLabel,
        otherTopics: otherTopics,
      ),
    );
    if (!mounted || chosen == null || chosen.trim().isEmpty) return;

    Feel.tick();
    setState(() {
      _summary = moveQuestionBetweenPiles(
        _summary,
        questionId: ref.questionId,
        fromTopic: sourcePile.topic,
        targetTopic: chosen.trim(),
      );
      _syncBlocksFromVisiblePiles();
    });
  }

  Future<void> _reclassifyBlockPicker(EduGaugeBlock block) async {
    final picked = await showDialog<EduGaugeStatus>(
      context: context,
      builder: (dialogCtx) {
        final theme = Theme.of(dialogCtx);
        return AlertDialog(
          title: Text('调整「${block.topic}」摸底归类', style: theme.textTheme.titleMedium),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final status in EduGaugeStatus.values)
                  ListTile(
                    key: ValueKey('edu-reclassify-${status.name}'),
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                    title: Text(_statusChoiceLabel(status)),
                    trailing: block.status == status
                        ? Icon(AppIcons.selected, size: 16, color: theme.colorScheme.primary)
                        : null,
                    onTap: () => Navigator.of(dialogCtx).pop(status),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: const Text('取消'),
            ),
          ],
        );
      },
    );
    if (!mounted || picked == null) return;
    Feel.tick();
    setState(() {
      _evaluation = reclassifyBlock(_blocks, blockId: block.id, status: picked);
      _blocks = _evaluation.blocks;
      _recordGaugedBlocks(_blocks);
      _route = _computeRoute();
      if (_evaluation.autoSkippedIds.isEmpty) _autoSkipNotice = null;
    });
  }

  String _statusChoiceLabel(EduGaugeStatus status) => switch (status) {
    EduGaugeStatus.kept => '还记得 · ${status.costMinutes(zeroBaseMode: _zeroBaseMode)}m',
    EduGaugeStatus.rusty => '有点忘 · ${status.costMinutes(zeroBaseMode: _zeroBaseMode)}m',
    EduGaugeStatus.lost => '忘光了 · ${status.costMinutes(zeroBaseMode: _zeroBaseMode)}m',
    EduGaugeStatus.out => '不考 · 排除',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final palette = EduStudioPalette.of(context);

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.86),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(AppIcons.plan, size: 18, color: scheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${widget.subjectName} · 往年考点与摸底排路线',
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
              const SizedBox(height: 6),
              _StepTabs(
                currentStep: _step,
                canEnterPlanningSteps: _visibleSummary.piles.isNotEmpty,
                onSelectStep: _enterStep,
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: switch (_step) {
                    0 => _buildStepOneTopicPiles(context, theme, scheme, dsh, palette),
                    1 => _buildStepTwoGauge(context, theme, scheme, dsh, palette),
                    _ => _buildStepThreeRoute(context, theme, scheme, dsh, palette),
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // -------------------------------------------------------------------------
  // Step 1: 往年考点摞
  // -------------------------------------------------------------------------

  Widget _buildStepOneTopicPiles(
    BuildContext context,
    ThemeData theme,
    ColorScheme scheme,
    DshColors dsh,
    EduStudioPalette palette,
  ) {
    final visible = _visibleSummary;
    final maxCount = visible.piles.fold<int>(1, (acc, p) => math.max(acc, p.questionCount));
    final highFreqCount = _summary.piles.where((p) => p.isHighFrequency).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: const ValueKey('edu-gauge-honesty-note'),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(AppShape.md),
            border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.7)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(AppIcons.chart, size: 16, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '次数由导入真题实际统计，不押题',
                      style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '已统计 ${_summary.piles.length} 个考点摞 · ${_summary.totalQuestions} 题 · ${_summary.totalPapers} 份卷',
                      style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilterChip(
              key: const ValueKey('edu-gauge-high-freq-filter'),
              selected: _highFreqOnly,
              label: Text('只留高频 (>1 次)${highFreqCount > 0 ? ' · $highFreqCount' : ''}'),
              onSelected: (value) {
                Feel.tick();
                setState(() => _highFreqOnly = value);
              },
            ),
            if (_highFreqOnly && visible.piles.isEmpty)
              TextButton(
                key: const ValueKey('edu-gauge-reset-filter'),
                onPressed: () {
                  Feel.tick();
                  setState(() => _highFreqOnly = false);
                },
                child: const Text('显示全部考点'),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (visible.piles.isEmpty)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(AppShape.md),
            ),
            child: Text(
              _highFreqOnly
                  ? '当前导入题目暂未出现重复 (>1 次) 考点，可关闭筛选以保留全部考点。'
                  : '暂无可归类的真题考点。',
              style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
            ),
          )
        else
          for (var i = 0; i < visible.piles.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            _TopicPileRow(
              pile: visible.piles[i],
              maxCount: maxCount,
              expanded: _expandedPileIds.contains(visible.piles[i].id),
              palette: palette,
              onToggleExpand: () {
                Feel.tick();
                setState(() {
                  final id = visible.piles[i].id;
                  if (!_expandedPileIds.add(id)) _expandedPileIds.remove(id);
                });
              },
              onMoveQuestion: (ref) => _pickMoveTarget(visible.piles[i], ref),
            ),
          ],
        const SizedBox(height: 14),
        FilledButton.icon(
          key: const ValueKey('edu-gauge-to-step-2'),
          onPressed: visible.piles.isEmpty ? null : () => _enterStep(1),
          icon: const Icon(AppIcons.forward, size: 16),
          label: const Text('下一步：15 秒第一步摸底'),
        ),
      ],
    );
  }

  // -------------------------------------------------------------------------
  // Step 2: 15 秒第一步摸底
  // -------------------------------------------------------------------------

  Widget _buildStepTwoGauge(
    BuildContext context,
    ThemeData theme,
    ColorScheme scheme,
    DshColors dsh,
    EduStudioPalette palette,
  ) {
    final pending = _evaluation.nextPendingBlock;
    final answered = _evaluation.answeredCount;
    final total = _blocks.length;
    final progress = total == 0 ? 1.0 : answered / total;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '已摸底 $answered / $total 个考点',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            if (_evaluation.autoSkippedIds.isNotEmpty)
              Text(
                '前置自动跳过 ${_evaluation.autoSkippedIds.length} 块',
                style: theme.textTheme.labelSmall?.copyWith(color: palette.amber, fontWeight: FontWeight.w600),
              ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(value: progress, minHeight: 5),
        ),
        if (_autoSkipNotice != null) ...[
          const SizedBox(height: 10),
          Container(
            key: const ValueKey('edu-gauge-autoskip-banner'),
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
            decoration: BoxDecoration(
              color: palette.amberContainer,
              borderRadius: BorderRadius.circular(AppShape.md),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(AppIcons.stepSkipped, size: 15, color: palette.amber),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _autoSkipNotice!,
                    style: theme.textTheme.bodySmall?.copyWith(color: palette.onAmberContainer, height: 1.35),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (pending != null) ...[
          Container(
            key: const ValueKey('edu-gauge-active-card'),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(AppShape.lg),
              border: Border.all(color: scheme.primary.withValues(alpha: 0.35)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        pending.topic,
                        style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    Text(
                      '${pending.questionIds.length} 题 · ${pending.paperCount} 份卷',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: dsh.textTertiary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  pending.firstStepPrompt,
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, height: 1.4),
                ),
                const SizedBox(height: 4),
                Text(
                  '花 15 秒在脑中过一下起手步骤即可，不用硬算到底。',
                  style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
                ),
                if (_prerequisiteLabels(pending).isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    '前置考点：${_prerequisiteLabels(pending).join('、')}',
                    style: theme.textTheme.labelSmall?.copyWith(color: scheme.primary),
                  ),
                ],
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const ValueKey('edu-gauge-hint-toggle'),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () {
                      Feel.tick();
                      setState(() => _showFirstStepHint = !_showFirstStepHint);
                    },
                    icon: const Icon(AppIcons.tip, size: 15),
                    label: Text(_showFirstStepHint ? '收起第一步提示' : '看第一步提示（不含答案）'),
                  ),
                ),
                if (_showFirstStepHint) ...[
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(AppShape.sm),
                    ),
                    child: Text(
                      pending.firstStepHint,
                      style: theme.textTheme.bodySmall?.copyWith(height: 1.4),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final choices = [
                      (
                        status: EduGaugeStatus.kept,
                        title: '${EduGaugeStatus.kept.label} ${EduGaugeStatus.kept.costMinutes(zeroBaseMode: _zeroBaseMode)}m',
                        sub: '起手很顺，快速过一遍',
                        accent: palette.mastery,
                        bg: palette.masteryContainer,
                        fg: palette.onMasteryContainer,
                      ),
                      (
                        status: EduGaugeStatus.rusty,
                        title: '${EduGaugeStatus.rusty.label} ${EduGaugeStatus.rusty.costMinutes(zeroBaseMode: _zeroBaseMode)}m',
                        sub: '记得思路，需要补细节',
                        accent: palette.amber,
                        bg: palette.amberContainer,
                        fg: palette.onAmberContainer,
                      ),
                      (
                        status: EduGaugeStatus.lost,
                        title: '${EduGaugeStatus.lost.label} ${EduGaugeStatus.lost.costMinutes(zeroBaseMode: _zeroBaseMode)}m',
                        sub: '需要从头补第一步',
                        accent: palette.teacherRed,
                        bg: palette.teacherRedContainer,
                        fg: palette.onTeacherRedContainer,
                      ),
                      (
                        status: EduGaugeStatus.out,
                        title: EduGaugeStatus.out.label,
                        sub: '移出本次复习路线',
                        accent: scheme.outline,
                        bg: scheme.surfaceContainerHighest,
                        fg: scheme.onSurfaceVariant,
                      ),
                    ];
                    final twoCol = constraints.maxWidth >= 270;
                    if (!twoCol) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < choices.length; i++) ...[
                            if (i > 0) const SizedBox(height: 8),
                            _GaugeChoiceTile(
                              key: ValueKey('edu-gauge-choice-${choices[i].status.name}'),
                              title: choices[i].title,
                              subtitle: choices[i].sub,
                              background: choices[i].bg,
                              foreground: choices[i].fg,
                              borderColor: choices[i].accent.withValues(alpha: 0.45),
                              onTap: () => _answerCurrentBlock(pending, choices[i].status),
                            ),
                          ],
                        ],
                      );
                    }
                    return Column(
                      children: [
                        for (var i = 0; i < choices.length; i += 2) ...[
                          if (i > 0) const SizedBox(height: 8),
                          IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  child: _GaugeChoiceTile(
                                    key: ValueKey('edu-gauge-choice-${choices[i].status.name}'),
                                    title: choices[i].title,
                                    subtitle: choices[i].sub,
                                    background: choices[i].bg,
                                    foreground: choices[i].fg,
                                    borderColor: choices[i].accent.withValues(alpha: 0.45),
                                    onTap: () => _answerCurrentBlock(pending, choices[i].status),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: _GaugeChoiceTile(
                                    key: ValueKey('edu-gauge-choice-${choices[i + 1].status.name}'),
                                    title: choices[i + 1].title,
                                    subtitle: choices[i + 1].sub,
                                    background: choices[i + 1].bg,
                                    foreground: choices[i + 1].fg,
                                    borderColor: choices[i + 1].accent.withValues(alpha: 0.45),
                                    onTap: () => _answerCurrentBlock(pending, choices[i + 1].status),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ] else ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: palette.masteryContainer,
              borderRadius: BorderRadius.circular(AppShape.md),
            ),
            child: Row(
              children: [
                Icon(AppIcons.done, size: 16, color: palette.mastery),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '全部考点摸底完成！可点击下方任意标签手动重分，或直接查看提分路线。',
                    style: theme.textTheme.bodySmall?.copyWith(color: palette.onMasteryContainer),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 14),
        Text(
          '摸底汇总（点击标签可手动重分类）',
          style: theme.textTheme.labelMedium?.copyWith(color: dsh.textTertiary, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Wrap(
          key: const ValueKey('edu-gauge-summary-section'),
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final block in _evaluation.orderedBlocks)
              ActionChip(
                key: ValueKey('edu-gauge-chip-${block.id}'),
                avatar: Icon(
                  block.isAutoSkipped ? AppIcons.stepSkipped : _statusIcon(block.status),
                  size: 14,
                  color: _statusColor(block.status, palette, scheme),
                ),
                label: Text(
                  '${block.topic} · ${_shortStatusText(block)}',
                  overflow: TextOverflow.ellipsis,
                ),
                onPressed: () => _reclassifyBlockPicker(block),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            OutlinedButton.icon(
              onPressed: () => _enterStep(0),
              icon: const Icon(AppIcons.back, size: 15),
              label: const Text('上一步'),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                key: const ValueKey('edu-gauge-to-step-3'),
                onPressed: () => _enterStep(2),
                icon: const Icon(AppIcons.forward, size: 15),
                label: Text(pending == null ? '查看提分路线图' : '跳过剩余 · 生成路线图'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // -------------------------------------------------------------------------
  // Step 3: 提分路线图
  // -------------------------------------------------------------------------

  Widget _buildStepThreeRoute(
    BuildContext context,
    ThemeData theme,
    ColorScheme scheme,
    DshColors dsh,
    EduStudioPalette palette,
  ) {
    final route = _route;
    final budgetChoices = <int>{widget.initialBudgetMinutes, 30, 120, 240, 360}.where((m) => m > 0).toList()..sort();
    final askBackIds = route.askBackBlockIds;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: const ValueKey('edu-route-budget-bar'),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(AppShape.md),
            border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.7)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(AppIcons.commandTimeout, size: 15, color: scheme.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '时间分配：80% 复习 + 20% 闭卷自测保留',
                      style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  Text(
                    '总 ${route.totalBudgetMinutes}m',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: dsh.textTertiary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: SizedBox(
                  height: 8,
                  child: Row(
                    children: [
                      Expanded(
                        flex: math.max(1, route.reviewBudgetMinutes),
                        child: Container(color: scheme.primary),
                      ),
                      const SizedBox(width: 2),
                      Expanded(
                        flex: math.max(1, route.selfTestReserveMinutes),
                        child: Container(color: palette.mastery),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    '复习攻坚 ${route.usedReviewMinutes}/${route.reviewBudgetMinutes} 分钟',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text(
                    '闭卷自测保留 ${route.selfTestReserveMinutes} 分钟',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: palette.mastery,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final minutes in budgetChoices)
                    ChoiceChip(
                      key: ValueKey('edu-route-budget-$minutes'),
                      selected: _budgetMinutes == minutes,
                      label: Text(_shortMinutesLabel(minutes)),
                      onSelected: (selected) {
                        if (!selected || _budgetMinutes == minutes) return;
                        Feel.tick();
                        setState(() {
                          _budgetMinutes = minutes;
                          _route = _computeRoute();
                        });
                      },
                    ),
                  FilterChip(
                    key: const ValueKey('edu-route-zerobase-toggle'),
                    selected: _zeroBaseMode,
                    label: const Text('零基础细过 (18m/块)'),
                    onSelected: (value) {
                      Feel.tick();
                      setState(() {
                        _zeroBaseMode = value;
                        _route = _computeRoute();
                      });
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
        if (route.milestones.length > 1 || route.examDateIso != null) ...[
          const SizedBox(height: 12),
          Text(
            route.examDateIso == null
                ? '多日推进节奏（每 3 块穿插闭卷回讲抽查）'
                : '考前日历里程碑（考试日 ${route.examDateIso}）',
            style: theme.textTheme.labelMedium?.copyWith(color: dsh.textTertiary, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Column(
            key: const ValueKey('edu-route-milestones'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < route.milestones.length; i++) ...[
                if (i > 0) const SizedBox(height: 6),
                _MilestoneTile(milestone: route.milestones[i], palette: palette),
              ],
            ],
          ),
        ],
        const SizedBox(height: 12),
        Text(
          '这次优先过（${route.includedBlocks.length} 块 · 按前置依赖与提分性价比排序）',
          style: theme.textTheme.labelMedium?.copyWith(color: scheme.primary, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Column(
          key: const ValueKey('edu-route-included-section'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (route.includedBlocks.isEmpty)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(AppShape.md),
                ),
                child: Text(
                  _blocks.isEmpty
                      ? '暂无可规划考点，请返回第一步取消高频筛选或导入题目。'
                      : route.deferredBlocks.isEmpty
                      ? '全部考点已标为「不考」，请调整摸底结果。'
                      : '当前预算偏紧，可提高复习预算或关闭「零基础细过」以纳入核心考点。',
                  style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
                ),
              )
            else
              for (var i = 0; i < route.includedBlocks.length; i++) ...[
                if (i > 0) const SizedBox(height: 6),
                _IncludedBlockCard(
                  orderIndex: i + 1,
                  block: route.includedBlocks[i],
                  costMinutes: route.includedBlocks[i].costMinutes(zeroBaseMode: _zeroBaseMode),
                  hasAskBack: askBackIds.contains(route.includedBlocks[i].id),
                  palette: palette,
                ),
              ],
          ],
        ),
        const SizedBox(height: 12),
        Text(
          '先放下（已保留第一步救命提示 · ${route.deferredBlocks.length} 块）',
          style: theme.textTheme.labelMedium?.copyWith(color: dsh.textTertiary, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Column(
          key: const ValueKey('edu-route-deferred-section'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (route.deferredBlocks.isEmpty)
              Text(
                '全部待复习考点均已纳入本轮路线，无需舍弃。',
                style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
              )
            else
              for (var i = 0; i < route.deferredBlocks.length; i++) ...[
                if (i > 0) const SizedBox(height: 6),
                _DeferredBlockCard(block: route.deferredBlocks[i]),
              ],
          ],
        ),
        if (route.excludedOutBlocks.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            '已排除「不考」：${route.excludedOutBlocks.map((b) => b.topic).join('、')}',
            style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
          ),
        ],
        const SizedBox(height: 14),
        Row(
          children: [
            OutlinedButton.icon(
              onPressed: () => _enterStep(1),
              icon: const Icon(AppIcons.back, size: 15),
              label: const Text('调摸底'),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                key: const ValueKey('edu-route-start-sprint-cta'),
                onPressed: route.prioritizedQuestionIds.isEmpty ? null : () {
                  Feel.tick();
                  widget.onCompleted(
                    EduExamPlanResult(
                      topicPiles: _summary,
                      blocks: _blocks,
                      route: _route,
                      selectedBudgetMinutes: _budgetMinutes,
                      zeroBaseMode: _zeroBaseMode,
                      forgettingRiskByTopic: widget.forgettingRiskByTopic,
                      repeatSlipTopics: widget.repeatSlipTopics,
                    ),
                  );
                },
                icon: const Icon(AppIcons.running, size: 16),
                label: const Text('应用路线'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  List<String> _prerequisiteLabels(EduGaugeBlock block) {
    final byId = <String, String>{
      if (widget.initialPlan != null)
        for (final b in widget.initialPlan!.blocks) b.id: b.topic,
      for (final p in _summary.piles) p.id: p.topic,
      for (final b in _blocks) b.id: b.topic,
    };
    return [
      for (final id in block.prerequisites) ?byId[id],
    ];
  }

  String _shortStatusText(EduGaugeBlock block) {
    final status = block.status;
    if (status == null) return '待摸底';
    if (block.isAutoSkipped) return '${status.label}(前置跳过)';
    return status.label;
  }

  IconData _statusIcon(EduGaugeStatus? status) => switch (status) {
    EduGaugeStatus.kept => AppIcons.done,
    EduGaugeStatus.rusty => AppIcons.warning,
    EduGaugeStatus.lost => AppIcons.error,
    EduGaugeStatus.out => AppIcons.blocked,
    null => AppIcons.pending,
  };

  Color _statusColor(EduGaugeStatus? status, EduStudioPalette palette, ColorScheme scheme) => switch (status) {
    EduGaugeStatus.kept => palette.mastery,
    EduGaugeStatus.rusty => palette.amber,
    EduGaugeStatus.lost => palette.teacherRed,
    EduGaugeStatus.out => scheme.outline,
    null => scheme.onSurfaceVariant,
  };

  String _shortMinutesLabel(int minutes) {
    if (minutes >= 60 && minutes % 60 == 0) return '${minutes ~/ 60} 小时';
    return '$minutes 分钟';
  }
}

class _MoveQuestionDialog extends StatefulWidget {
  const _MoveQuestionDialog({
    required this.sourceTopic,
    required this.numberLabel,
    required this.otherTopics,
  });

  final String sourceTopic;
  final String numberLabel;
  final List<String> otherTopics;

  @override
  State<_MoveQuestionDialog> createState() => _MoveQuestionDialogState();
}

class _MoveQuestionDialogState extends State<_MoveQuestionDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isNotEmpty) Navigator.of(context).pop(trimmed);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text('移动第 ${widget.numberLabel} 题到其他考点摞', style: theme.textTheme.titleMedium),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '当前所属：${widget.sourceTopic}',
              style: theme.textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary),
            ),
            if (widget.otherTopics.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final topic in widget.otherTopics)
                    ActionChip(
                      key: ValueKey('edu-move-target-$topic'),
                      label: Text(topic),
                      onPressed: () => Navigator.of(context).pop(topic),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('edu-move-custom-topic-field'),
              controller: _controller,
              decoration: const InputDecoration(
                labelText: '或输入新考点名称',
                hintText: '例如：中值定理证明',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              onSubmitted: _submit,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('edu-move-confirm-btn'),
          onPressed: () => _submit(_controller.text),
          child: const Text('确定移动'),
        ),
      ],
    );
  }
}

class _StepTabs extends StatelessWidget {
  const _StepTabs({
    required this.currentStep,
    required this.canEnterPlanningSteps,
    required this.onSelectStep,
  });

  final int currentStep;
  final bool canEnterPlanningSteps;
  final ValueChanged<int> onSelectStep;

  static const _labels = ['1. 往年考点摞', '2. 15秒摸底', '3. 提分路线'];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Row(
      children: [
        for (var i = 0; i < _labels.length; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          Expanded(
            child: Builder(
              builder: (context) {
                final enabled = i == 0 || canEnterPlanningSteps;
                return Material(
                  color: i == currentStep ? scheme.primaryContainer : scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(AppShape.sm),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: ValueKey('edu-gauge-step-tab-$i'),
                    onTap: enabled ? () => onSelectStep(i) : null,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
                      child: Text(
                        _labels[i],
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: !enabled
                              ? scheme.onSurfaceVariant.withValues(alpha: 0.45)
                              : i == currentStep
                              ? scheme.onPrimaryContainer
                              : scheme.onSurfaceVariant,
                          fontWeight: i == currentStep ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}

class _TopicPileRow extends StatelessWidget {
  const _TopicPileRow({
    required this.pile,
    required this.maxCount,
    required this.expanded,
    required this.palette,
    required this.onToggleExpand,
    required this.onMoveQuestion,
  });

  final EduTopicPile pile;
  final int maxCount;
  final bool expanded;
  final EduStudioPalette palette;
  final VoidCallback onToggleExpand;
  final ValueChanged<EduTopicQuestionRef> onMoveQuestion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final fraction = (pile.questionCount / math.max(1, maxCount)).clamp(0.08, 1.0);
    final pointsText = pile.totalPoints > 0
        ? ' · 共 ${pile.totalPoints % 1 == 0 ? pile.totalPoints.toInt() : pile.totalPoints.toStringAsFixed(1)} 分'
        : '';

    return Material(
      key: ValueKey('edu-pile-card-${pile.id}'),
      color: scheme.surfaceContainerLow,
      shape: AppShape.outlined(scheme.outlineVariant.withValues(alpha: 0.7), radius: AppShape.md),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: ValueKey('edu-pile-expand-${pile.id}'),
            onTap: onToggleExpand,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          pile.topic,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: pile.isHighFrequency ? palette.accentContainer : scheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '${pile.questionCount} 次',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: pile.isHighFrequency ? palette.onAccentContainer : scheme.onSurfaceVariant,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(expanded ? AppIcons.collapse : AppIcons.expand, size: 16, color: dsh.textTertiary),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: Container(
                      height: 6,
                      color: scheme.surfaceContainerHighest.withValues(alpha: 0.65),
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: fraction,
                        child: Container(
                          color: pile.isHighFrequency ? scheme.primary : scheme.outline,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '出现于 ${pile.paperCount} 份卷$pointsText',
                    style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.5)),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < pile.questionRefs.length; i++) ...[
                    if (i > 0) const SizedBox(height: 6),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '第 ${pile.questionRefs[i].numberLabel} 题 · ${pile.questionRefs[i].sourceFile} · ${pile.questionRefs[i].pageLabel}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              if (pile.questionRefs[i].stemPreview.isNotEmpty)
                                Text(
                                  pile.questionRefs[i].stemPreview,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary, height: 1.3),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        TextButton.icon(
                          key: ValueKey('edu-pile-move-${pile.questionRefs[i].questionId}'),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () => onMoveQuestion(pile.questionRefs[i]),
                          icon: const Icon(AppIcons.moved, size: 14),
                          label: const Text('移摞'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _GaugeChoiceTile extends StatelessWidget {
  const _GaugeChoiceTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.background,
    required this.foreground,
    required this.borderColor,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final Color background;
  final Color foreground;
  final Color borderColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: background,
      shape: AppShape.outlined(borderColor, radius: AppShape.md),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(color: foreground, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: foreground.withValues(alpha: 0.85), height: 1.25),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MilestoneTile extends StatelessWidget {
  const _MilestoneTile({required this.milestone, required this.palette});

  final EduCramDayMilestone milestone;
  final EduStudioPalette palette;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppShape.md),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.65)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(AppIcons.calendar, size: 14, color: scheme.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  milestone.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              Text(
                '复习 ${milestone.reviewMinutes}m · 自测 ${milestone.selfTestMinutes}m',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: dsh.textTertiary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            milestone.topics.join(' → '),
            style: theme.textTheme.bodySmall?.copyWith(height: 1.35),
          ),
          if (milestone.askBackTopicIds.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              '含 ${milestone.askBackTopicIds.length} 次闭卷回讲抽查',
              style: theme.textTheme.labelSmall?.copyWith(color: palette.mastery, fontWeight: FontWeight.w600),
            ),
          ],
        ],
      ),
    );
  }
}

class _IncludedBlockCard extends StatelessWidget {
  const _IncludedBlockCard({
    required this.orderIndex,
    required this.block,
    required this.costMinutes,
    required this.hasAskBack,
    required this.palette,
  });

  final int orderIndex;
  final EduGaugeBlock block;
  final int costMinutes;
  final bool hasAskBack;
  final EduStudioPalette palette;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppShape.md),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              '$orderIndex',
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onPrimaryContainer,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  block.topic,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  '${(block.status ?? EduGaugeStatus.rusty).label} · 约 ${costMinutes}m · ${block.questionIds.length} 题',
                  style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
                ),
              ],
            ),
          ),
          if (hasAskBack)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: palette.masteryContainer,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '回讲抽查',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: palette.onMasteryContainer,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DeferredBlockCard extends StatelessWidget {
  const _DeferredBlockCard({required this.block});

  final EduGaugeBlock block;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(AppShape.md),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.65)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            block.topic,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 3),
          Text(
            '第一步救命提示：${block.firstStepHint}',
            style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary, height: 1.35),
          ),
        ],
      ),
    );
  }
}
