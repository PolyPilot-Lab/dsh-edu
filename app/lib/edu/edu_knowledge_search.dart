// Offline Okapi BM25 Full-Knowledge Search Engine for DSH-EDU.
//
// Indexes infinite whiteboards ([EduBoardDoc]), personal bookshelf materials
// ([EduMaterialRecord] / [EduSubjectBook]), study ledger items ([StudyLedgerItem]),
// and Academic Studio quick commands with bilingual CJK bigram+unigram and
// Latin/math-identifier tokenization.
//
// Kept free of `lib/ui/` imports to obey `test/arch/import_direction_test.dart`.

import 'dart:math' as math;

import '../board/edu_board_model.dart';
import '../state/study_ledger_state.dart';
import 'edu_bookshelf_model.dart';
import 'edu_exam_splitter.dart';
import 'edu_material_parser.dart';
import 'edu_source_redaction.dart';

/// Category of an indexed record in [EduKnowledgeSearchIndex].
enum EduSearchKind {
  command,
  boardStep,
  materialPage,
  ledgerItem;

  /// Human-readable Chinese label used in filter pills and result badges.
  String get label => switch (this) {
    EduSearchKind.command => '指令',
    EduSearchKind.boardStep => '白板',
    EduSearchKind.materialPage => '讲义',
    EduSearchKind.ledgerItem => '错题账本',
  };
}

/// Immutable searchable document representing one command, whiteboard step,
/// bookshelf material page, or study ledger item.
final class EduSearchDocument {
  const EduSearchDocument({
    required this.id,
    required this.kind,
    required this.title,
    this.body = '',
    this.subject,
    this.subtitle,
    this.tags = const [],
    this.metadata = const {},
  });

  final String id;
  final EduSearchKind kind;
  final String title;
  final String body;
  final String? subject;
  final String? subtitle;
  final List<String> tags;
  final Map<String, Object?> metadata;

  /// Indexes one studio command for the `Cmd/Ctrl+K` command palette.
  static EduSearchDocument command({
    required String id,
    required String title,
    String body = '',
    String? subtitle,
    String? shortcut,
    List<String> tags = const [],
    Map<String, Object?> metadata = const {},
  }) {
    final mergedMeta = <String, Object?>{
      'commandId': id,
      if (shortcut != null && shortcut.trim().isNotEmpty) 'shortcut': shortcut.trim(),
      ...metadata,
    };
    return EduSearchDocument(
      id: 'cmd:$id',
      kind: EduSearchKind.command,
      title: title,
      body: body,
      subtitle: subtitle,
      tags: List.unmodifiable(_dedupeStrings(tags)),
      metadata: Map.unmodifiable(mergedMeta),
    );
  }

  /// Built-in Academic Studio quick commands surfaced in `EduCommandPalette`.
  static List<EduSearchDocument> defaultStudioCommands() => List.unmodifiable([
    command(
      id: 'export_cheatsheet_html',
      title: '导出考前急救单页',
      subtitle: '生成 2 栏可打印 HTML / Markdown 考前速查表',
      body: '自动汇总薄弱错题、核心公式与易错提醒，一键生成 A4 双栏考前急救单页与 Markdown 复习清单。',
      shortcut: '⌘E',
      tags: const ['考前', '急救', '单页', '速查', 'cheatsheet', 'html', 'markdown', '打印', '导出', 'export'],
    ),
    command(
      id: 'export_anki_deck',
      title: '导出 Anki 牌组',
      subtitle: '生成 Anki 2.1+ 可直接导入的 4 列 TSV 记忆卡片',
      body: '按科目和错题薄弱项生成标准制表符分隔 Anki TSV 牌组，附带易错陷阱与标签列。',
      shortcut: '⌘⇧A',
      tags: const ['anki', 'tsv', '牌组', '记忆卡片', 'flashcard', '间隔重复', '导出', 'export'],
    ),
    command(
      id: 'start_flash_retest',
      title: '开启 3 分钟闪击复测',
      subtitle: '抽取待独立过 / 到期复测题快速闭卷自检',
      body: '启动 3 分钟高频闪击闭卷复测，优先挑战待独立过和到期遗忘曲线题目。',
      shortcut: '⌘R',
      tags: const ['闪击', '复测', '闭卷', '3分钟', 'retest', 'flash', '错题', '刷题'],
    ),
    command(
      id: 'start_focus_timer',
      title: '开启专注计时',
      subtitle: '进入 25 分钟番茄学习专注流，沉浸攻克难题',
      body: '开启学习专注番茄钟计时器，屏蔽外界打断，稳步推进当前白板推导与刷题任务。',
      shortcut: '⌘T',
      tags: const ['专注', '计时', '番茄', 'focus', 'timer', 'pomodoro', '沉浸'],
    ),
    command(
      id: 'open_bookshelf',
      title: '打开科目书架',
      subtitle: '浏览已导入讲义、历年真题原页与考试倒计时',
      body: '切换至科目书架抽屉，查看各科讲义 PDF、PPT 课件与原页溯源记录。',
      shortcut: '⌘B',
      tags: const ['书架', '科目', '讲义', '教材', 'bookshelf', 'pdf', '原页'],
    ),
    command(
      id: 'open_whiteboard',
      title: '打开互动白板',
      subtitle: '返回当前无限白板推导步骤与可动数学实验',
      body: '聚焦互动白板视图，继续分步推导、公式拆解和交互实验。',
      shortcut: '⌘W',
      tags: const ['白板', '推导', '公式', '实验', 'whiteboard', 'board'],
    ),
  ]);

  // A board carries no reveal receipts. Even "all" stops at the first
  // hint/result until the board page records assistance for that prefix.
  static Iterable<EduBoardStep> _initialSteps(EduBoardDoc doc) =>
      (doc.revealStepByStep ? doc.steps.take(1) : doc.steps).takeWhile((step) => !step.kind.isAssistedReveal);

  /// A direct lookup of a hidden step can expose only the board overview.
  static EduSearchDocument fromBoardStep(EduBoardDoc doc, EduBoardStep step) =>
      _initialSteps(doc).contains(step) ? _visibleBoardStep(doc, step) : _boardOverview(doc);

