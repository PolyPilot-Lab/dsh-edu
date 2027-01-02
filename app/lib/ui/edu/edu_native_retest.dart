import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../edu/edu_bookshelf_model.dart';
import '../../edu/edu_bookshelf_store.dart';
import '../../edu/edu_exam_splitter.dart';
import '../../edu/edu_micro_retest_queue.dart';
import '../../edu/edu_pending_retest.dart';
import '../../edu/edu_source_redaction.dart';
import '../../edu/edu_source_search.dart';
import '../../edu/edu_workspace_bridge.dart' show eduLedgerKeyForQuestion;
import '../../state/compose_inbox.dart';
import '../../state/edu_host_scope.dart';
import '../../state/sessions_state.dart';
import '../../state/study_ledger_state.dart';
import 'edu_micro_retest_sheet.dart';
import 'edu_source_viewer_sheet.dart';

final RegExp _kViewerPageNumRe = RegExp(r'(?:^P\.|^第\s*|^page\s*)(\d+)', caseSensitive: false);

bool _questionMatchesPageNumber(String label, int pageNumber) {
  final match = _kViewerPageNumRe.firstMatch(label.trim());
  return match != null && int.tryParse(match.group(1)!) == pageNumber;
}

/// Opens [EduSourceViewerSheet] for [record] while pinning the active host
/// scope so answer-view recording cannot write across a host switch.
///
/// When [targetPageNumber] or [targetPageLabel] is provided (for example from
/// an offline search hit), whole-document answer redaction still runs first so
/// cross-page answer keys remain masked, then the viewer focuses that page.
Future<void> showEduMaterialSourceViewer(
  BuildContext context,
  WidgetRef ref,
  EduSubjectBook book,
  EduMaterialRecord record, {
  String? highlightQuery,
  int? targetPageNumber,
  String? targetPageLabel,
  ValueChanged<EduSourceSnippet>? onSendToBoard,
  EduSourceDelete? onDeleteMaterial,
}) async {
  if (!context.mounted) return;
  final container = ProviderScope.containerOf(context, listen: false);
  final hostScope = ref.read(eduHostScopeProvider);
  final pages = record.pages;
  final parsedQuestions = eduQuestionsFromRecord(record);
  final safePages = <String, List<String>>{};
  final redacted = redactMaterialPages(
    pages,
    parsedQuestions,
    onSafePage: (targetPageNumber != null || targetPageLabel != null)
        ? (label, text) => (safePages[label] ??= []).add(text)
        : null,
  );

  final matchedPage = targetPageNumber == null ? null : record.pageByNumber(targetPageNumber);
  final resolvedTargetLabel = matchedPage?.displayLabel ?? targetPageLabel?.trim();
  final focusingPage = resolvedTargetLabel != null && resolvedTargetLabel.isNotEmpty && pages.length > 1;

  final String pageLabel;
  final String pageText;
  final List<EduParsedQuestion> viewerQuestions;
  final String? maskedAnswer;

  if (focusingPage) {
    pageLabel = resolvedTargetLabel;
    final targetSafeText =
        safePages[resolvedTargetLabel]?.join('\n\n') ??
        (targetPageLabel != null ? safePages[targetPageLabel.trim()]?.join('\n\n') : null);
    final pageQuestions = [
      for (final q in parsedQuestions)
        if (q.pageLabel == resolvedTargetLabel ||
            (targetPageLabel != null && q.pageLabel == targetPageLabel.trim()) ||
            (targetPageNumber != null && _questionMatchesPageNumber(q.pageLabel, targetPageNumber)))
          q,
    ];
    if (pageQuestions.any((q) => q.hasMaskedSolution)) {
      viewerQuestions = pageQuestions;
      pageText = targetSafeText ?? redacted.safePageText;
      maskedAnswer = null;
    } else {
      viewerQuestions = const [];
      pageText = targetSafeText ?? redacted.safePageText;
      maskedAnswer = targetSafeText != null && parsedQuestions.any((q) => q.hasMaskedSolution)
          ? null
          : redacted.maskedAnswer;
    }
  } else {
    pageLabel = switch (pages.length) {
      0 => '原件',
      1 => pages.first.displayLabel,
      _ when record.warning?.trim().isNotEmpty ?? false => '${pages.first.displayLabel} – ${pages.last.displayLabel}',
      _ => '${pages.first.displayLabel} · 共 ${pages.length} 页',
    };
    pageText = redacted.safePageText;
    viewerQuestions = parsedQuestions;
    maskedAnswer = redacted.maskedAnswer;
  }

  final snippet = EduSourceSnippet(
    fileName: record.fileName,
    pageLabel: pageLabel,
    pageText: pageText,
    highlightQuery: highlightQuery != null && highlightQuery.trim().isNotEmpty ? highlightQuery.trim() : null,
    maskedAnswer: maskedAnswer,
    subject: book.name,
  );
  final ledgerSubject = book.effectiveLedgerSubject.trim();
  final sourceTag = record.scopedKeys && parsedQuestions.isEmpty ? '·${record.paperTag}' : '';
  final ledgerKey = '${ledgerSubject.isEmpty ? '未分科' : ledgerSubject}/${record.fileName}$sourceTag';
  final fileName = record.fileName;

  bool hostMatches() {
    try {
      return container.read(eduHostScopeProvider) == hostScope;
    } on StateError {
      return false;
    }
  }

  await showEduSourceViewerSheet(
    context,
    snippet: snippet,
    extractionWarning: record.warning,
    isCurrent: () => context.mounted && hostMatches(),
    onDeleteMaterial: onDeleteMaterial,
    onSendToBoard: onSendToBoard,
    material: (
      questions: viewerQuestions,
      recordView: (question) async {
        if (!hostMatches()) return false;
        // A raw key with no reliable mapping can expose the whole paper.
        final viewed = question == null ? parsedQuestions : [question];
        final keys = viewed.map((q) => eduLedgerKeyForQuestion(subject: ledgerSubject, question: q));
        final result = await container.read(studyLedgerWriterProvider).recordView(
          key: keys.firstOrNull ?? ledgerKey,
          relatedKeys: keys.skip(1),
          source: fileName,
          sourceRef: question?.pageLabel ?? pageLabel,
          note: '在原页溯源层查看了参考答案',
        );
        return result.ok && hostMatches();
      },
    ),
  );
}

