// 1-Click Exam Cheat-Sheet (2-Column Printable Academic HTML & Clean Markdown)
// and Anki 2.1+ TSV Deck Exporter for DSH-EDU.
//
// Auto-distills unmastered/weak items, key formulas, core ideas, and pitfall
// callouts from [EduBoardDoc] and [StudyLedgerItem] with strict HTML entity
// escaping and exact 4-column Anki TSV sanitization.
//
// Kept free of `lib/ui/` imports to obey `test/arch/import_direction_test.dart`.

import '../board/edu_board_model.dart';
import '../state/study_ledger_state.dart';
import 'edu_bookshelf_model.dart' show normalizeEduSubjectName;

/// One distilled study entry ready for exam cram sheets and Anki decks.
final class EduCheatSheetEntry {
  const EduCheatSheetEntry({
    required this.subject,
    required this.title,
    this.formula,
    required this.keyIdea,
    String? trapWarning,
    this.firstStepHints = const [],
    this.examTrapWarnings = const [],
    required this.masteryScore,
    this.sourceRef,
    this.boardId,
    this.tags = const [],
  }) : _legacyTrapWarning = trapWarning;

  final String subject;
  final String title;
  final String? formula;
  final String keyIdea;
  final String? _legacyTrapWarning;

  /// Backwards-compatible joined view of [effectiveTrapWarnings].
  String? get trapWarning {
    final traps = effectiveTrapWarnings;
    return traps.isEmpty ? null : traps.join('；');
  }

  /// High-priority "第一步触发词" cues showing how to start solving immediately.
  final List<String> firstStepHints;

  /// Structured "易错陷阱" warnings merged with legacy [trapWarning] on export.
  final List<String> examTrapWarnings;

  /// Mastery score in `0.0..1.0` (`< 0.85` is treated as weak / needs review).
  final double masteryScore;
  final String? sourceRef;
  final String? boardId;
  final List<String> tags;

  double get clampedMastery => masteryScore.clamp(0.0, 1.0);

  bool get isWeak => clampedMastery < EduCheatSheetOptions.defaultWeakThreshold;

  /// Deduplicated non-empty first-step cues ready for display or export.
  List<String> get effectiveFirstStepHints => _dedupeStrings(firstStepHints);

  /// Deduplicated union of [trapWarning] and [examTrapWarnings].
  List<String> get effectiveTrapWarnings {
    final structured = _dedupeStrings(examTrapWarnings);
    final legacy = _legacyTrapWarning?.trim();
    if (legacy == null || legacy.isEmpty) return structured;
    if (structured.isEmpty) return [legacy];
    if (structured.join('；') == legacy) return structured;
    return _dedupeStrings([legacy, ...structured]);
  }

  bool get hasFormula => formula != null && formula!.trim().isNotEmpty;

  bool get hasFirstStepHint => effectiveFirstStepHints.isNotEmpty;

  bool get hasTrapWarning => effectiveTrapWarnings.isNotEmpty;

  EduCheatSheetEntry copyWith({
    String? subject,
    String? title,
    String? formula,
    String? keyIdea,
    String? trapWarning,
    List<String>? firstStepHints,
    List<String>? examTrapWarnings,
    double? masteryScore,
    String? sourceRef,
    String? boardId,
    List<String>? tags,
  }) => EduCheatSheetEntry(
    subject: subject ?? this.subject,
    title: title ?? this.title,
    formula: formula ?? this.formula,
    keyIdea: keyIdea ?? this.keyIdea,
    trapWarning: trapWarning ?? (examTrapWarnings != null ? null : _legacyTrapWarning),
    firstStepHints: firstStepHints == null ? this.firstStepHints : List.unmodifiable(firstStepHints),
    examTrapWarnings: examTrapWarnings != null
        ? List.unmodifiable(examTrapWarnings)
        : (trapWarning != null ? const [] : this.examTrapWarnings),
    masteryScore: masteryScore ?? this.masteryScore,
    sourceRef: sourceRef ?? this.sourceRef,
    boardId: boardId ?? this.boardId,
    tags: tags == null ? this.tags : List.unmodifiable(tags),
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduCheatSheetEntry &&
          subject == other.subject &&
          title == other.title &&
          formula == other.formula &&
          keyIdea == other.keyIdea &&
          _listEquals(effectiveFirstStepHints, other.effectiveFirstStepHints) &&
          _listEquals(effectiveTrapWarnings, other.effectiveTrapWarnings) &&
          masteryScore == other.masteryScore &&
          sourceRef == other.sourceRef &&
          boardId == other.boardId &&
          _listEquals(tags, other.tags);

  @override
  int get hashCode => Object.hash(
    subject,
    title,
    formula,
    keyIdea,
    Object.hashAll(effectiveFirstStepHints),
    Object.hashAll(effectiveTrapWarnings),
    masteryScore,
    sourceRef,
    boardId,
    Object.hashAll(tags),
  );

  @override
  String toString() =>
      'EduCheatSheetEntry(subject: $subject, title: $title, mastery: ${(clampedMastery * 100).round()}%)';
}

/// Configuration controlling filtering, grouping, and presentation for
/// [EduCheatSheetExporter].
final class EduCheatSheetOptions {
  const EduCheatSheetOptions({
    this.onlyWeakItems = true,
    this.weakThreshold = defaultWeakThreshold,
    this.subjectFilter,
    this.maxEntries,
    this.includeSourceRefs = true,
    this.examTitle = '考前急救单页 · 错题与核心公式速查',
    this.generatedAtLabel,
    this.firstStepHints = const [],
    this.examTrapWarnings = const [],
  });