  static EduSearchDocument _visibleBoardStep(EduBoardDoc doc, EduBoardStep step) {
    String? columnTitle;
    if (step.columnIndex >= 0 && step.columnIndex < doc.columns.length) {
      final rawColTitle = doc.columns[step.columnIndex].title.trim();
      if (rawColTitle.isNotEmpty) columnTitle = rawColTitle;
    }

    // A prediction may mask the body itself. Index only its question, never
    // the answer media or auxiliary narration, source excerpts or retest text.
    final predict = step.predict;
    final formula = predict == null ? _cleanOptional(step.formula) : null;
    final labLabel = switch (step.lab) {
      EduLabConceptMap(:final spec) when spec.predict != null => null,
      EduLabClozeRecall(:final spec) when spec.predict != null => null,
      final lab when predict == null => lab?.typeLabel,
      _ => null,
    };
    final bodyParts = <String>[
      if (predict != null)
        predict.question
      else ...[
        ?_cleanOptional(step.body),
        ?formula,
        if (_cleanOptional(step.why) case final why?) '原因：$why',
        ?labLabel,
      ],
    ];

    final tags = _dedupeStrings([
      doc.title,
      if (doc.subject != null) doc.subject!,
      step.kind.label,
      ?columnTitle,
      ?labLabel,
      if (step.sourceRef != null) step.sourceRef!.file,
      if (step.sourceRef != null) step.sourceRef!.page,
    ]);

    final subtitleParts = <String>[
      doc.title.trim(),
      '第 ${step.order + 1} 步',
      step.kind.label,
      if (step.sourceRef != null) '${step.sourceRef!.file} ${step.sourceRef!.page}',
    ];

    return EduSearchDocument(
      id: 'board:${doc.id}:${step.id}',
      kind: EduSearchKind.boardStep,
      title: step.title.trim().isNotEmpty ? step.title.trim() : '${doc.title} · 第 ${step.order + 1} 步',
      body: bodyParts.join(' · '),
      subject: _cleanOptional(doc.subject),
      subtitle: subtitleParts.where((s) => s.isNotEmpty).join(' · '),
      tags: List.unmodifiable(tags),
      metadata: Map.unmodifiable(<String, Object?>{
        'boardId': doc.id,
        'boardTitle': doc.title,
        'stepId': step.id,
        'stepOrder': step.order,
        'columnIndex': step.columnIndex,
        'stepKind': step.kind.name,
        'ledgerKey': doc.effectiveLedgerKey,
        'formula': ?formula,
        if (step.sourceRef != null) 'sourceFile': step.sourceRef!.file,
        if (step.sourceRef != null) 'sourcePage': step.sourceRef!.page,
      }),
    );
  }

  /// Indexes the initially visible prefix, or just the board if it is empty.
  static List<EduSearchDocument> fromBoardDoc(EduBoardDoc doc) {
    final visible = [for (final step in _initialSteps(doc)) _visibleBoardStep(doc, step)];
    return List.unmodifiable(visible.isEmpty ? [_boardOverview(doc)] : visible);
  }

  static EduSearchDocument _boardOverview(EduBoardDoc doc) => EduSearchDocument(
    id: 'board:${doc.id}',
    kind: EduSearchKind.boardStep,
    title: doc.title.trim().isNotEmpty ? doc.title.trim() : doc.id,
    body: doc.summaryLine,
    subject: _cleanOptional(doc.subject),
    subtitle: '互动白板 · ${doc.effectiveLedgerKey}',
    tags: List.unmodifiable(_dedupeStrings([doc.title, if (doc.subject != null) doc.subject!, doc.effectiveLedgerKey])),
    metadata: Map.unmodifiable(<String, Object?>{
      'boardId': doc.id,
      'boardTitle': doc.title,
      'ledgerKey': doc.effectiveLedgerKey,
    }),
  );

  // Answer keys and quoted CSV fields can span page boundaries. Split once per
  // material, retaining page identity even when several pages share a label.
  static Map<int, String> _searchablePages(EduMaterialRecord material, List<EduSourcePageRecord> pages) {
    final questions = splitExamQuestions(
      EduExtractedMaterial(
        fileName: material.fileName,
        format: material.format,
        pages: [
          for (final page in pages)
            EduMaterialPage(pageNumber: page.pageNumber, label: page.provenanceTag, text: page.text),
        ],
        truncated: false,
        warning: material.warning,
      ),
    );
    final view = redactMaterialPages(pages, questions);
    if (pages.length == 1) return {pages.single.pageNumber: view.safePageText.trim()};
    // Mapped answers are held on the individual questions. Only an unmapped
    // key uses the page-level field, so both must be empty to index raw text.
    if (view.maskedAnswer == null && !questions.any((q) => q.hasMaskedSolution)) {
      return {for (final page in pages) page.pageNumber: page.text.trim()};
    }

    // Only project student prompts from the full, redacted paper. A page
    // containing just answers still has a searchable filename and page tag.
    final byPage = <String, List<String>>{};
    for (final question in questions) {
      final prompt = question.buildStudentPrompt();
      if (prompt.isNotEmpty && view.safePageText.contains(prompt)) {
        (byPage[question.pageLabel] ??= []).add(prompt);
      }
    }
    return {for (final page in pages) page.pageNumber: byPage[page.provenanceTag]?.join('\n\n') ?? ''};
  }

  /// Indexes one cached source page of an [EduMaterialRecord].
  static EduSearchDocument fromSourcePage(
    EduMaterialRecord material,
    EduSourcePageRecord page, {
    String? subject,
    String? bookId,
  }) {
    final pages = [...material.pages];
    final index = pages.indexWhere((p) => p.pageNumber == page.pageNumber);
    if (index < 0) {
      pages.add(page);
    } else {
      pages[index] = page;
    }
    final body = _searchablePages(material, pages)[page.pageNumber] ?? '';
    return _sourcePage(material, page, body, subject: subject, bookId: bookId);
  }

