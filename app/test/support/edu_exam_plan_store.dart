import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/edu/edu_bookshelf_store.dart' show EduPersistenceQueue;
import 'package:dsh_app/edu/edu_exam_plan.dart';

/// Deterministic in-memory [EduExamPlanStore] for widget tests that preserves
/// host-scope partitioning, FIFO queueing, JSON round-tripping, deletion, and
/// monotonic revision enforcement without real-time filesystem I/O.
class TestExamPlanStore extends EduExamPlanStore {
  final Map<String, Map<String, String>> _encodedByScope = <String, Map<String, String>>{};
  final Map<String, EduPersistenceQueue> _queuesByScope = <String, EduPersistenceQueue>{};
  final Map<String, int> _epochsByScope = <String, int>{};

  Completer<void>? loadGate;
  bool failNextWrite = false;
  final writes = <String>[];

  EduPersistenceQueue _queueFor(String hostScope) =>
      _queuesByScope.putIfAbsent(hostScope, EduPersistenceQueue.new);

  Map<String, EduExamPlan> plansFor(String hostScope) {
    final rawScope = _encodedByScope[hostScope];
    if (rawScope == null) return const {};
    final out = <String, EduExamPlan>{};
    for (final entry in rawScope.entries) {
      final decoded = EduExamPlan.tryFromJson(jsonDecode(entry.value));
      if (decoded != null) out[entry.key] = decoded;
    }
    return Map<String, EduExamPlan>.unmodifiable(out);
  }

  void seedPlan(String hostScope, EduExamPlan plan) {
    _encodedByScope.putIfAbsent(hostScope, () => <String, String>{})[plan.subjectId] =
        jsonEncode(plan.toJson());
  }

  @override
  int currentEpoch(String hostScope) => _epochsByScope[hostScope] ?? 0;

  @override
  Future<EduExamPlanDiskSnapshot> loadAllWithEpoch(String hostScope) async {
    await loadGate?.future;
    return _queueFor(hostScope).run(() async => (plans: plansFor(hostScope), epoch: currentEpoch(hostScope)));
  }

  @override
  Future<EduExamPlan?> updatePlan(
    String hostScope,
    String subjectId,
    EduExamPlan? Function(EduExamPlan? current) transform, {
    bool Function()? isCurrent,
  }) => _queueFor(hostScope).run(() async {
    final currentMap = Map<String, EduExamPlan>.of(plansFor(hostScope));
    final current = currentMap[subjectId];
    if (isCurrent?.call() == false) return current;
    final next = transform(current);
    if (identical(next, current) || isCurrent?.call() == false) return current;
    writes.add(hostScope);
    if (failNextWrite) {
      failNextWrite = false;
      throw const FileSystemException('simulated write failure');
    }
    final scopeStore = _encodedByScope.putIfAbsent(hostScope, () => <String, String>{});
    if (next == null) {
      scopeStore.remove(subjectId);
      _epochsByScope[hostScope] = currentEpoch(hostScope) + 1;
      return null;
    }
    final minRevision = current == null ? 1 : current.planRevision + 1;
    final stored = next.planRevision < minRevision ? next.copyWith(planRevision: minRevision) : next;
    scopeStore[subjectId] = jsonEncode(stored.toJson());
    _epochsByScope[hostScope] = currentEpoch(hostScope) + 1;
    return stored;
  });

  @override
  Future<void> removePlan(String hostScope, String subjectId) => _queueFor(hostScope).run(() async {
    if (_encodedByScope[hostScope]?.remove(subjectId) != null) {
      _epochsByScope[hostScope] = currentEpoch(hostScope) + 1;
    }
  });

  @override
  Future<void> clearScope(String hostScope) => _queueFor(hostScope).run(() async {
    _encodedByScope.remove(hostScope);
    _epochsByScope[hostScope] = currentEpoch(hostScope) + 1;
  });
}