  static const double defaultWeakThreshold = 0.85;

  /// When `true` (default), includes only items with `masteryScore < weakThreshold`.
  final bool onlyWeakItems;

  /// Cutoff below which an entry is considered weak (default `0.85`).
  final double weakThreshold;

  /// Optional subject filter matched case- and whitespace-insensitively.
  final String? subjectFilter;

  /// Optional cap on exported entries after sorting weakest-first.
  final int? maxEntries;

  /// Whether to render source provenance references (`[P.14 原页]`, textbook page).
  final bool includeSourceRefs;

  /// Document masthead title for Markdown & printable HTML exports.
  final String examTitle;

  /// Optional deterministic timestamp/note printed in the header.
  final String? generatedAtLabel;

  /// Optional sheet-level high-priority "第一步触发词" reminders.
  final List<String> firstStepHints;

  /// Optional sheet-level high-priority "易错陷阱" reminders.
  final List<String> examTrapWarnings;

  EduCheatSheetOptions copyWith({
    bool? onlyWeakItems,
    double? weakThreshold,
    String? subjectFilter,
    bool clearSubjectFilter = false,
    int? maxEntries,
    bool clearMaxEntries = false,
    bool? includeSourceRefs,
    String? examTitle,
    String? generatedAtLabel,
    List<String>? firstStepHints,
    List<String>? examTrapWarnings,
  }) => EduCheatSheetOptions(
    onlyWeakItems: onlyWeakItems ?? this.onlyWeakItems,
    weakThreshold: weakThreshold ?? this.weakThreshold,
    subjectFilter: clearSubjectFilter ? null : (subjectFilter ?? this.subjectFilter),
    maxEntries: clearMaxEntries ? null : (maxEntries ?? this.maxEntries),
    includeSourceRefs: includeSourceRefs ?? this.includeSourceRefs,
    examTitle: examTitle ?? this.examTitle,
    generatedAtLabel: generatedAtLabel ?? this.generatedAtLabel,
    firstStepHints: firstStepHints == null ? this.firstStepHints : List.unmodifiable(firstStepHints),
    examTrapWarnings: examTrapWarnings == null ? this.examTrapWarnings : List.unmodifiable(examTrapWarnings),
  );
}

/// Pure-Dart exporter turning DSH-EDU whiteboards & study ledger records into:
/// - Clean Markdown cram sheets ([exportMarkdown])
/// - Self-contained, zero-CDN, 2-column A4 printable HTML ([exportPrintableHtml])
/// - Anki 2.1+ standards-compliant 4-column TSV decks ([exportAnkiTsv])
abstract final class EduCheatSheetExporter {
  /// Estimates a `0.0..1.0` mastery score for a [StudyLedgerItem] while
  /// honoring DSH-EDU's anti-self-deception guardrails (assisted items stay
  /// strictly below the `0.85` weak threshold).
  static double estimateMasteryScore(StudyLedgerItem item) {
    // Viewing a solution can leave the historical independentPass status intact.
    if (item.assisted || item.seenAnswer) {
      return switch (item.status) {
        StudyItemStatus.needsReview => 0.25,
        StudyItemStatus.viewed => 0.35,
        StudyItemStatus.selfChecked => 0.55,
        _ => 0.45,
      };
    }
    return switch (item.status) {
      StudyItemStatus.unattempted => 0.10,
      StudyItemStatus.missingSource => 0.15,
      StudyItemStatus.needsReview => 0.25,
      StudyItemStatus.viewed => 0.35,
      StudyItemStatus.assistedOrGap => 0.45,
      StudyItemStatus.selfChecked => 0.88,
      StudyItemStatus.independentPass => switch (item.reviewStage) {
        0 => 0.86,
        1 => 0.91,
        2 => 0.95,
        _ => 0.99,
      },
    };
  }