  static EduSearchDocument _sourcePage(
    EduMaterialRecord material,
    EduSourcePageRecord page,
    String body, {
    String? subject,
    String? bookId,
  }) {
    final cleanSubject = _cleanOptional(subject);
    final subtitleParts = <String>[?cleanSubject, material.format.toUpperCase(), page.provenanceTag];
    return EduSearchDocument(
      id: 'material:${material.id}:p${page.pageNumber}',
      kind: EduSearchKind.materialPage,
      title: '${material.fileName} · ${page.displayLabel}',
      body: body,
      subject: cleanSubject,
      subtitle: subtitleParts.join(' · '),
      tags: List.unmodifiable(
        _dedupeStrings([material.fileName, page.displayLabel, page.provenanceTag, material.format, ?cleanSubject]),
      ),
      metadata: Map.unmodifiable(<String, Object?>{
        'materialId': material.id,
        'fileName': material.fileName,
        'format': material.format,
        'pageNumber': page.pageNumber,
        'pageLabel': page.displayLabel,
        if (bookId != null && bookId.trim().isNotEmpty) 'bookId': bookId.trim(),
        'subject': ?cleanSubject,
      }),
    );
  }

  /// Indexes all cached source pages of a bookshelf [EduMaterialRecord]
  /// (falling back to a material-level document when no pages are cached).
  static List<EduSearchDocument> fromBookshelfMaterial(EduMaterialRecord material, {String? subject, String? bookId}) {
    if (material.pages.isEmpty) {
      final cleanSubject = _cleanOptional(subject);
      return List.unmodifiable([
        EduSearchDocument(
          id: 'material:${material.id}',
          kind: EduSearchKind.materialPage,
          title: material.fileName,
          body: material.warning?.trim().isNotEmpty == true
              ? '${material.fileName}（${material.format.toUpperCase()}）· ${material.warning!.trim()}'
              : '${material.fileName}（${material.format.toUpperCase()} · ${material.questionCount} 题）',
          subject: cleanSubject,
          subtitle: [
            ?cleanSubject,
            material.format.toUpperCase(),
            if (material.questionCount > 0) '${material.questionCount} 题',
          ].join(' · '),
          tags: List.unmodifiable(_dedupeStrings([material.fileName, material.format, ?cleanSubject])),
          metadata: Map.unmodifiable(<String, Object?>{
            'materialId': material.id,
            'fileName': material.fileName,
            'format': material.format,
            'questionCount': material.questionCount,
            if (bookId != null && bookId.trim().isNotEmpty) 'bookId': bookId.trim(),
            'subject': ?cleanSubject,
          }),
        ),
      ]);
    }
    final bodies = _searchablePages(material, material.pages);
    return List.unmodifiable([
      for (final page in material.pages)
        _sourcePage(material, page, bodies[page.pageNumber] ?? '', subject: subject, bookId: bookId),
    ]);
  }

  /// Indexes all materials belonging to a single [EduSubjectBook].
  static List<EduSearchDocument> fromSubjectBook(EduSubjectBook book) {
    final docs = <EduSearchDocument>[];
    for (final material in book.materials) {
      docs.addAll(fromBookshelfMaterial(material, subject: book.name, bookId: book.id));
    }
    return List.unmodifiable(docs);
  }

  /// Indexes all subject books in an [EduBookshelfState].
  static List<EduSearchDocument> fromBookshelfState(EduBookshelfState state, {bool includeArchived = false}) {
    final docs = <EduSearchDocument>[];
    for (final book in state.books) {
      if (!includeArchived && book.archived) continue;
      docs.addAll(fromSubjectBook(book));
    }
    return List.unmodifiable(docs);
  }

  /// Indexes a single [StudyLedgerItem] from the DSH-EDU study ledger.
  static EduSearchDocument fromLedgerItem(StudyLedgerItem item) {
    final bodyParts = <String>[
      if (item.mistake != null && item.mistake!.trim().isNotEmpty) '易错点：${item.mistake!.trim()}',
      if (item.note != null && item.note!.trim().isNotEmpty) item.note!.trim(),
      if (item.structure != null && item.structure!.trim().isNotEmpty) '题型结构：${item.structure!.trim()}',
      if (item.sourceRef != null && item.sourceRef!.trim().isNotEmpty) '出处：${item.sourceRef!.trim()}',
      if (item.source != null && item.source!.trim().isNotEmpty) '来源：${item.source!.trim()}',
    ];
    final body = bodyParts.isEmpty ? '${item.label}（${item.status.badge}）' : bodyParts.join(' · ');

    final subtitleParts = <String>[
      item.subject,
      item.status.badge,
      if (item.sourceRef != null && item.sourceRef!.trim().isNotEmpty) item.sourceRef!.trim(),
    ];

    final tags = _dedupeStrings([
      item.subject,
      item.key,
      item.status.badge,
      item.status.wireValue,
      if (item.pending) '待独立过',
      if (item.assisted) '受助',
      if (item.boardId != null) item.boardId!,
      if (item.sourceRef != null) item.sourceRef!,
    ]);

    return EduSearchDocument(
      id: 'ledger:${item.key}',
      kind: EduSearchKind.ledgerItem,
      title: item.title,
      body: body,
      subject: _cleanOptional(item.subject),
      subtitle: subtitleParts.join(' · '),
      tags: List.unmodifiable(tags),
      metadata: Map.unmodifiable(<String, Object?>{
        'ledgerKey': item.key,
        'sessionId': item.sessionId,
        'status': item.status.wireValue,
        'pending': item.pending,
        'assisted': item.assisted,
        'reviewStage': item.reviewStage,
        if (item.boardId != null) 'boardId': item.boardId,
        if (item.sourceRef != null) 'sourceRef': item.sourceRef,
        if (item.mistake != null) 'mistake': item.mistake,
        if (item.nextReviewAt != null) 'nextReviewAt': item.nextReviewAt,
      }),
    );
  }

  /// Indexes every item in a [StudyLedger].
  static List<EduSearchDocument> fromStudyLedger(StudyLedger ledger) =>
      List.unmodifiable([for (final item in ledger.items) fromLedgerItem(item)]);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduSearchDocument &&
          id == other.id &&
          kind == other.kind &&
          title == other.title &&
          body == other.body &&
          subject == other.subject &&
          subtitle == other.subtitle &&
          _stringListEquals(tags, other.tags);

  @override
  int get hashCode => Object.hash(id, kind, title, body, subject, subtitle, Object.hashAll(tags));

  @override
  String toString() => 'EduSearchDocument(id: $id, kind: ${kind.name}, title: $title)';
}

/// One ranked search hit returned by [EduKnowledgeSearchIndex.search].
final class EduSearchHit {
  const EduSearchHit({
    required this.document,
    required this.score,
    required this.snippet,
    this.matchRanges = const [],
    this.titleMatchRanges = const [],
  });

