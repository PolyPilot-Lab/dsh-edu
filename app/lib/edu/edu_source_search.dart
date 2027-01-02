// Pure-Dart offline source lookup for DSH-EDU
// Home Desk native actions.
//
// Zero Flutter or lib/ui/ imports to obey test/arch/import_direction_test.dart.
// Every material page preview passes through [redactMaterialPages] so masked
// answer keys never leak into offline search hits or closed-book stems.

import 'dart:math' as math;

import '../state/study_ledger_state.dart';
import 'edu_bookshelf_model.dart';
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

final RegExp _kSearchPageNumberRe = RegExp(r'(?:^P\.|^第\s*|^page\s*)(\d+)', caseSensitive: false);

int? _resolvePageNumber(EduMaterialRecord material, String label) {
  for (final page in material.pages) {
    if (page.displayLabel == label) return page.pageNumber;
  }
  final parsed = _kSearchPageNumberRe.firstMatch(label.trim());
  if (parsed != null) {
    final number = int.tryParse(parsed.group(1)!);
    if (number != null && material.pageByNumber(number) != null) return number;
  }
  return material.pages.length == 1 ? material.pages.single.pageNumber : null;
}

final class _IndexedSourcePage {
  const _IndexedSourcePage({
    required this.pageLabel,
    required this.pageNumber,
    required this.safeText,
  });

  final String pageLabel;
  final int? pageNumber;
  final String safeText;
}

final class _IndexedSourceMaterial {
  const _IndexedSourceMaterial({
    required this.book,
    required this.material,
    required this.titleLower,
    required this.subjectLower,
    required this.materialPageLabel,
    required this.materialSnippet,
    required this.singlePageNumber,
    required this.pages,
  });

  final EduSubjectBook book;
  final EduMaterialRecord material;
  final String titleLower;
  final String subjectLower;
  final String materialPageLabel;
  final String materialSnippet;
  final int? singlePageNumber;
  final List<_IndexedSourcePage> pages;
}

/// Pre-redacted in-memory offline search index over an [EduBookshelfState].
///
/// Build once per bookshelf snapshot so typing in the search sheet does not
/// re-parse exam questions or re-run regex redaction on every rebuild.
final class EduSourceSearchIndex {
  EduSourceSearchIndex._(this._materials);

  factory EduSourceSearchIndex.fromBookshelf(EduBookshelfState bookshelf) {
    final indexed = <_IndexedSourceMaterial>[];
    for (final book in bookshelf.activeBooks) {
      final subjectLower = book.name.toLowerCase();
      for (final material in book.materials.reversed) {
        final parsedQuestions = eduQuestionsFromRecord(material);
        // Answer sections span pages. Index only chunks emitted by the same
        // whole-document pass that the source viewer uses.
        final safePages = <String, List<String>>{};
        final redacted = redactMaterialPages(
          material.pages,
          parsedQuestions,
          onSafePage: (label, text) => (safePages[label] ??= []).add(text),
        );
        final materialPageLabel = switch (material.pages.length) {
          0 => '原件',
          1 => material.pages.first.displayLabel,
          _ => '${material.pages.first.displayLabel} · 共 ${material.pages.length} 页',
        };
        final pages = <_IndexedSourcePage>[
          for (final entry in safePages.entries)
            _IndexedSourcePage(
              pageLabel: entry.key,
              pageNumber: _resolvePageNumber(material, entry.key),
              safeText: entry.value.join('\n\n'),
            ),
        ];
        indexed.add(
          _IndexedSourceMaterial(
            book: book,
            material: material,
            titleLower: material.fileName.toLowerCase(),
            subjectLower: subjectLower,
            materialPageLabel: materialPageLabel,
            materialSnippet: _compactSnippet(redacted.safePageText),
            singlePageNumber: material.pages.length == 1 ? material.pages.single.pageNumber : null,
            pages: List.unmodifiable(pages),
          ),
        );
      }
    }
    return EduSourceSearchIndex._(List.unmodifiable(indexed));
  }