  /// Automatically merges interactive whiteboards ([boards]) and study ledger
  /// entries ([ledgerItems] / [ledger]) into unified [EduCheatSheetEntry]s.
  static List<EduCheatSheetEntry> fromBoardDocsAndLedger({
    List<EduBoardDoc> boards = const [],
    List<StudyLedgerItem> ledgerItems = const [],
    StudyLedger? ledger,
  }) {
    final allLedgerItems = <StudyLedgerItem>[...ledgerItems, if (ledger != null) ...ledger.items];
    final dedupedLedger = <String, StudyLedgerItem>{};
    for (final item in allLedgerItems) {
      dedupedLedger[item.key] = item;
    }

    final boardById = <String, EduBoardDoc>{};
    final boardByLedgerKey = <String, EduBoardDoc>{};
    for (final board in boards) {
      boardById[board.id] = board;
      boardByLedgerKey[board.effectiveLedgerKey] = board;
    }

    final consumedBoardIds = <String>{};
    final entries = <EduCheatSheetEntry>[];

    // 1. Merge study ledger items with their linked whiteboard (if available).
    for (final item in dedupedLedger.values) {
      final board = (item.boardId != null ? boardById[item.boardId!] : null) ?? boardByLedgerKey[item.key];
      final extracted = board == null ? null : _extractBoardDigest(board);
      if (board != null) consumedBoardIds.add(board.id);

      final ideaParts = <String>[
        if (item.note != null && item.note!.trim().isNotEmpty) item.note!.trim(),
        if (item.structure != null && item.structure!.trim().isNotEmpty) '题型结构：${item.structure!.trim()}',
        if (extracted != null &&
            extracted.keyIdea.isNotEmpty &&
            (item.note == null || !item.note!.contains(extracted.keyIdea)))
          extracted.keyIdea,
      ];
      final keyIdea = ideaParts.isEmpty ? '${item.label}（${item.status.badge}，建议闭卷重做）' : ideaParts.join('；');

      final trapParts = _dedupeStrings([
        if (item.mistake != null && item.mistake!.trim().isNotEmpty) item.mistake!.trim(),
        if (extracted != null) ...extracted.trapWarnings,
      ]);
      final firstSteps = extracted == null ? const <String>[] : extracted.firstStepHints;

      final sourceRef = _firstNonEmpty([item.sourceRef, extracted?.sourceRef, item.source]);
      final tags = _dedupeStrings([
        item.subject,
        item.status.wireValue,
        if (item.pending) '待独立过',
        if (item.assisted) '本轮已受助',
        if (item.seenAnswer) '本轮已查看答案',
        if (board != null) '白板',
      ]);

      entries.add(
        EduCheatSheetEntry(
          subject: item.subject.trim().isEmpty ? '未分科' : item.subject.trim(),
          title: item.title.trim().isEmpty ? item.key : item.title.trim(),
          formula: extracted?.formula,
          keyIdea: keyIdea,
          firstStepHints: List.unmodifiable(firstSteps),
          examTrapWarnings: List.unmodifiable(trapParts),
          masteryScore: estimateMasteryScore(item),
          sourceRef: sourceRef,
          boardId: item.boardId ?? board?.id,
          tags: List.unmodifiable(tags),
        ),
      );
    }

    // 2. Include standalone whiteboards not yet tracked in the ledger.
    for (final board in boards) {
      if (consumedBoardIds.contains(board.id)) continue;
      final extracted = _extractBoardDigest(board);
      final subject = (board.subject ?? '').trim().isEmpty ? '未分科' : board.subject!.trim();
      final title = board.title.trim().isEmpty ? board.id : board.title.trim();
      final tags = _dedupeStrings([
        subject,
        '白板',
        if (extracted.trapWarnings.isNotEmpty) '易错点',
        if (extracted.formula != null) '公式',
        if (extracted.firstStepHints.isNotEmpty) '第一步',
      ]);
      entries.add(
        EduCheatSheetEntry(
          subject: subject,
          title: title,
          formula: extracted.formula,
          keyIdea: extracted.keyIdea.isEmpty ? board.summaryLine : extracted.keyIdea,
          firstStepHints: List.unmodifiable(extracted.firstStepHints),
          examTrapWarnings: List.unmodifiable(extracted.trapWarnings),
          masteryScore: extracted.trapWarnings.isNotEmpty ? 0.45 : 0.55,
          sourceRef: extracted.sourceRef,
          boardId: board.id,
          tags: List.unmodifiable(tags),
        ),
      );
    }

    return List.unmodifiable(entries);
  }

  /// Filters and sorts [entries] according to [options] (weakest-first).
  static List<EduCheatSheetEntry> filterEntries(
    List<EduCheatSheetEntry> entries, [
    EduCheatSheetOptions options = const EduCheatSheetOptions(),
  ]) {
    final subjectFilter = options.subjectFilter == null ? '' : normalizeEduSubjectName(options.subjectFilter!);
    final filtered = <EduCheatSheetEntry>[];

    for (final entry in entries) {
      if (options.onlyWeakItems && entry.clampedMastery >= options.weakThreshold) {
        continue;
      }
      if (subjectFilter.isNotEmpty && normalizeEduSubjectName(entry.subject) != subjectFilter) {
        continue;
      }
      filtered.add(entry);
    }

    filtered.sort((a, b) {
      final masteryCmp = a.clampedMastery.compareTo(b.clampedMastery);
      if (masteryCmp != 0) return masteryCmp;
      final subjCmp = a.subject.compareTo(b.subject);
      if (subjCmp != 0) return subjCmp;
      return a.title.compareTo(b.title);
    });

    final cap = options.maxEntries;
    if (cap != null && cap >= 0 && filtered.length > cap) {
      return List.unmodifiable(filtered.take(cap));
    }
    return List.unmodifiable(filtered);
  }

