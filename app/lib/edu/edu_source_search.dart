// Pure-Dart offline source lookup and micro-retest item builders for DSH-EDU
// Home Desk native actions.
//
// Zero Flutter or lib/ui/ imports to obey test/arch/import_direction_test.dart.
// Every material page preview passes through [redactMaterialPages] so masked
// answer keys never leak into offline search hits or closed-book stems.

import 'dart:math' as math;

import '../state/study_ledger_state.dart';
import 'edu_bookshelf_model.dart';
import 'edu_exam_splitter.dart';
import 'edu_micro_retest_queue.dart';
import 'edu_source_redaction.dart';
import 'edu_workspace_bridge.dart' show eduLedgerKeyForQuestion;

/// One offline search match against an imported material in the bookshelf.
final class EduSourceSearchHit {
  const EduSourceSearchHit({
    required this.book,
    required this.material,
    required this.pageLabel,
    required this.excerpt,
    required this.score,
    this.pageNumber,
  });

  final EduSubjectBook book;
  final EduMaterialRecord material;
  final String pageLabel;
  final String excerpt;
  final double score;
  final int? pageNumber;
}

/// Searches active bookshelf materials offline using redacted student-safe page
/// text so masked reference answers never match or leak into previews.
///
/// When [query] is empty, returns recent materials/pages so users can browse
/// immediately on opening the lookup sheet.
List<EduSourceSearchHit> searchEduBookshelfSources(
  EduBookshelfState bookshelf, {
  String query = '',
  String? subjectId,
  int limit = 40,
}) {
  final trimmedQuery = query.trim();
  final tokens = _tokenizeQuery(trimmedQuery);
  final hits = <EduSourceSearchHit>[];

  for (final book in bookshelf.activeBooks) {
    if (subjectId != null && subjectId.isNotEmpty && book.id != subjectId) continue;
    for (final material in book.materials.reversed) {
      final parsedQuestions = eduQuestionsFromRecord(material);
      final titleLower = material.fileName.toLowerCase();
      final subjectLower = book.name.toLowerCase();

      if (trimmedQuery.isEmpty) {
        final redacted = redactMaterialPages(material.pages, parsedQuestions);
        final pageLabel = switch (material.pages.length) {
          0 => '原件',
          1 => material.pages.first.displayLabel,
          _ => '${material.pages.first.displayLabel} · 共 ${material.pages.length} 页',
        };
        hits.add(
          EduSourceSearchHit(
            book: book,
            material: material,
            pageLabel: pageLabel,
            excerpt: _compactSnippet(redacted.safePageText),
            score: 1.0,
            pageNumber: material.pages.firstOrNull?.pageNumber,
          ),
        );
        if (hits.length >= limit) return hits;
        continue;
      }

      var matchedPage = false;
      for (final page in material.pages) {
        final pageQuestions = [
          for (final q in parsedQuestions)
            if (q.pageLabel == page.displayLabel) q,
        ];
        final redacted = redactMaterialPages([page], pageQuestions);
        final safeText = redacted.safePageText;
        final score = _scoreText(
          queryLower: trimmedQuery.toLowerCase(),
          tokens: tokens,
          titleLower: titleLower,
          subjectLower: subjectLower,
          body: safeText,
        );
        if (score <= 0) continue;
        matchedPage = true;
        hits.add(
          EduSourceSearchHit(
            book: book,
            material: material,
            pageLabel: page.displayLabel,
            excerpt: _extractMatchExcerpt(safeText, trimmedQuery, tokens),
            score: score,
            pageNumber: page.pageNumber,
          ),
        );
      }

      // If no individual page text matched (e.g. scanned image or title-only match),
      // still surface a title/subject match cleanly without exposing answers.
      if (!matchedPage) {
        final titleScore = _scoreMetadata(
          queryLower: trimmedQuery.toLowerCase(),
          tokens: tokens,
          titleLower: titleLower,
          subjectLower: subjectLower,
        );
        if (titleScore > 0) {
          final redacted = redactMaterialPages(material.pages, parsedQuestions);
          final pageLabel = switch (material.pages.length) {
            0 => '原件',
            1 => material.pages.first.displayLabel,
            _ => '${material.pages.first.displayLabel} · 共 ${material.pages.length} 页',
          };
          hits.add(
            EduSourceSearchHit(
              book: book,
              material: material,
              pageLabel: pageLabel,
              excerpt: _compactSnippet(redacted.safePageText),
              score: titleScore,
              pageNumber: material.pages.firstOrNull?.pageNumber,
            ),
          );
        }
      }
    }
  }

  hits.sort((a, b) => b.score.compareTo(a.score));
  return hits.length <= limit ? hits : hits.sublist(0, limit);
}

