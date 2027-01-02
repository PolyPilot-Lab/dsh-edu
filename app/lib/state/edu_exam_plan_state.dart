// Riverpod controller managing persisted per-subject exam cram plans (topic
// piles, 15s first-step gauge statuses, dependency-closed knapsack route
// milestones, and milestone completion) partitioned by active host scope.
// Kept outside lib/ui/ to satisfy test/arch/import_direction_test.dart.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../edu/edu_bookshelf_model.dart';
import '../edu/edu_bookshelf_store.dart' show EduPersistenceQueue;
import '../edu/edu_exam_plan.dart';
import '../edu/edu_exam_splitter.dart';
import 'edu_host_scope.dart';

/// File-backed exam plan store provider; overridable in tests.
final eduExamPlanStoreProvider = Provider<EduExamPlanStore>(
  (ref) => EduExamPlanStore(),
);

/// Clock provider for deterministic persisted timestamps in tests.
final eduExamPlanClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Immutable state surfaced by [eduExamPlanProvider].
final class EduExamPlanState {
  const EduExamPlanState({
    required this.hostScope,
    this.loaded = false,
    this.plansBySubject = const {},
  });

  final String hostScope;
  final bool loaded;
  final Map<String, EduExamPlan> plansBySubject;

  EduExamPlan? planFor(String subjectId) => plansBySubject[subjectId];

  EduExamPlanState copyWith({
    String? hostScope,
    bool? loaded,
    Map<String, EduExamPlan>? plansBySubject,
  }) => EduExamPlanState(
    hostScope: hostScope ?? this.hostScope,
    loaded: loaded ?? this.loaded,
    plansBySubject: plansBySubject == null ? this.plansBySubject : Map.unmodifiable(plansBySubject),
  );
}

/// Manages persisted per-subject [EduExamPlan] state with monotonic epoch and
/// host-scope isolation guards so late async loads can never clobber newer
/// mutations or another host's plans.
class EduExamPlanController extends Notifier<EduExamPlanState> {
  String _hostScope = '';
  int _buildGen = 0;
  int _epoch = 0;
  final Map<(String, String), int> _writeSeq = <(String, String), int>{};
  final Set<String> _mutatedSubjects = <String>{};
  final Set<String> _removedSubjects = <String>{};
  final EduPersistenceQueue _diskQueue = EduPersistenceQueue();
  Future<void> _loading = Future<void>.value();

  /// Completes once initial hydration for the current host scope settles.
  Future<void> get ready => _loading;

  @override
  EduExamPlanState build() {
    final nextScope = ref.watch(eduHostScopeProvider);
    _hostScope = nextScope;
    _buildGen++;
    final loadEpoch = ++_epoch;
    _mutatedSubjects.clear();
    _removedSubjects.clear();
    var disposed = false;
    ref.onDispose(() => disposed = true);
    _loading = _hydrate(
      scope: nextScope,
      loadEpoch: loadEpoch,
      isAlive: () => !disposed && ref.mounted,
    );
    return EduExamPlanState(hostScope: nextScope);
  }

  Future<void> _hydrate({
    required String scope,
    required int loadEpoch,
    required bool Function() isAlive,
  }) async {
    try {
      final snapshot = await ref.read(eduExamPlanStoreProvider).loadAllWithEpoch(scope);
      if (!isAlive() || _hostScope != scope) return;

      if (_epoch == loadEpoch) {
        state = EduExamPlanState(
          hostScope: scope,
          loaded: true,
          plansBySubject: Map.unmodifiable(snapshot.plans),
        );
        return;
      }

      // A local mutation occurred while disk hydration was in flight: merge
      // only subjects untouched locally and never regress a newer revision.
      final merged = Map<String, EduExamPlan>.of(state.plansBySubject);
      for (final entry in snapshot.plans.entries) {
        if (_removedSubjects.contains(entry.key) || _mutatedSubjects.contains(entry.key)) {
          continue;
        }
        final local = merged[entry.key];
        if (local == null || entry.value.planRevision > local.planRevision) {
          merged[entry.key] = entry.value;
        }
      }
      state = state.copyWith(loaded: true, plansBySubject: merged);
    } catch (_) {
      // Headless tests without path_provider stay purely in-memory.
      if (isAlive() && _hostScope == scope) {
        state = state.copyWith(loaded: true);
      }
    }
  }

  String _nowIso() => ref.read(eduExamPlanClockProvider)().toUtc().toIso8601String();