  final EduSearchDocument document;
  final double score;

  /// Contextual preview excerpt (`<= 120` chars by default) centered around
  /// the strongest query match.
  final String snippet;

  /// Sorted, non-overlapping `(start, end)` character spans within [snippet].
  final List<(int start, int end)> matchRanges;

  /// Sorted, non-overlapping `(start, end)` character spans within
  /// `document.title`.
  final List<(int start, int end)> titleMatchRanges;

  @override
  String toString() =>
      'EduSearchHit(id: ${document.id}, score: ${score.toStringAsFixed(3)}, snippetLen: ${snippet.length})';
}

/// Bilingual tokenizer for Chinese + English/math study text.
///
/// - Normalizes full-width ASCII digits/letters and lowercases Latin/number
///   words (`\w+`), preserving math identifiers (`sin`, `cos`, `matrix`, `α`, `λ`).
/// - Generates overlapping CJK bigrams **and** CJK unigrams for contiguous
///   Chinese spans (e.g. `"分部积分"` -> `["分部", "部积", "积分", "分", "部", "积", "分"]`)
///   so partial Chinese queries match accurately with zero external NLP deps.
List<String> eduTokenizeSearchText(String text) {
  if (text.isEmpty) return const [];

  final tokens = <String>[];
  final wordBuf = StringBuffer();
  final cjkRun = <String>[];

  void flushWord() {
    if (wordBuf.isEmpty) return;
    tokens.add(wordBuf.toString());
    wordBuf.clear();
  }

  void flushCjk() {
    if (cjkRun.isEmpty) return;
    if (cjkRun.length >= 2) {
      for (var i = 0; i < cjkRun.length - 1; i++) {
        tokens.add('${cjkRun[i]}${cjkRun[i + 1]}');
      }
    }
    for (final ch in cjkRun) {
      tokens.add(ch);
    }
    cjkRun.clear();
  }

  for (final rune in text.runes) {
    final normalized = _normalizeAsciiRune(rune);
    if (_isWordRune(normalized)) {
      flushCjk();
      wordBuf.writeCharCode(normalized);
    } else if (_isCjkRune(rune)) {
      flushWord();
      cjkRun.add(String.fromCharCode(rune));
    } else {
      flushWord();
      flushCjk();
    }
  }
  flushWord();
  flushCjk();

  return tokens;
}

/// Offline Okapi BM25 search engine over whiteboards, bookshelf pages, study
/// ledger items, and Academic Studio commands.
class EduKnowledgeSearchIndex {
  EduKnowledgeSearchIndex({
    Iterable<EduSearchDocument> documents = const [],
    this.k1 = 1.5,
    this.b = 0.75,
    this.titleBoost = 2.4,
    this.tagSubjectBoost = 1.6,
  }) {
    addAll(documents);
  }

  /// BM25 term-frequency saturation parameter (standard default `1.5`).
  final double k1;

  /// BM25 document-length normalization parameter (standard default `0.75`).
  final double b;

  /// Multiplier applied to BM25 scores matched in `document.title`.
  final double titleBoost;

  /// Multiplier applied to BM25 scores matched in `document.tags` & `subject`.
  final double tagSubjectBoost;

  final Map<String, EduSearchDocument> _docsById = <String, EduSearchDocument>{};
  bool _dirty = true;

  // Cached inverted index structures rebuilt lazily when `_dirty` is true.
  List<_IndexedDoc> _indexedDocs = const [];
  Map<String, int> _docFreq = const {};
  Map<String, List<int>> _postings = const {};
  List<String> _latinVocab = const [];
  double _avgTitleLen = 1.0;
  double _avgTagLen = 1.0;
  double _avgBodyLen = 1.0;

  int get documentCount => _docsById.length;

  bool get isEmpty => _docsById.isEmpty;

  bool get isNotEmpty => _docsById.isNotEmpty;

  List<EduSearchDocument> get documents => List.unmodifiable(_docsById.values);

  /// Distinct non-empty subjects currently present in the index.
  List<String> get subjects {
    final seen = <String, String>{};
    for (final doc in _docsById.values) {
      final subj = doc.subject?.trim();
      if (subj == null || subj.isEmpty) continue;
      seen.putIfAbsent(normalizeEduSubjectName(subj), () => subj);
    }
    return List.unmodifiable(seen.values);
  }

  void addDocument(EduSearchDocument document) {
    _docsById[document.id] = document;
    _dirty = true;
  }

  void addAll(Iterable<EduSearchDocument> documents) {
    var added = false;
    for (final doc in documents) {
      _docsById[doc.id] = doc;
      added = true;
    }
    if (added) _dirty = true;
  }

  void removeDocument(String id) {
    if (_docsById.remove(id) != null) {
      _dirty = true;
    }
  }

  void clear() {
    if (_docsById.isNotEmpty) {
      _docsById.clear();
      _dirty = true;
    }
  }

  /// Replace the whole board so a shorter visible prefix cannot leave stale hits.
  void addBoardDoc(EduBoardDoc doc) {
    _docsById.removeWhere((_, entry) => entry.kind == EduSearchKind.boardStep && entry.metadata['boardId'] == doc.id);
    addAll(EduSearchDocument.fromBoardDoc(doc));
  }

  /// Convenience helper indexing all pages of [material].
  void addBookshelfMaterial(EduMaterialRecord material, {String? subject, String? bookId}) =>
      addAll(EduSearchDocument.fromBookshelfMaterial(material, subject: subject, bookId: bookId));

  /// Convenience helper indexing all materials of [book].
  void addSubjectBook(EduSubjectBook book) => addAll(EduSearchDocument.fromSubjectBook(book));

  /// Convenience helper indexing all subject books in [state].
  void addBookshelfState(EduBookshelfState state, {bool includeArchived = false}) =>
      addAll(EduSearchDocument.fromBookshelfState(state, includeArchived: includeArchived));

  /// Convenience helper indexing a single [StudyLedgerItem].
  void addLedgerItem(StudyLedgerItem item) => addDocument(EduSearchDocument.fromLedgerItem(item));

  /// Convenience helper indexing every item in [ledger].
  void addStudyLedger(StudyLedger ledger) => addAll(EduSearchDocument.fromStudyLedger(ledger));