/// Native resume for a [StudyLedgerItem]: selects its listed conversation,
/// opens the matching bookshelf material in [EduSourceViewerSheet], or
/// launches [showNativeLedgerRetest] without inserting any chat prompt.
Future<void> openEduLedgerItemNative(
  BuildContext context,
  WidgetRef ref,
  StudyLedgerItem item, {
  DateTime? now,
  VoidCallback? onSelectedSession,
  Future<void> Function(EduSubjectBook book, EduMaterialRecord material)? onOpenMaterial,
}) async {
  final id = item.sessionId;
  final listed = id.isNotEmpty && (ref.read(sessionsProvider).value?.any((s) => s.sessionId == id) ?? false);
  if (listed) {
    ref.read(currentSessionProvider.notifier).select(id);
    onSelectedSession?.call();
    return;
  }
  final hostScope = ref.read(eduHostScopeProvider);
  try {
    await ref.read(eduBookshelfProvider.notifier).ready;
  } on EduBookshelfReadException {
    // Fall through to in-memory snapshot or retest when disk read fails.
  }
  if (!context.mounted || ref.read(eduHostScopeProvider) != hostScope) return;
  final bookshelf = ref.read(eduBookshelfProvider);
  final matched = findMatchingMaterialForLedgerItem(bookshelf, item);
  if (matched != null) {
    if (onOpenMaterial != null) {
      await onOpenMaterial(matched.book, matched.material);
    } else {
      await showEduMaterialSourceViewer(context, ref, matched.book, matched.material);
    }
    return;
  }
  await showNativeLedgerRetest(context, ref, [item], now: now);
}