/// Finds the bookshelf book and material referenced by [item], if still present
/// in an active subject.
({EduSubjectBook book, EduMaterialRecord material})? findMatchingMaterialForLedgerItem(
  EduBookshelfState bookshelf,
  StudyLedgerItem item,
) {
  final source = item.source?.trim() ?? '';
  if (source.isEmpty) return null;
  final sourceLower = source.toLowerCase();
  final subjectNorm = normalizeEduSubjectName(item.subject);

  ({EduSubjectBook book, EduMaterialRecord material})? fallback;
  for (final book in bookshelf.activeBooks) {
    final sameSubject =
        normalizeEduSubjectName(book.name) == subjectNorm ||
        normalizeEduSubjectName(book.effectiveLedgerSubject) == subjectNorm;
    for (final material in book.materials.reversed) {
      final nameLower = material.fileName.toLowerCase();
      final matchesName =
          nameLower == sourceLower || nameLower.contains(sourceLower) || sourceLower.contains(nameLower);
      if (!matchesName) continue;
      if (sameSubject) return (book: book, material: material);
      fallback ??= (book: book, material: material);
    }
  }
  return fallback;
}

/// Builds answer-masked [EduMicroRetestItem] cards from [ledgerItems], enriching
/// stems and machine-checkable answers from matching bookshelf materials without
/// ever leaking reference answers into [EduMicroRetestItem.prompt].
List<EduMicroRetestItem> buildMicroRetestItemsForLedger({
  required List<StudyLedgerItem> ledgerItems,
  required EduBookshelfState bookshelf,
  String? subjectFilter,
  DateTime? now,
}) {
  final effectiveNow = now ?? DateTime.now();
  final filterNorm = subjectFilter == null || subjectFilter.trim().isEmpty
      ? null
      : normalizeEduSubjectName(subjectFilter);

  // Build quick lookup of parsed questions by canonical ledger key across active books.
  final questionByKey = <String, ({EduParsedQuestion question, String subjectName})>{};
  for (final book in bookshelf.activeBooks) {
    final ledgerSubject = book.effectiveLedgerSubject;
    for (final material in book.materials) {
      for (final q in eduQuestionsFromRecord(material)) {
        final key = eduLedgerKeyForQuestion(subject: ledgerSubject, question: q);
        questionByKey[key] = (question: q, subjectName: book.name);
      }
    }
  }

  final results = <EduMicroRetestItem>[];
  final seenIds = <String>{};
  for (final item in ledgerItems) {
    final book = bookshelf.bookByNameOrLedgerSubject(item.subject);
    if (book != null && book.archived) continue;
    final displaySubject = book?.name ?? (item.subject.trim().isEmpty ? '通用' : item.subject.trim());
    if (filterNorm != null &&
        normalizeEduSubjectName(displaySubject) != filterNorm &&
        normalizeEduSubjectName(item.subject) != filterNorm) {
      continue;
    }
    if (!seenIds.add(item.key)) continue;

    final matched = questionByKey[item.key];
    final q = matched?.question;
    final stem = q != null
        ? q.buildStudentPrompt().trim()
        : _fallbackStemForLedgerItem(item, displaySubject);
    final solution = q?.maskedExplanation?.trim().isNotEmpty == true
        ? q!.maskedExplanation!.trim()
        : (q?.maskedAnswer?.trim() ?? '');
    final expected = q?.maskedAnswer?.trim();
    final sourceRef = [
      if (item.source?.trim().isNotEmpty == true) item.source!.trim(),
      if (item.sourceRef?.trim().isNotEmpty == true) item.sourceRef!.trim(),
    ].join(' · ');

    results.add(
      EduMicroRetestItem(
        id: item.key,
        subject: displaySubject,
        topic: q?.topic.trim().isNotEmpty == true ? q!.topic.trim() : displaySubject,
        prompt: stem,
        expectedAnswer: expected != null && expected.isNotEmpty ? expected : null,
        solutionSteps: solution,
        sourceRef: sourceRef.isEmpty ? null : sourceRef,
        dueAt: (item.nextReviewAt != null ? DateTime.tryParse(item.nextReviewAt!) : null) ?? effectiveNow,
        lastReviewedAt: DateTime.tryParse(item.updatedAt),
        pastAttempts: math.max(1, item.reviewStage + 1),
        pastMistakes: item.status == StudyItemStatus.independentPass ? 0 : 1,
        masteryScore: item.status == StudyItemStatus.independentPass ? 0.72 : 0.30,
      ),
    );
  }
  return results;
}