  /// Convenience helper adding the built-in Academic Studio quick commands.
  void addDefaultCommands() => addAll(EduSearchDocument.defaultStudioCommands());

  /// Searches the index using Okapi BM25 with field boosts and exact-substring
  /// bonuses, returning top [limit] ranked hits with contextual snippets and
  /// highlight spans.
  List<EduSearchHit> search(
    String query, {
    EduSearchKind? kind,
    Set<EduSearchKind>? kinds,
    String? subject,
    int limit = 20,
    int maxSnippetLength = 120,
  }) {
    if (limit <= 0 || _docsById.isEmpty) return const [];
    _ensureBuilt();

    final normalizedSubject = subject == null ? '' : normalizeEduSubjectName(subject);
    final allowedKinds = kinds ?? (kind == null ? null : {kind});
    final trimmedQuery = query.trim();

    bool passesFilters(_IndexedDoc indexed) {
      final doc = indexed.doc;
      if (allowedKinds != null && !allowedKinds.contains(doc.kind)) return false;
      if (normalizedSubject.isNotEmpty) {
        if (indexed.normalizedSubject != normalizedSubject) return false;
      }
      return true;
    }

    // Empty query returns default browse list (commands first, then study records).
    if (trimmedQuery.isEmpty) {
      final browse = <_IndexedDoc>[
        for (final entry in _indexedDocs)
          if (passesFilters(entry)) entry,
      ];
      browse.sort((a, b) {
        final kindCmp = _browsePriority(a.doc.kind).compareTo(_browsePriority(b.doc.kind));
        if (kindCmp != 0) return kindCmp;
        return a.insertionOrder.compareTo(b.insertionOrder);
      });
      return List.unmodifiable([
        for (final entry in browse.take(limit))
          EduSearchHit(
            document: entry.doc,
            score: 0,
            snippet: _buildPreviewSnippet(entry.doc, maxLength: maxSnippetLength),
          ),
      ]);
    }

    final queryTokens = eduTokenizeSearchText(trimmedQuery);
    final normalizedQuery = _collapseLower(trimmedQuery);

    // Count query term frequencies & check whether query contains multi-char
    // terms (CJK bigrams or Latin/math words). When multi-char terms are
    // present, require at least one multi-char or exact-substring match so
    // incidental single-character Chinese hits (like "的") never pollute results.
    final queryTermFreq = <String, int>{};
    var hasCjkBigram = false;
    var hasMultiCharTerm = false;
    for (final token in queryTokens) {
      queryTermFreq[token] = (queryTermFreq[token] ?? 0) + 1;
      if (_isCjkBigram(token)) {
        hasCjkBigram = true;
        hasMultiCharTerm = true;
      } else if (!_isSingleCjkChar(token)) {
        hasMultiCharTerm = true;
      }
    }

    // Identify candidate documents from inverted postings (plus Latin prefix
    // candidates and exact-substring fallbacks).
    final candidateIndices = <int>{};
    final prefixMatchesByQueryToken = <String, List<String>>{};

    for (final token in queryTermFreq.keys) {
      final exactPostings = _postings[token];
      if (exactPostings != null) {
        candidateIndices.addAll(exactPostings);
      }
      if (_isLatinPrefixEligible(token)) {
        final matchedTerms = _findPrefixTerms(token);
        if (matchedTerms.isNotEmpty) {
          prefixMatchesByQueryToken[token] = matchedTerms;
          for (final term in matchedTerms) {
            final termPostings = _postings[term];
            if (termPostings != null) {
              candidateIndices.addAll(termPostings);
            }
          }
        }
      }
    }

    // Also include documents with a direct substring match (handles symbols or
    // formulas like `x^2` or `P.14` even if stripped by tokenization).
    if (normalizedQuery.isNotEmpty) {
      for (var i = 0; i < _indexedDocs.length; i++) {
        if (candidateIndices.contains(i)) continue;
        final entry = _indexedDocs[i];
        if (!passesFilters(entry)) continue;
        if (entry.lowerTitle.contains(normalizedQuery) ||
            entry.lowerTagsAndSubject.contains(normalizedQuery) ||
            entry.lowerBody.contains(normalizedQuery)) {
          candidateIndices.add(i);
        }
      }
    }

    final nDocs = _indexedDocs.length;
    final scored = <({EduSearchDocument doc, _IndexedDoc indexed, double score})>[];

    for (final docIdx in candidateIndices) {
      final entry = _indexedDocs[docIdx];
      if (!passesFilters(entry)) continue;

      var score = 0.0;
      var matchedStrongTerm = !hasMultiCharTerm;

      for (final qEntry in queryTermFreq.entries) {
        final term = qEntry.key;
        final isSingleCjk = _isSingleCjkChar(term);
        final qWeight = _queryTermWeight(term, hasCjkBigram: hasCjkBigram);

        final exactTitleTf = entry.titleTf[term] ?? 0;
        final exactTagTf = entry.tagTf[term] ?? 0;
        final exactBodyTf = entry.bodyTf[term] ?? 0;

        if (exactTitleTf > 0 || exactTagTf > 0 || exactBodyTf > 0) {
          if (!isSingleCjk) matchedStrongTerm = true;
          final df = _docFreq[term] ?? 1;
          final idf = _idf(nDocs, df);
          if (exactTitleTf > 0) {
            score += qWeight * titleBoost * idf * _bm25Tf(exactTitleTf, entry.titleLen, _avgTitleLen);
          }
          if (exactTagTf > 0) {
            score += qWeight * tagSubjectBoost * idf * _bm25Tf(exactTagTf, entry.tagLen, _avgTagLen);
          }
          if (exactBodyTf > 0) {
            score += qWeight * idf * _bm25Tf(exactBodyTf, entry.bodyLen, _avgBodyLen);
          }
        } else if (prefixMatchesByQueryToken[term] case final prefixTerms?) {
          // Discounted prefix match for live typing (e.g. "ank" -> "anki", "matr" -> "matrix").
          var bestPrefixScore = 0.0;
          for (final pTerm in prefixTerms) {
            final pTitleTf = entry.titleTf[pTerm] ?? 0;
            final pTagTf = entry.tagTf[pTerm] ?? 0;
            final pBodyTf = entry.bodyTf[pTerm] ?? 0;
            if (pTitleTf == 0 && pTagTf == 0 && pBodyTf == 0) continue;
            final df = _docFreq[pTerm] ?? 1;
            final idf = _idf(nDocs, df);
            var termScore = 0.0;
            if (pTitleTf > 0) {
              termScore += titleBoost * idf * _bm25Tf(pTitleTf, entry.titleLen, _avgTitleLen);
            }
            if (pTagTf > 0) {
              termScore += tagSubjectBoost * idf * _bm25Tf(pTagTf, entry.tagLen, _avgTagLen);
            }
            if (pBodyTf > 0) {
              termScore += idf * _bm25Tf(pBodyTf, entry.bodyLen, _avgBodyLen);
            }
            if (termScore > bestPrefixScore) bestPrefixScore = termScore;
          }
          if (bestPrefixScore > 0) {
            matchedStrongTerm = true;
            score += qWeight * 0.55 * bestPrefixScore;
          }
        }
      }

      // Exact substring bonus preserving field hierarchy: title > tags/subject > body.
      if (normalizedQuery.length >= 2) {
        if (entry.lowerTitle == normalizedQuery) {
          matchedStrongTerm = true;
          score += 4.0;
        } else if (entry.lowerTitle.contains(normalizedQuery)) {
          matchedStrongTerm = true;
          score += 2.6;
        } else if (entry.lowerTagsAndSubject.contains(normalizedQuery)) {
          matchedStrongTerm = true;
          score += 1.6;
        } else if (entry.lowerBody.contains(normalizedQuery)) {
          matchedStrongTerm = true;
          score += 1.0;
        }
      } else if (normalizedQuery.length == 1 && score == 0) {
        if (entry.lowerTitle.contains(normalizedQuery)) {
          matchedStrongTerm = true;
          score += 1.2;
        } else if (entry.lowerTagsAndSubject.contains(normalizedQuery)) {
          matchedStrongTerm = true;
          score += 0.8;
        } else if (entry.lowerBody.contains(normalizedQuery)) {
          matchedStrongTerm = true;
          score += 0.5;
        }
      }

      if (score > 0 && matchedStrongTerm) {
        scored.add((doc: entry.doc, indexed: entry, score: score));
      }
    }

    scored.sort((a, b) {
      final scoreCmp = b.score.compareTo(a.score);
      if (scoreCmp != 0) return scoreCmp;
      final kindCmp = a.doc.kind.index.compareTo(b.doc.kind.index);
      if (kindCmp != 0) return kindCmp;
      final titleCmp = a.doc.title.compareTo(b.doc.title);
      if (titleCmp != 0) return titleCmp;
      return a.doc.id.compareTo(b.doc.id);
    });

    final highlightNeedles = _buildHighlightNeedles(trimmedQuery, queryTokens);

    return List.unmodifiable([
      for (final item in scored.take(limit)) _materializeHit(item.doc, item.score, highlightNeedles, maxSnippetLength),
    ]);
  }

