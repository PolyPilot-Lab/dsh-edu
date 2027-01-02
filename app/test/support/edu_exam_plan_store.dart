import 'dart:async';
import 'dart:io';

import 'package:dsh_app/edu/edu_exam_plan.dart';

/// Keep widget tests independent of path_provider and real-time file I/O.
class TestExamPlanStore extends EduExamPlanStore {
  final plans = <String, EduExamPlan>{};
  Completer<void>? loadGate;
  bool failNextWrite = false;
  final writes = <String>[];

  @override
  Future<EduExamPlanDiskSnapshot> loadAllWithEpoch(String hostScope) async {
    await loadGate?.future;
    return (plans: Map.of(plans), epoch: 0);
  }

  @override
  Future<EduExamPlan?> updatePlan(
    String hostScope,
    String subjectId,
    EduExamPlan? Function(EduExamPlan? current) transform, {
    bool Function()? isCurrent,
  }) async {
    if (isCurrent?.call() == false) return plans[subjectId];
    writes.add(hostScope);
    final next = transform(plans[subjectId]);
    if (failNextWrite) {
      failNextWrite = false;
      throw const FileSystemException('simulated write failure');
    }
    if (next != null) plans[subjectId] = next;
    return next;
  }
}