  /// A modal edits a specific hydrated snapshot. A newer local or on-disk
  /// revision must not be overwritten by assigning the old draft a new number.
  Future<EduExamPlan?> confirmPlan(
    EduExamPlan plan, {
    required EduExamPlan? seed,
    required bool Function() isCurrent,
  }) async {
    final owner = ref;
    final scope = _hostScope;
    final buildGen = _buildGen;
    final store = ref.read(eduExamPlanStoreProvider);
    final key = (scope, plan.subjectId);
    final seq = _writeSeq[key];
    bool valid() =>
        owner.mounted &&
        _buildGen == buildGen &&
        _hostScope == scope &&
        state.hostScope == scope &&
        isCurrent() &&
        _writeSeq[key] == seq &&
        identical(state.planFor(plan.subjectId), seed);
    if (!state.loaded || !valid()) return null;
    final next = plan.copyWith(planRevision: (seed?.planRevision ?? 0) + 1, updatedAt: _nowIso());
    return _diskQueue.run(() async {
      if (!valid()) return null;
      final committed = await store.updatePlan(
        scope,
        plan.subjectId,
        (disk) => disk?.planRevision == seed?.planRevision ? next : disk,
        isCurrent: valid,
      );
      if (!valid()) return null;
      final committedSeq = ++_epoch;
      _writeSeq[key] = committedSeq;
      final plans = Map.of(state.plansBySubject)..remove(plan.subjectId);
      if (committed != null) {
        plans[plan.subjectId] = committed;
        _mutatedSubjects.add(plan.subjectId);
        _removedSubjects.remove(plan.subjectId);
      } else {
        _mutatedSubjects.remove(plan.subjectId);
        _removedSubjects.add(plan.subjectId);
      }
      state = state.copyWith(plansBySubject: plans);
      return identical(committed, next) ? next : null;
    });
  }

  /// Initializes or refreshes a subject's plan from imported [materials],
  /// preserving any existing gauge statuses for unchanged topics.
  Future<EduExamPlan> initializeFromMaterials({
    required String subjectId,
    required String subjectName,
    required List<EduMaterialRecord> materials,
    String? examDateIso,
    Map<String, List<String>> prerequisitesByTopic = const {},
    Map<String, String> firstStepHintsByTopic = const {},
  }) {
    final piles = countPastPaperTopicPiles(materials);
    return _initializeWithPiles(
      subjectId: subjectId,
      subjectName: subjectName,
      piles: piles,
      examDateIso: examDateIso,
      prerequisitesByTopic: prerequisitesByTopic,
      firstStepHintsByTopic: firstStepHintsByTopic,
    );
  }

  /// Initializes or refreshes a subject's plan from parsed [questions].
  Future<EduExamPlan> initializeFromQuestions({
    required String subjectId,
    required String subjectName,
    required List<EduParsedQuestion> questions,
    String? examDateIso,
    Map<String, List<String>> prerequisitesByTopic = const {},
    Map<String, String> firstStepHintsByTopic = const {},
  }) {
    final piles = countTopicPilesFromQuestions(questions);
    return _initializeWithPiles(
      subjectId: subjectId,
      subjectName: subjectName,
      piles: piles,
      examDateIso: examDateIso,
      prerequisitesByTopic: prerequisitesByTopic,
      firstStepHintsByTopic: firstStepHintsByTopic,
    );
  }

  Future<EduExamPlan> _initializeWithPiles({
    required String subjectId,
    required String subjectName,
    required EduTopicPileSummary piles,
    String? examDateIso,
    required Map<String, List<String>> prerequisitesByTopic,
    required Map<String, String> firstStepHintsByTopic,
  }) {
    final existing = state.planFor(subjectId);
    final blocks = buildGaugeBlocksFromPiles(
      piles,
      prerequisitesByTopic: prerequisitesByTopic,
      firstStepHintsByTopic: firstStepHintsByTopic,
      existingBlocks: existing?.blocks ?? const [],
    );
    final activeRoute = existing?.route;
    final effectiveExamDate = examDateIso ?? existing?.examDateIso;
    final nextRoute = activeRoute == null
        ? null
        : planDeadlineCramRoute(
            blocks: blocks,
            totalBudgetMinutes: activeRoute.totalBudgetMinutes,
            examDateIso: effectiveExamDate ?? activeRoute.examDateIso,
            now: ref.read(eduExamPlanClockProvider)(),
            zeroBaseMode: activeRoute.zeroBaseMode,
          );
    final next = EduExamPlan(
      subjectId: subjectId,
      subjectName: subjectName,
      examDateIso: effectiveExamDate,
      topicPiles: piles,
      blocks: blocks,
      route: nextRoute,
      completedBlockIds: existing?.completedBlockIds ?? const {},
      planRevision: (existing?.planRevision ?? 0) + 1,
      updatedAt: _nowIso(),
    );
    return savePlan(next);
  }