  /// Strictly escapes HTML special characters (`&`, `<`, `>`, `"`, `'`) to
  /// prevent XSS or broken markup in HTML and `#html:true` Anki exports.
  static String escapeHtml(String input) {
    if (input.isEmpty) return '';
    final buf = StringBuffer();
    for (var i = 0; i < input.length; i++) {
      final ch = input.codeUnitAt(i);
      switch (ch) {
        case 0x26: // &
          buf.write('&amp;');
        case 0x3C: // <
          buf.write('&lt;');
        case 0x3E: // >
          buf.write('&gt;');
        case 0x22: // "
          buf.write('&quot;');
        case 0x27: // '
          buf.write('&#39;');
        default:
          buf.writeCharCode(ch);
      }
    }
    return buf.toString();
  }

  /// Exports a crisp, structured Markdown exam cram sheet grouped by subject
  /// with display formula blocks and `⚠ 易错提醒` callouts.
  static String exportMarkdown(
    List<EduCheatSheetEntry> entries, [
    EduCheatSheetOptions options = const EduCheatSheetOptions(),
  ]) {
    final selected = filterEntries(entries, options);
    final grouped = _groupBySubject(selected);

    final buf = StringBuffer()
      ..writeln('# ${options.examTitle.trim().isEmpty ? '考前急救单页' : options.examTitle.trim()}')
      ..writeln();

    final thresholdPct = (options.weakThreshold * 100).round();
    final metaParts = <String>[
      '共 ${selected.length} 条重点',
      if (grouped.isNotEmpty) '科目：${grouped.keys.join('、')}',
      if (options.onlyWeakItems) '仅收录薄弱项（掌握度 < $thresholdPct%）' else '收录全部条目',
      if (options.generatedAtLabel != null && options.generatedAtLabel!.trim().isNotEmpty)
        options.generatedAtLabel!.trim(),
    ];
    buf
      ..writeln('> ${metaParts.join(' · ')}')
      ..writeln();

    final globalFirstSteps = _dedupeStrings(options.firstStepHints);
    if (globalFirstSteps.isNotEmpty) {
      buf
        ..writeln('## 第一步触发词速览')
        ..writeln();
      for (final hint in globalFirstSteps) {
        buf.writeln('- $hint');
      }
      buf.writeln();
    }

    final globalTraps = _dedupeStrings(options.examTrapWarnings);
    if (globalTraps.isNotEmpty) {
      buf
        ..writeln('## 考场易错陷阱总览')
        ..writeln();
      for (final trap in globalTraps) {
        buf.writeln('> ⚠ $trap');
      }
      buf.writeln();
    }

    if (selected.isEmpty) {
      buf.writeln('_当前筛选条件下暂无待巩固条目，保持良好状态！_');
      return buf.toString();
    }

    for (final group in grouped.entries) {
      buf
        ..writeln('## ${group.key}')
        ..writeln();

      for (final entry in group.value) {
        final pct = (entry.clampedMastery * 100).round();
        buf
          ..writeln('### ${entry.title.trim()}（掌握度 $pct%）')
          ..writeln();

        final formula = entry.formula?.trim();
        if (formula != null && formula.isNotEmpty) {
          buf
            ..writeln(r'$$')
            ..writeln(formula)
            ..writeln(r'$$')
            ..writeln();
        }

        final firstSteps = entry.effectiveFirstStepHints;
        if (firstSteps.isNotEmpty) {
          buf
            ..writeln('**第一步触发词**：${firstSteps.join('；')}')
            ..writeln();
        }

        if (entry.keyIdea.trim().isNotEmpty) {
          buf
            ..writeln('**核心思路**：${entry.keyIdea.trim()}')
            ..writeln();
        }

        final traps = entry.effectiveTrapWarnings;
        if (traps.isNotEmpty) {
          buf
            ..writeln('> ⚠ 易错提醒：${traps.join('；')}')
            ..writeln();
        }

        final footerParts = <String>[
          if (options.includeSourceRefs && entry.sourceRef != null && entry.sourceRef!.trim().isNotEmpty)
            '出处：${entry.sourceRef!.trim()}',
          if (entry.tags.isNotEmpty) '标签：${entry.tags.map((t) => '`$t`').join(' ')}',
        ];
        if (footerParts.isNotEmpty) {
          buf
            ..writeln('*${footerParts.join(' · ')}*')
            ..writeln();
        }
      }
    }

    return buf.toString();
  }