  /// Counts total hits per [EduSearchKind] for the current [query] & [subject],
  /// useful for live count badges on category filter pills.
  Map<EduSearchKind, int> countByKind(String query, {String? subject}) {
    final counts = <EduSearchKind, int>{for (final kind in EduSearchKind.values) kind: 0};
    final hits = search(query, subject: subject, limit: _docsById.length.clamp(1, 10000));
    for (final hit in hits) {
      counts[hit.document.kind] = (counts[hit.document.kind] ?? 0) + 1;
    }
    return Map.unmodifiable(counts);
  }

  void _ensureBuilt() {
    if (!_dirty) return;
    _dirty = false;

    final indexed = <_IndexedDoc>[];
    final dfMap = <String, int>{};
    final postings = <String, List<int>>{};
    final latinSet = <String>{};

    var totalTitleLen = 0;
    var totalTagLen = 0;
    var totalBodyLen = 0;

    var order = 0;
    for (final doc in _docsById.values) {
      final titleTokens = eduTokenizeSearchText(doc.title);
      final tagSource = <String>[
        if (doc.subject != null && doc.subject!.trim().isNotEmpty) doc.subject!.trim(),
        ...doc.tags,
      ].join(' ');
      final tagTokens = eduTokenizeSearchText(tagSource);
      final bodySource = <String>[
        if (doc.body.trim().isNotEmpty) doc.body.trim(),
        if (doc.subtitle != null && doc.subtitle!.trim().isNotEmpty) doc.subtitle!.trim(),
      ].join(' ');
      final bodyTokens = eduTokenizeSearchText(bodySource);

      final titleTf = _countFreq(titleTokens);
      final tagTf = _countFreq(tagTokens);
      final bodyTf = _countFreq(bodyTokens);

      totalTitleLen += titleTokens.length;
      totalTagLen += tagTokens.length;
      totalBodyLen += bodyTokens.length;

      final docIdx = indexed.length;
      final uniqueTerms = <String>{...titleTf.keys, ...tagTf.keys, ...bodyTf.keys};
      for (final term in uniqueTerms) {
        dfMap[term] = (dfMap[term] ?? 0) + 1;
        postings.putIfAbsent(term, () => <int>[]).add(docIdx);
        if (_isLatinPrefixEligible(term)) {
          latinSet.add(term);
        }
      }

      indexed.add(
        _IndexedDoc(
          doc: doc,
          insertionOrder: order++,
          normalizedSubject: doc.subject == null ? '' : normalizeEduSubjectName(doc.subject!),
          lowerTitle: _collapseLower(doc.title),
          lowerTagsAndSubject: _collapseLower(tagSource),
          lowerBody: _collapseLower(bodySource),
          titleTf: titleTf,
          tagTf: tagTf,
          bodyTf: bodyTf,
          titleLen: titleTokens.length,
          tagLen: tagTokens.length,
          bodyLen: bodyTokens.length,
        ),
      );
    }

    final count = math.max(1, indexed.length);
    _indexedDocs = indexed;
    _docFreq = dfMap;
    _postings = postings;
    _latinVocab = latinSet.toList()..sort();
    _avgTitleLen = math.max(1.0, totalTitleLen / count);
    _avgTagLen = math.max(1.0, totalTagLen / count);
    _avgBodyLen = math.max(1.0, totalBodyLen / count);
  }

  /// Smoothed Okapi BM25+ IDF: always strictly positive and strictly decreasing
  /// in document frequency, so rarer terms always outrank common terms even in
  /// small personal libraries.
  double _idf(int nDocs, int df) => math.log(1.0 + (nDocs - df + 0.5) / (df + 0.5));

