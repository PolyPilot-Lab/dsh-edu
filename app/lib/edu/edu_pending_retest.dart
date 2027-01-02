import '../state/study_ledger_state.dart';
import 'edu_bookshelf_model.dart';
import 'edu_exam_splitter.dart';
import 'edu_micro_retest_queue.dart';
import 'edu_source_redaction.dart';
import 'edu_workspace_bridge.dart';

/// Use the drawer's active groups so archived subjects and their old names
/// cannot reappear. Due passes are absent from StudyLedger.pendingItems.
List<StudyLedgerItem> eduRetestTargets(Iterable<StudyLedgerItem> items, DateTime now) {
  final due = <StudyLedgerItem>[];
  final pending = <StudyLedgerItem>[];
  final seen = <String>{};
  for (final item in items) {
    if (item.isDueForRetest(now)) {
      if (seen.add(item.key)) due.add(item);
    } else if (item.pending && seen.add(item.key)) {
      pending.add(item);
    }
  }
  return [...due, ...pending];
}

/// A legacy key can contain the answer itself. Identify the record by its
/// position in the ledger, without copying its title, notes or source.
String eduRetestVariantDraft(StudyLedger ledger, StudyLedgerItem item) {
  final index = ledger.items.indexWhere((entry) => entry.key == item.key);
  final position = index < 0 ? '' : '原序第 ${index + 1} 条';
  return '闭卷复测。请针对学习账本$position（${item.subject}）的考点出一道换结构新题，使用新题号关联原题。'
      '只给题干，不给提示、答案或解析，等我独立作答后再核验。资料不足时先问我考点，核验前不要记录过关。';
}

/// Grades a pending-retest submission strictly through
/// [EduParsedQuestion.checkAnswer] so the UI and ledger persistence share one
/// authoritative verdict and unparseable input never leaks correctness.
EduAnswerVerification verifyPendingRetestAnswer(EduParsedQuestion question, String studentAnswer) {
  final trimmed = studentAnswer.trim();
  if (trimmed.isEmpty) {
    return const EduAnswerVerification(isCorrect: false, method: EduAnswerMatchMethod.empty, detail: '尚未输入作答内容');
  }
  final matched = question.checkAnswer(trimmed);
  if (matched == null) {
    return EduAnswerVerification(
      isCorrect: null,
      method: EduAnswerMatchMethod.manualSelfCheck,
      detail: question.isChoice ? '请填写选项字母。' : '暂时无法核验，请填写数值、分数或判断结果。',
    );
  }
  if (question.isChoice) {
    return EduAnswerVerification(
      isCorrect: matched,
      method: EduAnswerMatchMethod.normalizedText,
      detail: matched ? '选项核验通过' : '所选选项与参考答案不一致',
    );
  }
  return EduAnswerVerification(
    isCorrect: matched,
    method: EduAnswerMatchMethod.normalizedText,
    detail: matched ? '闭卷核验通过' : '与参考答案不一致',
  );
}

typedef EduPendingRetestCard = ({
  StudyLedgerItem original,
  EduParsedQuestion question,
  EduMicroRetestItem card,
  Set<String> samePromptKeys,
});

/// A key can be reimported, and the same question can have several keys.
/// Track exposure before constructing the queue, including non-due entries.
Map<String, EduPendingRetestCard> eduPendingRetestCards({
  required EduBookshelfState bookshelf,
  required StudyLedger ledger,
  required List<StudyLedgerItem> targets,
}) {
  final byKey = <String, ({EduParsedQuestion question, EduMicroRetestItem card})>{};
  final ambiguous = <String>{};
  final keysByStem = <String, Set<String>>{};
  for (final book in bookshelf.books) {
    for (final question in eduSprintQuestionsForBook(book)) {
      final key = eduLedgerKeyForQuestion(subject: book.effectiveLedgerSubject, question: question);
      final choice = question.correctOptionIndex;
      final card = EduMicroRetestItem(
        id: key,
        subject: book.name,
        prompt: question.buildStudentPrompt(),
        expectedAnswer: choice == null ? question.maskedAnswer : 'ABCDEFGH'[choice],
        solutionSteps: question.maskedExplanation ?? '',
        // Flash-recall micro-retest budget is 3 minutes; scale by difficulty
        // (30s/45s/60s) rather than first-pass exam sprint minutes.
        estimatedSeconds: 30 + (question.difficulty.clamp(1, 3) - 1) * 15,
      );
      keysByStem.putIfAbsent(card.normalizedStemKey, () => <String>{}).add(key);
      // Archived material may establish exposure, but cannot supply a card.
      if (book.archived) continue;
      if (byKey.containsKey(key)) ambiguous.add(key);
      byKey[key] = (question: question, card: card);
    }
  }

  final exposed = {
    for (final item in ledger.items)
      if (!item.canRetestOriginal) item.key,
  };
  final cards = <String, EduPendingRetestCard>{};
  for (final item in targets) {
    final match = byKey[item.key];
    if (match == null || ambiguous.contains(item.key) || !item.canRetestOriginal) continue;
    final (:question, :card) = match;
    if (!question.hasVerifiedAnswer ||
        question.missingFigure ||
        question.studentStem.trim().isEmpty ||
        question.checkAnswer(card.expectedAnswer) != true) {
      continue;
    }
    // A choice table can also carry an inline answer in its prompt column.
    final page = EduSourcePageRecord(pageNumber: 1, text: card.prompt);
    if (hasParenthesizedInlineAnswer(question) ||
        redactMaterialPages([page], const []).maskedAnswer != null) {
      continue;
    }
    final keys = keysByStem[card.normalizedStemKey]!;
    if (card.normalizedStemKey.isEmpty || keys.any(exposed.contains)) continue;
    cards[item.key] = (
      original: item,
      question: question,
      card: card.copyWith(dueAt: DateTime.tryParse(item.nextReviewAt ?? '')),
      samePromptKeys: keys,
    );
  }
  return cards;
}