/// Keep the caller alive underneath the modal. Closing a phone drawer first
/// would dispose its ref before the learner submits the first answer.
Future<void> showNativeLedgerRetest(
  BuildContext context,
  WidgetRef ref,
  List<StudyLedgerItem> items, {
  DateTime? now,
}) async {
  final origin = ComposeOrigin.capture(ref);
  final host = ref.read(eduHostScopeProvider);
  var ledger = ref.read(studyLedgerProvider).value;
  if (ledger == null) {
    try {
      ledger = await ref.read(studyLedgerProvider.future);
    } catch (_) {
      ledger = null;
    }
    if (!context.mounted || !origin.isCurrent(ref) || ref.read(eduHostScopeProvider) != host) return;
  }
  final shelf = ref.read(eduBookshelfProvider);
  final when = now ?? DateTime.now();
  final targets = eduRetestTargets(items, when);
  final cards = ledger == null
      ? const <String, EduPendingRetestCard>{}
      : eduPendingRetestCards(bookshelf: shelf, ledger: ledger, targets: targets);
  final queue = EduMicroRetestQueue.buildQueue([for (final entry in cards.values) entry.card], now: when);
  if (queue.isEmpty) {
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('暂无可直接复测的原题'),
        content: const Text('已看过答案的题目需要换题复测。缺少题干或参考答案时，请先补充资料。'),
        actions: [TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('知道了'))],
      ),
    );
    return;
  }

  final writer = ref.read(studyLedgerWriterProvider);
  ModalRoute<dynamic>? sheetRoute;
  bool current() =>
      context.mounted &&
      origin.isCurrent(ref) &&
      host == ref.read(eduHostScopeProvider) &&
      identical(shelf, ref.read(eduBookshelfProvider));
  await showEduMicroRetestSheet(
    context,
    items: queue,
    autoBuildQueue: false,
    now: when,
    verifyAnswer: (item, studentAnswer) {
      final entry = cards[item.id];
      if (entry == null) {
        return verifyMicroRetestAnswer(item.expectedAnswer, studentAnswer, acceptedAliases: item.acceptedAliases);
      }
      final verdict = entry.question.checkAnswer(studentAnswer);
      if (verdict == null) {
        return const EduAnswerVerification(
          isCorrect: false,
          method: EduAnswerMatchMethod.normalizedText,
          detail: '无法核验的作答格式',
        );
      }
      return EduAnswerVerification(
        isCorrect: verdict,
        method: EduAnswerMatchMethod.normalizedText,
        detail: verdict ? '客观题核验通过' : '与参考答案不一致',
      );
    },
    wrap: (sheet) => Consumer(
      builder: (route, owner, _) {
        sheetRoute = ModalRoute.of(route);
        owner.watch(eduHostScopeProvider);
        owner.watch(currentSessionProvider);
        owner.watch(eduBookshelfProvider);
        if (current()) return sheet;
        return Material(
          child: Center(
            child: TextButton(onPressed: () => Navigator.of(route).maybePop(), child: const Text('复测来源已变更，点击关闭')),
          ),
        );
      },
    ),
    onRecord: (item, answer, passed) async {
      const stale = '主机、会话或题目已变更，请重新打开复测。';
      if (!current()) return stale;
      final entry = cards[item.id]!;
      final verdict = answer == null ? false : entry.question.checkAnswer(answer);
      if (answer != null && verdict == null) {
        // Reject unparseable input solely from the question type and student
        // text so invalid formats can never leak a zero-penalty oracle.
        return entry.question.isChoice ? '请填写选项字母。' : '暂时无法核验，请填写数值、分数或判断结果。';
      }
      final result = await writer.recordPendingRetest(
        original: entry.original,
        passed: answer != null && verdict == true,
        samePromptKeys: entry.samePromptKeys,
        isCurrent: () => sheetRoute?.isCurrent == true && current(),
        now: now,
      );
      if (!current()) return stale;
      if (result.blocked != null) {
        bumpStudyLedger(ref);
        return stale;
      }
      return result.ok ? null : '复测记录未保存，请重试。';
    },
  );
}