  double _bm25Tf(int tf, int fieldLen, double avgFieldLen) {
    final normLen = avgFieldLen <= 0 ? 1.0 : fieldLen / avgFieldLen;
    final denom = tf + k1 * (1.0 - b + b * normLen);
    return denom <= 0 ? 0.0 : (tf * (k1 + 1.0)) / denom;
  }

  double _queryTermWeight(String term, {required bool hasCjkBigram}) {
    if (hasCjkBigram && _isSingleCjkChar(term)) {
      // De-emphasize single CJK characters when the query also forms bigrams
      // so exact 2-character phrases strongly outrank incidental single chars.
      return 0.42;
    }
    return 1.0;
  }

  List<String> _findPrefixTerms(String prefix) {
    if (_latinVocab.isEmpty) return const [];
    // Binary search for first vocabulary entry >= prefix.
    var lo = 0;
    var hi = _latinVocab.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_latinVocab[mid].compareTo(prefix) < 0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    final matches = <String>[];
    for (var i = lo; i < _latinVocab.length && matches.length < 16; i++) {
      final term = _latinVocab[i];
      if (!term.startsWith(prefix)) break;
      if (term != prefix) matches.add(term);
    }
    return matches;
  }

  static int _browsePriority(EduSearchKind kind) => switch (kind) {
    EduSearchKind.command => 0,
    EduSearchKind.ledgerItem => 1,
    EduSearchKind.boardStep => 2,
    EduSearchKind.materialPage => 3,
  };

  static EduSearchHit _materializeHit(EduSearchDocument doc, double score, List<String> needles, int maxSnippetLength) {
    final sourceText = doc.body.trim().isNotEmpty
        ? doc.body.trim()
        : (doc.subtitle?.trim().isNotEmpty == true ? doc.subtitle!.trim() : doc.title.trim());

    final snippet = _extractSnippet(sourceText, needles, maxLength: maxSnippetLength);
    final matchRanges = _findHighlightRanges(snippet, needles);
    final titleMatchRanges = _findHighlightRanges(doc.title, needles);

    return EduSearchHit(
      document: doc,
      score: score,
      snippet: snippet,
      matchRanges: matchRanges,
      titleMatchRanges: titleMatchRanges,
    );
  }
}

final class _IndexedDoc {
  const _IndexedDoc({
    required this.doc,
    required this.insertionOrder,
    required this.normalizedSubject,
    required this.lowerTitle,
    required this.lowerTagsAndSubject,
    required this.lowerBody,
    required this.titleTf,
    required this.tagTf,
    required this.bodyTf,
    required this.titleLen,
    required this.tagLen,
    required this.bodyLen,
  });

  final EduSearchDocument doc;
  final int insertionOrder;
  final String normalizedSubject;
  final String lowerTitle;
  final String lowerTagsAndSubject;
  final String lowerBody;
  final Map<String, int> titleTf;
  final Map<String, int> tagTf;
  final Map<String, int> bodyTf;
  final int titleLen;
  final int tagLen;
  final int bodyLen;
}

Map<String, int> _countFreq(List<String> tokens) {
  if (tokens.isEmpty) return const {};
  final freq = <String, int>{};
  for (final token in tokens) {
    freq[token] = (freq[token] ?? 0) + 1;
  }
  return freq;
}

String _buildPreviewSnippet(EduSearchDocument doc, {required int maxLength}) {
  final raw = doc.body.trim().isNotEmpty
      ? doc.body.trim()
      : (doc.subtitle?.trim().isNotEmpty == true ? doc.subtitle!.trim() : doc.title.trim());
  final singleLine = _normalizeSnippetWhitespace(raw);
  if (maxLength <= 0) return '';
  if (singleLine.length <= maxLength) return singleLine;
  if (maxLength <= 1) return '…';
  return '${_safeSubstring(singleLine, 0, maxLength - 1).trimRight()}…';
}

/// Builds prioritized highlight needles (longest exact query phrase first, then
/// whitespace clauses, Latin words, CJK bigrams, and fallback CJK unigrams).
List<String> _buildHighlightNeedles(String rawQuery, List<String> tokens) {
  final needles = <String>[];
  final seen = <String>{};

  void add(String candidate) {
    final clean = candidate.trim().toLowerCase();
    if (clean.isEmpty) return;
    if (seen.add(clean)) needles.add(clean);
  }

  final collapsed = rawQuery.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (collapsed.isNotEmpty) add(collapsed);

  for (final clause in collapsed.split(' ')) {
    if (clause.length >= 2) add(clause);
  }

  // Prefer multi-char tokens (Latin words & CJK bigrams) before single CJK chars.
  final multiChar = <String>[];
  final singleChar = <String>[];
  for (final token in tokens) {
    if (token.length >= 2) {
      multiChar.add(token);
    } else if (token.isNotEmpty) {
      singleChar.add(token);
    }
  }
  multiChar.sort((a, b) => b.length.compareTo(a.length));
  for (final t in multiChar) {
    add(t);
  }
  for (final t in singleChar) {
    add(t);
  }
  return needles;
}