  /// Persists [plan] for the active host scope, bumping `planRevision` strictly
  /// above any currently known revision for `plan.subjectId`.
  Future<EduExamPlan> savePlan(EduExamPlan plan) async {
    final scope = _hostScope;
    final existing = state.planFor(plan.subjectId);
    final minRevision =
        existing == null ? math.max(1, plan.planRevision) : math.max(plan.planRevision, existing.planRevision + 1);
    final next = plan.copyWith(
      planRevision: minRevision,
      updatedAt: plan.updatedAt.isEmpty ? _nowIso() : plan.updatedAt,
    );
    final mySeq = ++_epoch;
    final writeKey = (scope, next.subjectId);
    _writeSeq[writeKey] = mySeq;
    _mutatedSubjects.add(next.subjectId);
    _removedSubjects.remove(next.subjectId);
    state = state.copyWith(
      plansBySubject: {...state.plansBySubject, next.subjectId: next},
    );
    final store = ref.read(eduExamPlanStoreProvider);
    try {
      final committed = await _diskQueue.run(() async {
        if (_writeSeq[writeKey] != mySeq) return null;
        return store.updatePlan(
          scope,
          next.subjectId,
          (disk) {
            if (_writeSeq[writeKey] != mySeq) return disk;
            final targetRevision = disk == null ? next.planRevision : math.max(next.planRevision, disk.planRevision + 1);
            return next.copyWith(planRevision: targetRevision);
          },
        );
      });
      if (committed != null &&
          ref.mounted &&
          _hostScope == scope &&
          _writeSeq[writeKey] == mySeq &&
          committed != state.planFor(next.subjectId)) {
        state = state.copyWith(
          plansBySubject: {...state.plansBySubject, committed.subjectId: committed},
        );
      }
      return committed ?? next;
    } catch (_) {
      return next;
    }
  }

  /// Moves [questionId] into [targetTopic] inside the persisted topic piles and
  /// syncs gauge blocks (preserving prior answers for unchanged topics).
  Future<EduExamPlan?> moveQuestion({
    required String subjectId,
    required String questionId,
    required String targetTopic,
    String? fromTopic,
  }) async {
    final existing = state.planFor(subjectId);
    if (existing == null) return null;
    final updatedPiles = moveQuestionBetweenPiles(
      existing.topicPiles,
      questionId: questionId,
      targetTopic: targetTopic,
      fromTopic: fromTopic,
    );
    if (updatedPiles == existing.topicPiles) return existing;
    final updatedBlocks = buildGaugeBlocksFromPiles(
      updatedPiles,
      existingBlocks: existing.blocks,
    );
    final activeRoute = existing.route;
    final nextRoute = activeRoute == null
        ? null
        : planDeadlineCramRoute(
            blocks: updatedBlocks,
            totalBudgetMinutes: activeRoute.totalBudgetMinutes,
            examDateIso: existing.examDateIso ?? activeRoute.examDateIso,
            now: ref.read(eduExamPlanClockProvider)(),
            zeroBaseMode: activeRoute.zeroBaseMode,
          );
    return savePlan(
      existing.copyWith(
        topicPiles: updatedPiles,
        blocks: updatedBlocks,
        route: nextRoute,
        updatedAt: _nowIso(),
      ),
    );
  }

  /// Records a 15s first-step gauge answer for [blockId] with prerequisite
  /// auto-skip propagation.
  Future<EduExamPlan?> answerGaugeBlock({
    required String subjectId,
    required String blockId,
    required EduGaugeStatus status,
  }) async {
    final existing = state.planFor(subjectId);
    if (existing == null) return null;
    final eval = evaluateGaugeWithPrereqSkip(
      blocks: existing.blocks,
      answers: {blockId: status},
    );
    final activeRoute = existing.route;
    final nextRoute = activeRoute == null
        ? null
        : planDeadlineCramRoute(
            blocks: eval.blocks,
            totalBudgetMinutes: activeRoute.totalBudgetMinutes,
            examDateIso: existing.examDateIso ?? activeRoute.examDateIso,
            now: ref.read(eduExamPlanClockProvider)(),
            zeroBaseMode: activeRoute.zeroBaseMode,
          );
    return savePlan(
      existing.copyWith(
        blocks: eval.blocks,
        route: nextRoute,
        updatedAt: _nowIso(),
      ),
    );
  }