  /// Exports a self-contained, zero-CDN, print-ready 2-column academic
  /// newspaper HTML cheat sheet (`@media print` + warm ivory screen / crisp ink
  /// print) with strict HTML entity escaping on every user-supplied field.
  static String exportPrintableHtml(
    List<EduCheatSheetEntry> entries, [
    EduCheatSheetOptions options = const EduCheatSheetOptions(),
  ]) {
    final selected = filterEntries(entries, options);
    final grouped = _groupBySubject(selected);
    final titleText = options.examTitle.trim().isEmpty ? '考前急救单页' : options.examTitle.trim();
    final escapedTitle = escapeHtml(titleText);
    final thresholdPct = (options.weakThreshold * 100).round();

    final buf = StringBuffer()
      ..writeln('<!DOCTYPE html>')
      ..writeln('<html lang="zh-CN">')
      ..writeln('<head>')
      ..writeln('  <meta charset="UTF-8">')
      ..writeln('  <meta name="viewport" content="width=device-width, initial-scale=1.0">')
      ..writeln('  <title>$escapedTitle</title>')
      ..writeln('  <style>')
      ..writeln(_printableHtmlCss)
      ..writeln('  </style>')
      ..writeln('</head>')
      ..writeln('<body>')
      ..writeln('  <main class="sheet-page">')
      ..writeln('    <header class="masthead">')
      ..writeln('      <div class="masthead-eyebrow">DSH-EDU · EXAM CRAM SHEET</div>')
      ..writeln('      <h1>$escapedTitle</h1>')
      ..writeln('      <div class="masthead-meta">')
      ..writeln('        <span class="meta-pill">共 ${selected.length} 条重点</span>')
      ..writeln('        <span class="meta-pill">${grouped.length} 个科目</span>')
      ..writeln(
        '        <span class="meta-pill">${options.onlyWeakItems ? '仅薄弱项 (&lt; $thresholdPct%)' : '全部条目'}</span>',
      );

    if (options.generatedAtLabel != null && options.generatedAtLabel!.trim().isNotEmpty) {
      buf.writeln('        <span class="meta-pill">${escapeHtml(options.generatedAtLabel!.trim())}</span>');
    }

    buf
      ..writeln('      </div>')
      ..writeln('    </header>');

    final globalFirstSteps = _dedupeStrings(options.firstStepHints);
    final globalTraps = _dedupeStrings(options.examTrapWarnings);
    if (globalFirstSteps.isNotEmpty || globalTraps.isNotEmpty) {
      buf.writeln('    <section class="cram-highlights">');
      if (globalFirstSteps.isNotEmpty) {
        buf
          ..writeln('      <div class="highlight-box highlight-first-steps">')
          ..writeln('        <h2>第一步触发词速览</h2>')
          ..writeln('        <ul>');
        for (final hint in globalFirstSteps) {
          buf.writeln('          <li>${escapeHtml(hint).replaceAll('\n', '<br>')}</li>');
        }
        buf
          ..writeln('        </ul>')
          ..writeln('      </div>');
      }
      if (globalTraps.isNotEmpty) {
        buf
          ..writeln('      <div class="highlight-box highlight-traps">')
          ..writeln('        <h2>考场易错陷阱总览</h2>')
          ..writeln('        <ul>');
        for (final trap in globalTraps) {
          buf.writeln('          <li>⚠ ${escapeHtml(trap).replaceAll('\n', '<br>')}</li>');
        }
        buf
          ..writeln('        </ul>')
          ..writeln('      </div>');
      }
      buf.writeln('    </section>');
    }

    if (selected.isEmpty) {
      buf
        ..writeln('    <section class="empty-state">')
        ..writeln('      <p>当前筛选条件下暂无待巩固条目，可直接进入闭卷模考。</p>')
        ..writeln('    </section>');
    } else {
      buf.writeln('    <div class="sheet-columns">');
      for (final group in grouped.entries) {
        final subjectName = escapeHtml(group.key);
        buf
          ..writeln('      <section class="subject-block">')
          ..writeln(
            '        <h2 class="subject-heading">$subjectName <span class="subject-count">${group.value.length}</span></h2>',
          );

        for (final entry in group.value) {
          final pct = (entry.clampedMastery * 100).round();
          final masteryClass = pct < 50 ? 'mastery-low' : (pct < 85 ? 'mastery-mid' : 'mastery-high');
          buf
            ..writeln('        <article class="entry-card">')
            ..writeln('          <div class="entry-head">')
            ..writeln('            <h3 class="entry-title">${escapeHtml(entry.title.trim())}</h3>')
            ..writeln('            <span class="mastery-badge $masteryClass">$pct%</span>')
            ..writeln('          </div>');

          final formula = entry.formula?.trim();
          if (formula != null && formula.isNotEmpty) {
            buf.writeln('          <pre class="formula-box"><code>${escapeHtml(formula)}</code></pre>');
          }

          final firstSteps = entry.effectiveFirstStepHints;
          if (firstSteps.isNotEmpty) {
            buf.writeln(
              '          <div class="first-step-callout"><strong>第一步触发词：</strong>${escapeHtml(firstSteps.join('；')).replaceAll('\n', '<br>')}</div>',
            );
          }

          if (entry.keyIdea.trim().isNotEmpty) {
            buf.writeln(
              '          <p class="key-idea">${escapeHtml(entry.keyIdea.trim()).replaceAll('\n', '<br>')}</p>',
            );
          }

          final traps = entry.effectiveTrapWarnings;
          if (traps.isNotEmpty) {
            buf.writeln(
              '          <div class="trap-callout"><strong>⚠ 易错提醒：</strong>${escapeHtml(traps.join('；')).replaceAll('\n', '<br>')}</div>',
            );
          }

          final hasSource = options.includeSourceRefs && entry.sourceRef != null && entry.sourceRef!.trim().isNotEmpty;
          final hasTags = entry.tags.isNotEmpty;
          if (hasSource || hasTags) {
            buf.writeln('          <footer class="entry-footer">');
            if (hasSource) {
              buf.writeln('            <span class="source-ref">出处：${escapeHtml(entry.sourceRef!.trim())}</span>');
            }
            if (hasTags) {
              buf.writeln('            <span class="tag-list">');
              for (final tag in entry.tags) {
                final cleanTag = tag.trim();
                if (cleanTag.isEmpty) continue;
                buf.writeln('              <span class="tag-chip">${escapeHtml(cleanTag)}</span>');
              }
              buf.writeln('            </span>');
            }
            buf.writeln('          </footer>');
          }

          buf.writeln('        </article>');
        }

        buf.writeln('      </section>');
      }
      buf.writeln('    </div>');
    }

    buf
      ..writeln('  </main>')
      ..writeln('</body>')
      ..writeln('</html>');

    return buf.toString();
  }