/// Extracts a contextual window of at most [maxLength] UTF-16 code units
/// centered around the strongest match of [needles] in [source].
String _extractSnippet(String source, List<String> needles, {int maxLength = 120}) {
  final clean = _normalizeSnippetWhitespace(source);
  if (maxLength <= 0 || clean.isEmpty) return '';
  if (clean.length <= maxLength) return clean;
  if (maxLength <= 2) return _safeSubstring(clean, 0, maxLength);

  final lower = clean.toLowerCase();
  var anchorStart = -1;
  var anchorLen = 0;

  for (final needle in needles) {
    final idx = lower.indexOf(needle);
    if (idx >= 0) {
      anchorStart = idx;
      anchorLen = needle.length;
      break;
    }
  }

  if (anchorStart < 0) {
    return '${_safeSubstring(clean, 0, maxLength - 1).trimRight()}…';
  }

  // Reserve up to 2 code units for potential leading/trailing ellipses.
  final innerBudget = math.max(1, maxLength - 2);
  final anchorCenter = anchorStart + (anchorLen ~/ 2);
  var start = math.max(0, anchorCenter - (innerBudget ~/ 2));
  var end = math.min(clean.length, start + innerBudget);
  if (end - start < innerBudget) {
    start = math.max(0, end - innerBudget);
  }

  // Avoid starting mid-word for ASCII tokens when a nearby space exists.
  if (start > 0 && start < anchorStart) {
    final spaceIdx = clean.indexOf(' ', start);
    if (spaceIdx > start && spaceIdx - start <= 10 && spaceIdx + 1 <= anchorStart) {
      start = spaceIdx + 1;
    }
  }

  final hasPrefix = start > 0;
  final hasSuffix = end < clean.length;
  final available = maxLength - (hasPrefix ? 1 : 0) - (hasSuffix ? 1 : 0);
  if (end - start > available) {
    end = math.min(clean.length, start + available);
    // Ensure anchorStart remains visible if anchor was pushed out.
    if (anchorStart >= end) {
      start = math.max(0, anchorStart - (available ~/ 3));
      end = math.min(clean.length, start + available);
    }
  }

  final slice = _safeSubstring(clean, start, end);
  final prefix = start > 0 ? '…' : '';
  final suffix = end < clean.length ? '…' : '';
  final result = '$prefix$slice$suffix';
  return result.length <= maxLength ? result : _safeSubstring(result, 0, maxLength);
}

/// Locates sorted, non-overlapping highlight spans `(start, end)` inside [text].
List<(int start, int end)> _findHighlightRanges(String text, List<String> needles) {
  if (text.isEmpty || needles.isEmpty) return const [];

  final lower = text.toLowerCase();
  final rawSpans = <(int start, int end)>[];

  // Try multi-char needles first; fall back to single-char needles only if
  // nothing longer matched so highlights stay crisp and noise-free.
  final longNeedles = [
    for (final n in needles)
      if (n.length >= 2) n,
  ];
  final shortNeedles = [
    for (final n in needles)
      if (n.length == 1) n,
  ];

  void scanNeedles(List<String> list) {
    for (final needle in list) {
      var cursor = 0;
      while (cursor < lower.length) {
        final idx = lower.indexOf(needle, cursor);
        if (idx < 0) break;
        final end = math.min(idx + needle.length, text.length);
        if (end > idx) {
          rawSpans.add((idx, end));
        }
        cursor = idx + 1;
      }
    }
  }

  scanNeedles(longNeedles);
  if (rawSpans.isEmpty) {
    scanNeedles(shortNeedles);
  }
  if (rawSpans.isEmpty) return const [];

  rawSpans.sort((a, b) {
    final startCmp = a.$1.compareTo(b.$1);
    if (startCmp != 0) return startCmp;
    return b.$2.compareTo(a.$2);
  });

  final merged = <(int start, int end)>[];
  var current = rawSpans.first;
  for (var i = 1; i < rawSpans.length; i++) {
    final next = rawSpans[i];
    if (next.$1 <= current.$2) {
      if (next.$2 > current.$2) {
        current = (current.$1, next.$2);
      }
    } else {
      merged.add(current);
      current = next;
    }
  }
  merged.add(current);
  return List.unmodifiable(merged);
}

String _normalizeSnippetWhitespace(String raw) =>
    raw.replaceAll(RegExp(r'[\r\n\t]+'), ' ').replaceAll(RegExp(r' {2,}'), ' ').trim();

String _safeSubstring(String s, int start, int end) {
  var safeStart = start.clamp(0, s.length);
  var safeEnd = end.clamp(safeStart, s.length);
  if (safeStart > 0 && safeStart < s.length && _isLowSurrogate(s.codeUnitAt(safeStart))) {
    safeStart += 1;
  }
  if (safeEnd > safeStart && safeEnd < s.length && _isLowSurrogate(s.codeUnitAt(safeEnd))) {
    safeEnd -= 1;
  }
  if (safeEnd <= safeStart) return '';
  return s.substring(safeStart, safeEnd);
}

bool _isLowSurrogate(int codeUnit) => codeUnit >= 0xDC00 && codeUnit <= 0xDFFF;

int _normalizeAsciiRune(int rune) {
  // Full-width digits '０'-'９' -> '0'-'9'
  if (rune >= 0xFF10 && rune <= 0xFF19) return rune - 0xFEE0;
  // Full-width uppercase 'Ａ'-'Ｚ' -> 'a'-'z'
  if (rune >= 0xFF21 && rune <= 0xFF3A) return rune - 0xFEE0 + 32;
  // Full-width lowercase 'ａ'-'ｚ' -> 'a'-'z'
  if (rune >= 0xFF41 && rune <= 0xFF5A) return rune - 0xFEE0;
  // ASCII uppercase 'A'-'Z' -> 'a'-'z'
  if (rune >= 0x41 && rune <= 0x5A) return rune + 32;
  return rune;
}

bool _isWordRune(int rune) {
  // ASCII lowercase letters, digits, underscore
  if ((rune >= 0x61 && rune <= 0x7A) || (rune >= 0x30 && rune <= 0x39) || rune == 0x5F) {
    return true;
  }
  // Greek mathematical symbols (α..ω, Α..Ω)
  if (rune >= 0x0370 && rune <= 0x03FF) {
    return true;
  }
  return false;
}

bool _isCjkRune(int rune) =>
    (rune >= 0x4E00 && rune <= 0x9FFF) ||
    (rune >= 0x3400 && rune <= 0x4DBF) ||
    (rune >= 0xF900 && rune <= 0xFAFF) ||
    (rune >= 0x20000 && rune <= 0x2A6DF);

bool _isSingleCjkChar(String token) {
  final runes = token.runes;
  return runes.length == 1 && _isCjkRune(runes.first);
}

bool _isCjkBigram(String token) {
  final runes = token.runes.toList(growable: false);
  return runes.length == 2 && _isCjkRune(runes[0]) && _isCjkRune(runes[1]);
}

bool _isLatinPrefixEligible(String token) {
  if (token.length < 2) return false;
  for (final cu in token.codeUnits) {
    final isAsciiWord = (cu >= 0x61 && cu <= 0x7A) || (cu >= 0x30 && cu <= 0x39) || cu == 0x5F;
    if (!isAsciiWord) return false;
  }
  return true;
}

String _collapseLower(String raw) => raw.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

String? _cleanOptional(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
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

bool _stringListEquals(List<String> a, List<String> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