  final List<_IndexedSourceMaterial> _materials;

  /// Searches pre-redacted pages offline without leaking masked answers.
  List<EduSourceSearchHit> search({
    String query = '',
    String? subjectId,
    int limit = 40,
  }) {
    final trimmedQuery = query.trim();
    final queryLower = trimmedQuery.toLowerCase();
    final tokens = _tokenizeQuery(trimmedQuery);
    final hits = <EduSourceSearchHit>[];

    for (final entry in _materials) {
      if (subjectId != null && subjectId.isNotEmpty && entry.book.id != subjectId) continue;

      if (trimmedQuery.isEmpty) {
        hits.add(
          EduSourceSearchHit(
            book: entry.book,
            material: entry.material,
            pageLabel: entry.materialPageLabel,
            excerpt: entry.materialSnippet,
            score: 1.0,
            pageNumber: entry.singlePageNumber,
          ),
        );
        if (hits.length >= limit) return hits;
        continue;
      }

      final metadataScore = _scoreMetadata(
        queryLower: queryLower,
        tokens: tokens,
        titleLower: entry.titleLower,
        subjectLower: entry.subjectLower,
      );

      var matchedPage = false;
      for (final page in entry.pages) {
        // Require a genuine body match before emitting a per-page hit so a
        // subject or filename match on a large PDF never floods the hit limit.
        final bodyScore = _scoreBody(
          queryLower: queryLower,
          tokens: tokens,
          body: page.safeText,
        );
        if (bodyScore <= 0) continue;
        matchedPage = true;
        hits.add(
          EduSourceSearchHit(
            book: entry.book,
            material: entry.material,
            pageLabel: page.pageLabel,
            excerpt: _extractMatchExcerpt(page.safeText, trimmedQuery, tokens),
            score: bodyScore + metadataScore,
            pageNumber: page.pageNumber,
          ),
        );
      }

      // If no individual page text matched (e.g. scanned image or title-only match),
      // still surface a single title/subject match cleanly without exposing answers.
      if (!matchedPage && metadataScore > 0) {
        hits.add(
          EduSourceSearchHit(
            book: entry.book,
            material: entry.material,
            pageLabel: entry.materialPageLabel,
            excerpt: entry.materialSnippet,
            score: metadataScore,
            pageNumber: entry.singlePageNumber,
          ),
        );
      }
    }

    hits.sort((a, b) => b.score.compareTo(a.score));
    return hits.length <= limit ? hits : hits.sublist(0, limit);
  }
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
}) => EduSourceSearchIndex.fromBookshelf(bookshelf).search(
  query: query,
  subjectId: subjectId,
  limit: limit,
);

/// Finds the bookshelf book and material referenced by [item], if still present
/// in an active subject.
({EduSubjectBook book, EduMaterialRecord material})? findMatchingMaterialForLedgerItem(
  EduBookshelfState bookshelf,
  StudyLedgerItem item,
) {
  final source = item.source?.trim() ?? '';
  if (source.isEmpty) return null;
  final book = bookshelf.bookByNameOrLedgerSubject(item.subject);
  if (book == null || book.archived) return null;
  final matches = book.materials.where((m) => m.fileName.trim() == source).toList();
  if (matches.length == 1 && !matches.single.scopedKeys) return (book: book, material: matches.single);
  final scoped = matches.where((material) =>
      item.key == '${book.effectiveLedgerSubject}/$source·${material.paperTag}' ||
      eduQuestionsFromRecord(material).any((q) =>
          eduLedgerKeyForQuestion(subject: book.effectiveLedgerSubject, question: q) == item.key));
  final unique = scoped.singleOrNull;
  return unique == null ? null : (book: book, material: unique);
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

double _scoreBody({
  required String queryLower,
  required List<String> tokens,
  required String body,
}) {
  final bodyLower = body.toLowerCase();
  var score = 0.0;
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