  /// Exports a standards-compliant Anki 2.1+ importable `.tsv` deck with:
  /// - `#separator:tab`
  /// - `#html:true`
  /// - `#tags column:4`
  /// - Exact 4 columns per row: `Front\tBack\tTrap\tTags`
  ///
  /// All embedded tabs, carriage returns, and newlines are sanitized so every
  /// data row strictly splits into 4 columns.
  static String exportAnkiTsv(
    List<EduCheatSheetEntry> entries, [
    EduCheatSheetOptions options = const EduCheatSheetOptions(),
  ]) {
    final selected = filterEntries(entries, options);
    final buf = StringBuffer()
      ..writeln('#separator:tab')
      ..writeln('#html:true')
      ..writeln('#tags column:4');

    for (final entry in selected) {
      // Column 1: Front
      final frontBuf = StringBuffer()
        ..write('<b>[')
        ..write(_sanitizeAnkiHtmlCell(entry.subject.trim().isEmpty ? '未分科' : entry.subject.trim()))
        ..write('] ')
        ..write(_sanitizeAnkiHtmlCell(entry.title.trim()))
        ..write('</b>');
      if (options.includeSourceRefs && entry.sourceRef != null && entry.sourceRef!.trim().isNotEmpty) {
        frontBuf
          ..write('<br><small>出处：')
          ..write(_sanitizeAnkiHtmlCell(entry.sourceRef!.trim()))
          ..write('</small>');
      }

      // Column 2: Back
      final backParts = <String>[];
      final formula = entry.formula?.trim();
      if (formula != null && formula.isNotEmpty) {
        backParts.add('<code>${_sanitizeAnkiHtmlCell(formula)}</code>');
      }
      final firstSteps = entry.effectiveFirstStepHints;
      if (firstSteps.isNotEmpty) {
        backParts.add('<b>第一步：</b>${_sanitizeAnkiHtmlCell(firstSteps.join('；'))}');
      }
      if (entry.keyIdea.trim().isNotEmpty) {
        backParts.add(_sanitizeAnkiHtmlCell(entry.keyIdea.trim()));
      }
      final back = backParts.join('<br>');

      // Column 3: Trap
      final traps = entry.effectiveTrapWarnings;
      final trap = traps.isEmpty ? '' : '⚠ ${_sanitizeAnkiHtmlCell(traps.join('；'))}';

      // Column 4: Tags (space-separated, zero tabs/newlines/internal spaces)
      final tagTokens = _dedupeStrings([
        'dsh-edu',
        _sanitizeAnkiTag(entry.subject),
        if (entry.clampedMastery < options.weakThreshold) 'weak',
        for (final t in entry.tags) _sanitizeAnkiTag(t),
      ]).where((t) => t.isNotEmpty);
      final tagsCell = tagTokens.join(' ');

      buf.writeln('${frontBuf.toString()}\t$back\t$trap\t$tagsCell');
    }

    return buf.toString();
  }
}

final class _BoardDigest {
  const _BoardDigest({
    this.formula,
    required this.keyIdea,
    this.firstStepHints = const [],
    this.trapWarnings = const [],
    this.sourceRef,
  });

