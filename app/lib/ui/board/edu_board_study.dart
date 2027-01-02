import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../board/edu_board_model.dart';
import '../../edu/edu_cheatsheet_exporter.dart';
import '../../edu/edu_workspace_bridge.dart';
import '../../state/edu_board_split_state.dart';
import '../../state/study_ledger_state.dart';
import 'edu_closed_book_gate.dart';

/// Bound closed-book gate & whiteboard curtain tracking session created by
/// [EduBoardStudy.openTrackedGate]. Enforces irreversible board-peek lockout
/// both in memory and in the persisted study ledger.
class EduBoardCurtainGateBinding {
  EduBoardCurtainGateBinding._({
    required StudyLedgerLocalWriter writer,
    required EduBoardDoc doc,
    required String originalKey,
    required String? sessionId,
    required String? variantKey,
    required void Function(bool passed)? score,
  }) : this._internal(
         writer,
         doc,
         originalKey,
         sessionId,
         variantKey?.trim().isEmpty ?? true ? null : variantKey!.trim(),
         score,
       );

  EduBoardCurtainGateBinding._internal(
    this._writer,
    this._doc,
    this._originalKey,
    this._sessionId,
    this._variantKey,
    this._score,
  );

  final StudyLedgerLocalWriter _writer;
  final EduBoardDoc _doc;
  final String _originalKey;
  final String? _sessionId;
  final String? _variantKey;
  final void Function(bool passed)? _score;

  bool _peekedBoard = false;
  Future<bool>? _peekWrite;

  /// Whether the student has lifted the closed-book whiteboard curtain during
  /// this gate attempt. Once `true`, [saveOutcome] can never record
  /// [EduGateOutcome.independentPass].
  bool get peekedBoard => _peekedBoard;

  /// Share pending writes and retain only confirmed exposure. A failed write
  /// leaves the curtain closed, so the student can retry without a penalty.
  Future<bool> onPeekBoard({String? reason}) {
    return _peekWrite ??= _recordPeek(reason).whenComplete(() {
      if (!_peekedBoard) _peekWrite = null;
    });
  }

  Future<bool> _recordPeek(String? reason) async {
    final note = (reason == null || reason.trim().isEmpty) ? '闭卷作答期间偷看白板推导' : reason.trim();
    if (!EduBoardExpandPolicyController.isTutorialBoardId(_doc.id)) {
      final saved = _variantKey != null
          ? await _writer.recordGateExposure(
              variantKey: _variantKey,
              originalKey: _originalKey,
              needsReview: false,
              sessionId: _sessionId,
              boardId: _doc.id,
              mistake: note,
            )
          : await _writer.recordAssist(
              key: _originalKey,
              sessionId: _sessionId,
              boardId: _doc.id,
              note: note,
            );
      if (!saved.ok) return false;
    }
    _peekedBoard = true;
    _score?.call(false);
    return true;
  }

  /// Persists the final closed-book outcome, strictly preventing
  /// [EduGateOutcome.independentPass] whenever [peekedBoard] is `true`.
  Future<String?> saveOutcome(EduClosedBookResult result) async {
    if (_peekWrite != null) {
      await _peekWrite;
    }
    // Both keys were already updated atomically when the curtain opened.
    if (_peekedBoard && result.outcome == EduGateOutcome.peekedHint && _variantKey == result.variantKey.trim()) {
      return null;
    }
    final effectiveResult =
        _peekedBoard &&
            (result.outcome == EduGateOutcome.independentPass || result.outcome == EduGateOutcome.selfChecked)
        ? EduClosedBookResult(
            variantKey: result.variantKey,
            originalKey: result.originalKey,
            outcome: EduGateOutcome.peekedHint,
            studentAnswer: result.studentAnswer,
            mistakeReason: result.mistakeReason ?? '闭卷作答期间已查看白板',
            confident: result.confident,
          )
        : result;
    return _saveGateOutcome(
      writer: _writer,
      doc: _doc,
      key: _originalKey,
      sessionId: _sessionId,
      score: _score,
      result: effectiveResult,
    );
  }
}

Future<String?> _saveGateOutcome({
  required StudyLedgerLocalWriter writer,
  required EduBoardDoc doc,
  required String key,
  required String? sessionId,
  required void Function(bool passed)? score,
  required EduClosedBookResult result,
}) async {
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
    if (saved.item?.status == StudyItemStatus.assistedOrGap) return '本轮已看提示，已记为受助状态。';
  } else {
    score?.call(result.outcome == EduGateOutcome.independentPass);
  }
  return null;
}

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

  /// Honestly records a closed-book whiteboard curtain peek to the study ledger
  /// so the student cannot subsequently claim an unassisted pass on this item.
  Future<bool> recordCurtainPeek(
    EduBoardDoc doc, {
    String? variantKey,
    String? reason,
  }) async {
    if (EduBoardExpandPolicyController.isTutorialBoardId(doc.id)) return true;
    final key = doc.effectiveLedgerKey;
    final score = container.read(eduSprintControllerProvider.notifier).bindQuestion(key, sessionId);
    score?.call(false);
    final trimmedVariant = variantKey?.trim();
    final note = (reason == null || reason.trim().isEmpty) ? '闭卷遮罩查看白板推导' : reason.trim();
    if (trimmedVariant != null && trimmedVariant.isNotEmpty) {
      final writer = container.read(studyLedgerWriterProvider);
      final result = await writer.recordGateExposure(
        variantKey: trimmedVariant,
        originalKey: key,
        needsReview: false,
        sessionId: sessionId,
        boardId: doc.id,
        mistake: note,
      );
      return result.ok;
    }
    final result = await recordLocalAssist(
      container,
      key: key,
      sessionId: sessionId,
      boardId: doc.id,
      note: note,
    );
    return result.ok;
  }

  /// Bind at gate opening, before an async write or a change of sprint.
  Future<String?> Function(EduClosedBookResult) openGate(EduBoardDoc doc) {
    final writer = container.read(studyLedgerWriterProvider);
    final key = doc.effectiveLedgerKey;
    final score = container.read(eduSprintControllerProvider.notifier).bindQuestion(key, sessionId);
    return (result) => _saveGateOutcome(
      writer: writer,
      doc: doc,
      key: key,
      sessionId: sessionId,
      score: score,
      result: result,
    );
  }

  /// Opens a tracked closed-book gate binding pairing [EduBoardCurtain] peek
  /// logging with irreversible [EduClosedBookGatePanel] outcome persistence.
  EduBoardCurtainGateBinding openTrackedGate(EduBoardDoc doc, {String? variantKey}) {
    final writer = container.read(studyLedgerWriterProvider);
    final key = doc.effectiveLedgerKey;
    final score = container.read(eduSprintControllerProvider.notifier).bindQuestion(key, sessionId);
    return EduBoardCurtainGateBinding._(
      writer: writer,
      doc: doc,
      originalKey: key,
      sessionId: sessionId,
      variantKey: variantKey,
      score: score,
    );
  }

  /// Distills cram-sheet entries from [doc] and the active [StudyLedger] for
  /// 1-tap opening of the interactive cram sheet after a study gate.
  List<EduCheatSheetEntry> buildCheatSheetEntries(
    EduBoardDoc doc, {
    List<EduBoardDoc> extraBoards = const [],
    StudyLedger? ledger,
  }) {
    final activeLedger = ledger ?? container.read(studyLedgerProvider).value;
    return EduCheatSheetExporter.fromBoardDocsAndLedger(
      boards: [doc, ...extraBoards],
      ledger: activeLedger,
    );
  }
}
