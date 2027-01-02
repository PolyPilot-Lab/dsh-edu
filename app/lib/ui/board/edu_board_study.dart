import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../board/edu_board_model.dart';
import '../../edu/edu_workspace_bridge.dart';
import '../../state/edu_board_split_state.dart';
import '../../state/study_ledger_state.dart';
import 'edu_closed_book_gate.dart';

/// All board hosts use the visible document, including after a live voice switch.
class EduBoardStudy {
  const EduBoardStudy(this.container, this.sessionId);

  final ProviderContainer container;
  final String? sessionId;

  Future<bool> reveal(EduBoardDoc doc, EduBoardStep step) async {
    if (EduBoardExpandPolicyController.isTutorialBoardId(doc.id)) return true;
    final result = await recordLocalAssist(
      container,
      key: doc.effectiveLedgerKey,
      sessionId: sessionId,
      boardId: doc.id,
      note: '白板展开提示/结论：${step.title}',
    );
    return result.ok;
  }

  /// Bind at gate opening, before an async write or a change of sprint.
  Future<String?> Function(EduClosedBookResult) openGate(EduBoardDoc doc) {
    final writer = container.read(studyLedgerWriterProvider);
    final key = doc.effectiveLedgerKey;
    final score = container.read(eduSprintControllerProvider.notifier).bindQuestion(key, sessionId);
    return (result) async {
      final variant = result.variantKey.trim();
      final saved = switch (result.outcome) {
        EduGateOutcome.independentPass => await writer.recordIndependentPass(
          key: variant,
          variantOf: variant == key ? null : key,
          sessionId: sessionId,
          boardId: doc.id,
          note: '白板闭卷复测独立通过',
        ),
        EduGateOutcome.selfChecked => await writer.recordSelfCheck(
          key: key,
          sessionId: sessionId,
          boardId: doc.id,
          note: '白板闭卷自核要点齐全',
        ),
        EduGateOutcome.needsReview || EduGateOutcome.peekedHint => await writer.recordGateExposure(
          variantKey: variant,
          originalKey: key,
          needsReview: result.outcome == EduGateOutcome.needsReview,
          sessionId: sessionId,
          boardId: doc.id,
          mistake: result.mistakeReason,
        ),
        EduGateOutcome.skipped => null,
      };
      if (saved == null) return null;
      if (!saved.ok) {
        if (saved.blocked != null) score?.call(false);
        return saved.message ?? '学习账本写入失败，请检查存储空间后重试。';
      }
      if (result.outcome == EduGateOutcome.selfChecked) {
        if (saved.item?.status == StudyItemStatus.assistedOrGap) return '这道题曾看过答案或用过提示，还需换题独立做对。';
      } else {
        score?.call(result.outcome == EduGateOutcome.independentPass);
      }
      return null;
    };
  }
}