  final String? formula;
  final String keyIdea;
  final List<String> firstStepHints;
  final List<String> trapWarnings;
  final String? sourceRef;
}

_BoardDigest _extractBoardDigest(EduBoardDoc board) {
  String? bestFormula;
  var bestFormulaPriority = -1;
  final ideaParts = <String>[];
  final firstStepParts = <String>[];
  final trapParts = <String>[];
  String? firstSourceRef;

  for (final step in board.steps) {
    final formula = step.formula?.trim();
    if (formula != null && formula.isNotEmpty) {
      final priority = switch (step.kind) {
        EduStepKind.result => 4,
        EduStepKind.concept => 3,
        EduStepKind.derivation => 2,
        _ => 1,
      };
      if (priority > bestFormulaPriority) {
        bestFormulaPriority = priority;
        bestFormula = formula;
      }
    }

    if (firstSourceRef == null && step.sourceRef != null) {
      firstSourceRef = '${step.sourceRef!.file} ${step.sourceRef!.page}'.trim();
    }

    if (step.kind == EduStepKind.note) {
      final piece = [
        if (step.title.trim().isNotEmpty) step.title.trim(),
        if (step.body.trim().isNotEmpty) step.body.trim(),
      ].join('：');
      if (piece.isNotEmpty) trapParts.add(piece);
    } else if (step.kind == EduStepKind.hint) {
      final piece = [
        if (step.title.trim().isNotEmpty) step.title.trim(),
        if (step.body.trim().isNotEmpty) step.body.trim(),
      ].join('：');
      if (piece.isNotEmpty) firstStepParts.add(piece);
    } else if (step.kind == EduStepKind.concept ||
        step.kind == EduStepKind.result ||
        step.kind == EduStepKind.derivation) {
      final piece = step.body.trim().isNotEmpty ? step.body.trim() : step.title.trim();
      if (piece.isNotEmpty && ideaParts.length < 3) {
        ideaParts.add(piece);
      }
      if (step.why != null && step.why!.trim().isNotEmpty && ideaParts.length < 3) {
        ideaParts.add(step.why!.trim());
      }
    }
  }

  if (ideaParts.isEmpty && board.steps.isNotEmpty) {
    final fallback = board.steps.first.body.trim().isNotEmpty
        ? board.steps.first.body.trim()
        : board.steps.first.title.trim();
    if (fallback.isNotEmpty) ideaParts.add(fallback);
  }

  final dedupedTraps = _dedupeStrings(trapParts);
  return _BoardDigest(
    formula: bestFormula,
    keyIdea: _dedupeStrings(ideaParts).join('；'),
    firstStepHints: _dedupeStrings(firstStepParts),
    trapWarnings: dedupedTraps,
    sourceRef: firstSourceRef,
  );
}

Map<String, List<EduCheatSheetEntry>> _groupBySubject(List<EduCheatSheetEntry> entries) {
  final map = <String, List<EduCheatSheetEntry>>{};
  for (final entry in entries) {
    final subject = entry.subject.trim().isEmpty ? '未分科' : entry.subject.trim();
    map.putIfAbsent(subject, () => <EduCheatSheetEntry>[]).add(entry);
  }
  return map;
}

String _sanitizeAnkiHtmlCell(String raw) {
  final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final escaped = EduCheatSheetExporter.escapeHtml(normalized);
  return escaped.replaceAll('\t', ' ').replaceAll('\n', '<br>');
}

String _sanitizeAnkiTag(String raw) {
  final cleaned = raw.trim().replaceAll(RegExp(r'[\s\t\r\n]+'), '_').replaceAll(RegExp(r'[<>\"&]+'), '');
  return cleaned;
}

String? _firstNonEmpty(List<String?> values) {
  for (final value in values) {
    if (value != null && value.trim().isNotEmpty) return value.trim();
  }
  return null;
}

List<String> _dedupeStrings(Iterable<String> values) {
  final out = <String>[];
  final seen = <String>{};
  for (final raw in values) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) continue;
    final key = trimmed.toLowerCase();
    if (seen.add(key)) out.add(trimmed);
  }
  return out;
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