  /// Manually reclassifies [blockId] to [status], overriding any prerequisite
  /// auto-skip, and recomputes the route if one is already active.
  Future<EduExamPlan?> reclassifyGaugeBlock({
    required String subjectId,
    required String blockId,
    required EduGaugeStatus status,
  }) async {
    final existing = state.planFor(subjectId);
    if (existing == null) return null;
    final eval = reclassifyBlock(
      existing.blocks,
      blockId: blockId,
      status: status,
    );
    final activeRoute = existing.route;
    final nextRoute = activeRoute == null
        ? null
        : planDeadlineCramRoute(
            blocks: eval.blocks,
            totalBudgetMinutes: activeRoute.totalBudgetMinutes,
            examDateIso: existing.examDateIso ?? activeRoute.examDateIso,
            now: ref.read(eduExamPlanClockProvider)(),
            zeroBaseMode: activeRoute.zeroBaseMode,
          );
    return savePlan(
      existing.copyWith(
        blocks: eval.blocks,
        route: nextRoute,
        updatedAt: _nowIso(),
      ),
    );
  }

  /// Recomputes and persists the dependency-closed cram route knapsack for
  /// [subjectId] using the current gauge blocks and optional FSRS / slip weights.
  Future<EduExamPlan?> recomputeRoute({
    required String subjectId,
    required int totalBudgetMinutes,
    String? examDateIso,
    int? durationTierMinutes,
    bool zeroBaseMode = false,
    Map<String, double> forgettingRiskByTopic = const {},
    Set<String> repeatSlipTopics = const {},
  }) async {
    final existing = state.planFor(subjectId);
    if (existing == null) return null;
    final effectiveExamDate = examDateIso ?? existing.examDateIso;
    final route = planDeadlineCramRoute(
      blocks: existing.blocks,
      totalBudgetMinutes: totalBudgetMinutes,
      examDateIso: effectiveExamDate,
      now: ref.read(eduExamPlanClockProvider)(),
      durationTierMinutes: durationTierMinutes,
      zeroBaseMode: zeroBaseMode,
      forgettingRiskByTopic: forgettingRiskByTopic,
      repeatSlipTopics: repeatSlipTopics,
    );
    return savePlan(
      existing.copyWith(
        examDateIso: effectiveExamDate,
        route: route,
        updatedAt: _nowIso(),
      ),
    );
  }

  /// Toggles milestone/block completion for [blockId] and persists immediately.
  Future<EduExamPlan?> toggleBlockCompleted({
    required String subjectId,
    required String blockId,
  }) async {
    final existing = state.planFor(subjectId);
    if (existing == null) return null;
    final nextCompleted = Set<String>.of(existing.completedBlockIds);
    if (!nextCompleted.add(blockId)) {
      nextCompleted.remove(blockId);
    }
    return savePlan(
      existing.copyWith(
        completedBlockIds: nextCompleted,
        updatedAt: _nowIso(),
      ),
    );
  }

  /// Deletes the persisted plan for [subjectId] under the active host scope.
  Future<void> clearSubjectPlan(String subjectId) async {
    final scope = _hostScope;
    final mySeq = ++_epoch;
    final writeKey = (scope, subjectId);
    _writeSeq[writeKey] = mySeq;
    _mutatedSubjects.remove(subjectId);
    _removedSubjects.add(subjectId);
    final nextMap = Map<String, EduExamPlan>.of(state.plansBySubject)..remove(subjectId);
    state = state.copyWith(plansBySubject: nextMap);
    final store = ref.read(eduExamPlanStoreProvider);
    try {
      await _diskQueue.run(() async {
        if (_writeSeq[writeKey] != mySeq) return;
        await store.removePlan(scope, subjectId);
      });
    } catch (_) {
      // Ignore storage absence in headless tests.
    }
  }
}

/// Primary Riverpod provider for persisted per-subject exam cram plans.
final eduExamPlanProvider = NotifierProvider<EduExamPlanController, EduExamPlanState>(
  EduExamPlanController.new,
);