String _fallbackStemForLedgerItem(StudyLedgerItem item, String displaySubject) {
  final parts = <String>[
    '重新独立完成这道题：$displaySubject · ${item.title}',
    if (item.source?.trim().isNotEmpty == true) '来源：《${item.source!.trim()}》',
    '先不看提示，写下你的思路和结果。',
  ];
  return parts.join('\n');
}

List<String> _tokenizeQuery(String query) {
  if (query.isEmpty) return const [];
  return query
      .toLowerCase()
      .split(RegExp(r'[\s,，。；;、/]+'))
      .where((t) => t.isNotEmpty)
      .toSet()
      .toList(growable: false);
}

double _scoreMetadata({
  required String queryLower,
  required List<String> tokens,
  required String titleLower,
  required String subjectLower,
}) {
  var score = 0.0;
  if (titleLower.contains(queryLower)) score += 6.0;
  if (subjectLower.contains(queryLower)) score += 3.5;
  for (final token in tokens) {
    if (titleLower.contains(token)) score += 2.2;
    if (subjectLower.contains(token)) score += 1.2;
  }
  return score;
}

double _scoreText({
  required String queryLower,
  required List<String> tokens,
  required String titleLower,
  required String subjectLower,
  required String body,
}) {
  final bodyLower = body.toLowerCase();
  var score = _scoreMetadata(
    queryLower: queryLower,
    tokens: tokens,
    titleLower: titleLower,
    subjectLower: subjectLower,
  );
  if (bodyLower.contains(queryLower)) {
    score += 8.0;
  }
  var matchedTokens = 0;
  for (final token in tokens) {
    if (bodyLower.contains(token)) {
      matchedTokens++;
      score += 2.5;
    }
  }
  if (tokens.length > 1 && matchedTokens == tokens.length) {
    score += 4.0;
  }
  return score;
}

String _extractMatchExcerpt(String text, String query, List<String> tokens) {
  final collapsed = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (collapsed.isEmpty) return '暂无可检索文本，点击查看原件';
  final lower = collapsed.toLowerCase();
  var idx = lower.indexOf(query.toLowerCase());
  if (idx < 0) {
    for (final t in tokens) {
      idx = lower.indexOf(t);
      if (idx >= 0) break;
    }
  }
  if (idx < 0) return _compactSnippet(collapsed);
  final start = math.max(0, idx - 24);
  final end = math.min(collapsed.length, start + 110);
  final prefix = start > 0 ? '…' : '';
  final suffix = end < collapsed.length ? '…' : '';
  return '$prefix${collapsed.substring(start, end)}$suffix';
}

String _compactSnippet(String text) {
  final collapsed = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (collapsed.isEmpty) return '点击查看讲义原件';
  if (collapsed.length <= 96) return collapsed;
  return '${collapsed.substring(0, 96)}…';
}