const String _printableHtmlCss = r'''
:root {
  --paper: #faf8f3;
  --card: #ffffff;
  --ink: #1d242b;
  --ink-secondary: #47525c;
  --accent: #1f5e7a;
  --accent-soft: #dcecf2;
  --red: #c93b2b;
  --red-soft: #fce3e0;
  --amber: #9e610e;
  --amber-soft: #faebd2;
  --mastery: #2b7a5b;
  --mastery-soft: #d9efe4;
  --rule: #dfd9cc;
  --code-bg: #f0ece2;
}
* { box-sizing: border-box; }
html, body {
  margin: 0;
  padding: 0;
  background: var(--paper);
  color: var(--ink);
  font-family: "PingFang SC", "Hiragino Sans GB", "Microsoft YaHei", system-ui, -apple-system, sans-serif;
  line-height: 1.55;
  -webkit-font-smoothing: antialiased;
}
.sheet-page {
  max-width: 1040px;
  margin: 0 auto;
  padding: 24px 20px 36px;
}
.masthead {
  border-bottom: 2px solid var(--ink);
  padding-bottom: 12px;
  margin-bottom: 18px;
}
.masthead-eyebrow {
  font-family: "JetBrains Mono", ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
  font-size: 11px;
  letter-spacing: 0.14em;
  color: var(--accent);
  font-weight: 600;
}
.masthead h1 {
  margin: 4px 0 8px;
  font-family: Georgia, "Songti SC", "Noto Serif CJK SC", serif;
  font-size: 24px;
  line-height: 1.25;
}
.masthead-meta {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}
.meta-pill {
  display: inline-block;
  font-size: 12px;
  padding: 2px 9px;
  border-radius: 999px;
  background: var(--accent-soft);
  color: var(--accent);
  font-weight: 600;
}
.sheet-columns {
  column-count: 2;
  column-gap: 22px;
  column-rule: 1px solid var(--rule);
}
.subject-block {
  margin-bottom: 18px;
}
.subject-heading {
  margin: 0 0 10px;
  padding-bottom: 4px;
  border-bottom: 1.5px solid var(--accent);
  font-family: Georgia, "Songti SC", "Noto Serif CJK SC", serif;
  font-size: 16px;
  color: var(--accent);
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  break-after: avoid;
  page-break-after: avoid;
}
.subject-count {
  font-family: "JetBrains Mono", ui-monospace, monospace;
  font-size: 11px;
  color: var(--ink-secondary);
}
.entry-card {
  background: var(--card);
  border: 1px solid var(--rule);
  border-radius: 8px;
  padding: 10px 12px;
  margin-bottom: 12px;
  break-inside: avoid;
  page-break-inside: avoid;
}
.entry-head {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 8px;
  margin-bottom: 6px;
}
.entry-title {
  margin: 0;
  font-size: 14px;
  font-weight: 700;
  line-height: 1.35;
}
.mastery-badge {
  flex-shrink: 0;
  font-family: "JetBrains Mono", ui-monospace, monospace;
  font-size: 11px;
  font-weight: 700;
  padding: 1px 6px;
  border-radius: 4px;
}
.mastery-low { background: var(--red-soft); color: var(--red); }
.mastery-mid { background: var(--amber-soft); color: var(--amber); }
.mastery-high { background: var(--mastery-soft); color: var(--mastery); }
.formula-box {
  margin: 6px 0 8px;
  padding: 7px 9px;
  background: var(--code-bg);
  border-left: 3px solid var(--accent);
  border-radius: 4px;
  overflow-x: auto;
  white-space: pre-wrap;
  word-break: break-word;
  font-family: "JetBrains Mono", ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
  font-size: 12.5px;
  line-height: 1.45;
}
.key-idea {
  margin: 0 0 6px;
  font-size: 13px;
  color: var(--ink);
}
.cram-highlights {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(260px, 1fr));
  gap: 12px;
  margin-bottom: 16px;
}
.highlight-box {
  background: var(--card);
  border: 1px solid var(--rule);
  border-radius: 8px;
  padding: 10px 12px;
  break-inside: avoid;
  page-break-inside: avoid;
}
.highlight-first-steps {
  border-left: 3px solid var(--accent);
}
.highlight-traps {
  border-left: 3px solid var(--red);
}
.highlight-box h2 {
  margin: 0 0 6px;
  font-size: 13px;
  font-weight: 700;
}
.highlight-first-steps h2 { color: var(--accent); }
.highlight-traps h2 { color: var(--red); }
.highlight-box ul {
  margin: 0;
  padding-left: 16px;
  font-size: 12.5px;
}
.highlight-box li {
  margin-bottom: 3px;
}
.first-step-callout {
  margin: 6px 0;
  padding: 6px 8px;
  background: var(--accent-soft);
  border-left: 3px solid var(--accent);
  border-radius: 4px;
  font-size: 12.5px;
  color: var(--ink);
}
.trap-callout {
  margin: 6px 0;
  padding: 6px 8px;
  background: var(--red-soft);
  border-left: 3px solid var(--red);
  border-radius: 4px;
  font-size: 12.5px;
  color: #6d1b12;
}
.entry-footer {
  margin-top: 6px;
  padding-top: 5px;
  border-top: 1px dashed var(--rule);
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  font-size: 11px;
  color: var(--ink-secondary);
}
.tag-list {
  display: inline-flex;
  flex-wrap: wrap;
  gap: 4px;
}
.tag-chip {
  padding: 0 6px;
  border-radius: 4px;
  background: var(--paper);
  border: 1px solid var(--rule);
  font-size: 10.5px;
}
.empty-state {
  background: var(--card);
  border: 1px dashed var(--rule);
  border-radius: 10px;
  padding: 24px;
  text-align: center;
  color: var(--ink-secondary);
}
@media (max-width: 720px) {
  .sheet-columns { column-count: 1; }
}
@media print {
  @page {
    size: A4 portrait;
    margin: 11mm;
  }
  html, body {
    background: #ffffff;
    color: #000000;
    font-size: 11px;
    -webkit-print-color-adjust: exact;
    print-color-adjust: exact;
  }
  .sheet-page {
    max-width: none;
    padding: 0;
  }
  .sheet-columns {
    column-count: 2;
    column-gap: 14px;
    column-rule: 0.75pt solid #cccccc;
  }
  .entry-card {
    background: #ffffff;
    border-color: #cccccc;
    padding: 7px 9px;
    margin-bottom: 8px;
  }
  .formula-box {
    background: #f5f5f5;
  }
}
''';
