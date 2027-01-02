// Unified pure-Dart EDU Workspace Bridge connecting Wave-1 engines
// (EduMaterialParser, EduExamSplitter, EduBookshelfNotifier, EduBoardArchive,
// StudyLedgerLocalWriter, EduMathVerifier, and exam-sprint state) into clean
// Riverpod providers and zero-answer-leak orchestration helpers.
//
// Kept outside lib/ui/ with ZERO lib/ui/ imports to obey
// test/arch/import_direction_test.dart.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../board/edu_board_archive.dart';
import '../board/edu_math_expr.dart';
import '../state/account_state.dart';
import '../state/edu_host_scope.dart';
import '../state/hosts_state.dart' show HostKind, activeHostProvider, hostsProvider, relayAccountProvider;
import '../state/sessions_state.dart' show currentSessionProvider;
import '../state/study_ledger_state.dart';
import 'edu_bookshelf_model.dart';
import 'edu_bookshelf_store.dart';
import 'edu_exam_splitter.dart';
import 'edu_material_parser.dart';
import 'edu_paper_identity.dart';

export 'edu_bookshelf_model.dart' show eduQuestionsFromRecord;

part 'edu_review_cycle.dart';

// ---------------------------------------------------------------------------
// 1. Whiteboard Archive Providers
// ---------------------------------------------------------------------------

/// Monotonic revision counter watched by [eduBoardSnapshotsProvider] so board
/// archive mutations refresh drawers and study desks immediately.
class EduBoardArchiveRevision extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

final eduBoardSupportDirectoryProvider = Provider<Future<Directory> Function()>(
  (ref) => getApplicationSupportDirectory,
);

/// Legacy archives may belong to any host. Even the default host needs its
/// own namespace; a display name is neither stable nor an owner identifier.
final eduBoardArchiveProvider = Provider<EduBoardArchive>((ref) {
  final scope = ref.watch(eduHostScopeProvider);
  final support = ref.watch(eduBoardSupportDirectoryProvider);
  return EduBoardArchive(
    hostScope: scope,
    rootDir: () async => Directory.fromUri((await support()).uri.resolve('edu_boards_by_host/$scope/')),
  );
});

/// Revision counter bumped whenever snapshots in [eduBoardArchiveProvider] change.
final eduBoardArchiveRevisionProvider = NotifierProvider<EduBoardArchiveRevision, int>(
  EduBoardArchiveRevision.new,
);

/// Immediately triggers [eduBoardSnapshotsProvider] to reload from disk.
/// Accepts a [WidgetRef], [Ref], or [ProviderContainer].
void bumpEduBoardArchive(Object ref) {
  switch (ref) {
    case final WidgetRef r:
      r.read(eduBoardArchiveRevisionProvider.notifier).bump();
    case final Ref r:
      r.read(eduBoardArchiveRevisionProvider.notifier).bump();
    case final ProviderContainer c:
      c.read(eduBoardArchiveRevisionProvider.notifier).bump();
    default:
      throw ArgumentError.value(ref, 'ref', 'Expected WidgetRef, Ref, or ProviderContainer');
  }
}

/// Reactive list of archived whiteboard snapshots sorted newest-first.
final eduBoardSnapshotsProvider = FutureProvider.autoDispose<List<EduBoardSnapshot>>((ref) async {
  ref.watch(eduBoardArchiveRevisionProvider);
  final archive = ref.watch(eduBoardArchiveProvider);
  return archive.listSnapshots();
});

/// Subject-filtered reactive view of [eduBoardSnapshotsProvider].
final eduBoardSnapshotsBySubjectProvider = FutureProvider.autoDispose.family<List<EduBoardSnapshot>, String?>((
  ref,
  subject,
) async {
  ref.watch(eduBoardArchiveRevisionProvider);
  final archive = ref.watch(eduBoardArchiveProvider);
  return archive.listSnapshots(subject: subject);
});

/// Atomically saves [snapshot] into [eduBoardArchiveProvider], bumps
/// [eduBoardArchiveRevisionProvider], and optionally links the board to the
/// subject bookshelf and/or study ledger.
Future<EduBoardSnapshot> saveEduBoardSnapshot(
  Object ref,
  EduBoardSnapshot snapshot, {
  String? subjectName,
  String? ledgerKey,
  String? sessionId,
  bool linkToBookshelf = false,
  bool linkToLedger = false,
}) async {
  final EduBoardArchive archive;
  final EduBookshelfNotifier? bookshelf;
  final StudyLedgerLocalWriter? ledgerWriter;

  final effectiveSubject = _trimOrNull(subjectName) ?? (linkToBookshelf ? _trimOrNull(snapshot.subject) : null);
  final effectiveLedgerKey = _trimOrNull(ledgerKey) ?? (linkToLedger ? _trimOrNull(snapshot.ledgerKey) : null);

  switch (ref) {
    case final WidgetRef r:
      archive = r.read(eduBoardArchiveProvider);
      bookshelf = effectiveSubject != null ? r.read(eduBookshelfProvider.notifier) : null;
      ledgerWriter = effectiveLedgerKey != null ? r.read(studyLedgerWriterProvider) : null;
    case final Ref r:
      archive = r.read(eduBoardArchiveProvider);
      bookshelf = effectiveSubject != null ? r.read(eduBookshelfProvider.notifier) : null;
      ledgerWriter = effectiveLedgerKey != null ? r.read(studyLedgerWriterProvider) : null;
    case final ProviderContainer c:
      archive = c.read(eduBoardArchiveProvider);
      bookshelf = effectiveSubject != null ? c.read(eduBookshelfProvider.notifier) : null;
      ledgerWriter = effectiveLedgerKey != null ? c.read(studyLedgerWriterProvider) : null;
    default:
      throw ArgumentError.value(ref, 'ref', 'Expected WidgetRef, Ref, or ProviderContainer');
  }

  final saved = await archive.saveSnapshot(snapshot.copyWith(sessionId: snapshot.sessionId ?? sessionId));
  bumpEduBoardArchive(ref);

  if (bookshelf != null && effectiveSubject != null) {
    final book = await bookshelf.ensureSubject(effectiveSubject);
    await bookshelf.linkBoard(book.id, saved.shelfKey);
  }

  if (ledgerWriter != null && effectiveLedgerKey != null) {
    try {
      await ledgerWriter.linkBoard(
        key: effectiveLedgerKey,
        boardId: saved.id,
        sessionId: saved.sessionId,
      );
    } on Object {
      // Best-effort ledger linking when guest filesystem is unavailable.
    }
  }

  return saved;
}

// ---------------------------------------------------------------------------
// 2. Material Intake Pipeline Helper
// ---------------------------------------------------------------------------

/// Result of offline material extraction + answer-masked exam splitting.
final class EduAnalyzedIntake {
  const EduAnalyzedIntake({
    required this.extracted,
    required this.questions,
    required this.pageCount,
    required this.questionCount,
    this.firstQuestionStem,
    this.warning,
  });

  final EduExtractedMaterial extracted;
  final List<EduParsedQuestion> questions;
  final int pageCount;
  final int questionCount;
  final String? firstQuestionStem;
  final String? warning;

  /// First parsed question, or `null` when no explicit question was extracted.
  EduParsedQuestion? get firstQuestion => questions.isEmpty ? null : questions.first;

  /// Original total page count (equals [pageCount]).
  int get sourcePageCount => pageCount;

  /// Number of source pages actually inspected for text extraction.
  int get inspectedPageCount => extracted.resolvedInspectedPageCount;

  /// Number of inspected pages that yielded non-empty extracted text.
  int get extractedTextPageCount => extracted.extractedTextPageCount;

  /// Number of extractable text pages dropped solely due to the `maxChars` cap.
  int get charTruncatedPageCount => extracted.charTruncatedPageCount;

  /// Number of inspected source pages without extracted text (e.g. scanned/image pages).
  int get missingTextPageCount => extracted.missingTextPageCount;

  bool get hasMissingTextPages => missingTextPageCount > 0;
  bool get hasQuestions => questions.isNotEmpty;
  bool get hasText => extracted.hasText;

  @override
  String toString() =>
      'EduAnalyzedIntake(fileName: ${extracted.fileName}, pages: $pageCount, '
      'extractedTextPages: $extractedTextPageCount, questions: $questionCount, warning: $warning)';
}

/// Pure-Dart offline orchestration for material intake:
/// extract -> split & mask answers -> persist to bookshelf -> build zero-leak prompt.
abstract final class EduMaterialIntakePipeline {
  static int _materialIdSeq = 0;

  static final RegExp _kControlCharsRe = RegExp(r'[\u0000-\u001F\u007F\u202A-\u202E\u2066-\u2069]');
  static final RegExp _kSectionHeadingRe = RegExp(
    r'^\s*(?:'
    r'#{1,6}\s+\S'
    r'|第[零一二三四五六七八九十百\d]+[章节单元篇部分]\b'
    r'|(?:chapter|unit|section|part)\s+\d'
    r'|[一二三四五六七八九十]+[、.．]\s*\S'
    r'|(?:(?:单项|多项|单|多)?选择|填空|简答|论述|计算|判断|证明|解答)题(?:\s|$|[（(])'
    r')',
    caseSensitive: false,
  );
  static final RegExp _kNewQuestionStemRe = RegExp(
    r'^\s*(?:'
    r'(?:[【\[]\s*)?(?:问(?:题)?|练习题?|例题?|题目|试题|question|q)\s*\d*\s*[:：、.．)）】\]]'
    r'|(?:第\s*\d{1,4}\s*题|[（(]\d{1,4}[）)]|\d{1,4}(?:[.．](?!\d)|[、)）:：]))\s*'
    r'(?:.*(?:[?？]|_{2,}|[（(]\s*[）)])|(?:求|计算(?!机)|判断|请(?:问|说明|写出|证明|计算|分析|比较|解释|简述|列举|推导|求)|已知|试(?:述|求|说明|比较|证明)|写出|推导|简述|说明|证明|论述|解释|设(?!计|备|施|置)|若|下列|比较|列举|如何|为什么|什么是|what |how |which |explain |prove |find |calculate |describe |compare |solve ))'
    r')',
    caseSensitive: false,
  );
  static final RegExp _kParenInlineAnswerInnerRe = RegExp(
    r'^(?:参考答案|正确答案|标准答案|答案|答|answer|ans)(?:\s*[:：]\s*|\s+)(.+)$',
    caseSensitive: false,
  );
  static final RegExp _kTrailingInlineAnswerRe = RegExp(
    r'(?:^|[\s。；;，,?!？！])(?:'
    r'[【\[](?:参考答案|正确答案|标准答案|答案|解析|详解|解答|答|解|answer|ans|solution|explanation)[】\]]\s*[:：]?'
    r'|(?:参考答案|正确答案|标准答案|答案|答案解析|参考解析|解析|详解|解答|\banswer|\bans|\bsolution|\bexplanation|(?<![作回])答|(?<![求详图无理])解)\s*[:：]'
    r')',
    caseSensitive: false,
  );

  /// Extracts page-numbered text from [bytes] (or wraps [rawText] safely) and
  /// runs [splitExamQuestions] so Question #1 is immediately ready with
  /// reference answers strictly masked.
  static EduAnalyzedIntake analyze({
    required String fileName,
    Uint8List? bytes,
    String? rawText,
    int maxChars = kEduDefaultMaxMaterialChars,
  }) {
    final cleanedName = fileName.replaceAll(_kControlCharsRe, '').trim();
    final hasBytes = bytes != null && bytes.isNotEmpty;
    final hasRawText = rawText != null && rawText.trim().isNotEmpty;

    final EduExtractedMaterial extracted;
    if (hasBytes) {
      final safeName = cleanedName.isEmpty ? '未命名资料' : cleanedName;
      extracted = extractMaterialBytes(safeName, bytes, maxChars: maxChars);
    } else if (hasRawText) {
      final safeName = cleanedName.isEmpty ? '粘贴材料' : cleanedName;
      final parsed = extractMaterialBytes(
        '_raw_intake.txt',
        Uint8List.fromList(utf8.encode(rawText)),
        maxChars: maxChars,
      );
      extracted = EduExtractedMaterial(
        fileName: safeName,
        format: _inferTextFormat(safeName),
        pages: parsed.pages,
        truncated: parsed.truncated,
        warning: parsed.warning,
      );
    } else if (bytes != null) {
      final safeName = cleanedName.isEmpty ? '未命名资料' : cleanedName;
      extracted = extractMaterialBytes(safeName, bytes, maxChars: maxChars);
    } else {
      final safeName = cleanedName.isEmpty ? '粘贴材料' : cleanedName;
      extracted = EduExtractedMaterial(
        fileName: safeName,
        format: _inferTextFormat(safeName),
        pages: const [],
        truncated: false,
        warning: '未读取到可用文字',
      );
    }

    final questions = splitExamQuestions(extracted);
    final rawFirstStem = questions.isEmpty ? null : questions.first.studentStem.trim();

    return EduAnalyzedIntake(
      extracted: extracted,
      questions: questions,
      pageCount: extracted.totalSourcePageCount,
      questionCount: questions.length,
      firstQuestionStem: (rawFirstStem == null || rawFirstStem.isEmpty) ? null : rawFirstStem,
      warning: extracted.warning,
    );
  }

  /// Atomically ensures [subjectName] exists on the personal bookshelf,
  /// converts extracted [EduMaterialPage] entries into [EduSourcePageRecord]
  /// provenance records, persists them strictly via
  /// [EduBookshelfNotifier.ensureSubjectAndAddMaterial], and returns the
  /// persisted record.
  static Future<EduMaterialRecord> persistToBookshelf({
    required EduBookshelfNotifier bookshelf,
    required String subjectName,
    required EduAnalyzedIntake analyzed,
    DateTime? now,
    bool strictPersist = true,
  }) async {
    final normalizedSubject = normalizeEduSubjectDisplayName(subjectName);
    final effectiveSubject = normalizedSubject.isEmpty ? '未分科' : normalizedSubject;

    final timestamp = (now ?? DateTime.now()).toUtc();
    final pages = List<EduSourcePageRecord>.unmodifiable([
      for (var i = 0; i < analyzed.extracted.pages.length; i++)
        EduSourcePageRecord(
          pageNumber: analyzed.extracted.pages[i].pageNumber >= 1 ? analyzed.extracted.pages[i].pageNumber : i + 1,
          label: analyzed.extracted.pages[i].label,
          text: analyzed.extracted.pages[i].text,
        ),
    ]);

    // Reimporting the very same legacy paper must not clear an earlier view.
    late final tag = eduPaperTag(analyzed.extracted.fileName, pages.map((p) => p.text));
    final saved = await bookshelf.ensureSubjectAndAddMaterial(
      effectiveSubject,
      (existingBook) {
        final previous = existingBook?.materials
            .where((m) => m.hasLegacyKeys && m.fileName.trim() == analyzed.extracted.fileName.trim() && m.paperTag == tag)
            .firstOrNull;
        final removed = existingBook?.removedLegacyNumbers;
        final removedNumbers = removed == null || removed.isEmpty ? null : removed[tag];
        return EduMaterialRecord(
          scopedKeys: previous?.scopedKeys ?? (removedNumbers?.isNotEmpty ?? true),
          legacyNumbers: previous?.legacyNumbers ?? removedNumbers ?? const [],
          id: _nextMaterialId(analyzed.extracted, timestamp),
          fileName: analyzed.extracted.fileName,
          format: analyzed.extracted.format,
          importedAt: timestamp.toIso8601String(),
          pages: pages,
          questionCount: analyzed.questionCount,
          warning: analyzed.warning,
        );
      },
    );

    return saved.material;
  }

  /// Builds a crisp, zero-answer-leak tutor prompt for the requested intake mode:
  /// - `'practiceMasked'`: presents ONLY Question #1's [EduParsedQuestion.buildStudentPrompt]
  ///   (never leaking `maskedAnswer` or `maskedExplanation`) and instructs the tutor
  ///   to wait for the student's attempt without spoiling.
  /// - `'whiteboardLecture'`: asks the tutor to open a step-by-step interactive
  ///   `dsh-board` walkthrough for Question #1 / excerpt with `say`, `cues`, and
  ///   an interactive lab.
  /// - `'quickReference'`: asks for faithful source page lookup only (view-and-leave,
  ///   no forced quiz).
  static String buildIntakePrompt({
    required String subject,
    required EduAnalyzedIntake analyzed,
    required String modeName,
    EduMaterialRecord? savedMaterial,
    int? sprintMinutes,
  }) {
    final cleanSubject = normalizeEduSubjectDisplayName(subject);
    final effectiveSubject = cleanSubject.isEmpty ? '未分科' : cleanSubject;
    final normalizedMode = modeName.trim().toLowerCase();
    final validSprintMinutes = (sprintMinutes != null && sprintMinutes > 0) ? sprintMinutes : null;

    if (normalizedMode == 'quickreference' || normalizedMode == 'quick_reference') {
      return _buildQuickReferencePrompt(subject: effectiveSubject, analyzed: analyzed);
    }
    final build = normalizedMode == 'whiteboardlecture' || normalizedMode == 'whiteboard_lecture'
        ? _buildWhiteboardLecturePrompt
        : _buildPracticeMaskedPrompt;
    final prompt = build(subject: effectiveSubject, analyzed: analyzed, sprintMinutes: validSprintMinutes);
    final first = savedMaterial != null && savedMaterial.hasLegacyKeys
        ? eduQuestionsFromRecord(savedMaterial).firstOrNull
        : analyzed.firstQuestion;
    if (first == null) return prompt;
    final key = eduLedgerKeyForQuestion(subject: effectiveSubject, question: first);
    return '$prompt\n本题白板的 ledgerKey 请原样填写「$key」。';
  }

  /// Builds a zero-answer-leak practice prompt for a specific [question] inside
  /// a study or sprint session.
  static String buildQuestionPrompt({
    required String subject,
    required EduParsedQuestion question,
    int? questionIndex,
    int? totalQuestions,
    int? sprintMinutes,
    EduReviewCycle? cycle,
  }) {
    final cleanSubject = normalizeEduSubjectDisplayName(subject);
    final effectiveSubject = cleanSubject.isEmpty ? '未分科' : cleanSubject;
    final buf = StringBuffer()..writeln('科目：$effectiveSubject');
    if (questionIndex != null && totalQuestions != null && totalQuestions > 0) {
      buf.writeln('进度：第 ${questionIndex + 1} / $totalQuestions 题');
    }
    if (sprintMinutes != null && sprintMinutes > 0) {
      final key = eduLedgerKeyForQuestion(subject: effectiveSubject, question: question);
      if (sprintMinutes >= Duration.minutesPerDay) {
        buf.writeln('复习周期：${formatEduReviewDurationLabel(sprintMinutes)} · ${cycle?.label ?? '分阶段练习'}');
      } else {
        buf.writeln('冲刺时间盒：$sprintMinutes 分钟（保持冷静节奏，一题一练）');
      }
      buf.writeln('本题白板的 ledgerKey 请原样填写「$key」。');
    }
    buf
      ..writeln('来源：${question.sourceFile} · ${question.pageLabel}（第 ${question.numberLabel} 题）')
      ..writeln()
      ..writeln(question.buildStudentPrompt());
    if (question.missingFigure) {
      buf
        ..writeln()
        ..writeln('（原题含配图，请提醒我对照原页核对图形，不要凭空臆造图上信息。）');
    }
    if (cycle?.isRetest(question) == true) {
      buf.writeln();
      buf.write('请围绕上面原题的考点出一道换结构新题用于闭卷复测，不复述原题，不提供答案或提示，等我作答后再核验。');
      return buf.toString();
    }
    buf
      ..writeln()
      ..write('参考答案已遮挡。请先等我作答或说出第一步思路，不要直接剧透答案或完整推导；卡住时每次只给 1 条最小提示。');
    return buf.toString();
  }

  static String _buildPracticeMaskedPrompt({
    required String subject,
    required EduAnalyzedIntake analyzed,
    required int? sprintMinutes,
  }) {
    final fileName = analyzed.extracted.fileName;
    final first = analyzed.firstQuestion;
    final buf = StringBuffer()
      ..writeln('【遮答案练题】科目：$subject')
      ..writeln(
        '资料：《$fileName》（共 ${analyzed.pageCount} 页，拆出 ${analyzed.questionCount} 道题，参考答案与解析已离线遮挡）',
      );
    if (analyzed.hasMissingTextPages && analyzed.hasText) {
      buf.writeln(
        '说明：共 ${analyzed.pageCount} 页，提取到 ${analyzed.extractedTextPageCount} 页文字，'
        '另有 ${analyzed.missingTextPageCount} 页未提取到文字，如涉及扫描/图片页请提醒我按页截图框选单题。',
      );
    }
    if (sprintMinutes != null && sprintMinutes >= Duration.minutesPerDay) {
      buf.writeln('复习周期：${formatEduReviewDurationLabel(sprintMinutes)}，分阶段练习和复测。');
    } else if (sprintMinutes != null) {
      buf.writeln('时间盒：本次开启 $sprintMinutes 分钟考前冲刺，按一题一节奏推进。');
    }

    if (first != null) {
      buf
        ..writeln('当前第 1 题（题号：${first.numberLabel} · 来源：${first.sourceFile} · ${first.pageLabel}）：')
        ..writeln()
        ..writeln(first.buildStudentPrompt());
      if (first.missingFigure) {
        buf
          ..writeln()
          ..writeln('说明：原题提及配图，请提示我对照原页核对图形，切勿凭空补全图上数据。');
      }
      buf
        ..writeln()
        ..write('要求：请先让我自己作答或说出第一步思路，严禁直接剧透参考答案、完整解析或后续题目；如我求助，每次只给 1 步最小启发提示。');
      return buf.toString();
    }

    if (analyzed.hasText) {
      for (final page in analyzed.extracted.pages) {
        final excerpt = _safeExcerpt(page.text, maxChars: 600);
        if (excerpt.isNotEmpty) {
          buf
            ..writeln('来源页：${page.label}')
            ..writeln()
            ..writeln(excerpt)
            ..writeln()
            ..write('要求：请基于上方原文只提第 1 道聚焦小问让我先独立作答，不要直接给出答案或长篇剧透。');
          return buf.toString();
        }
      }
    }

    if (analyzed.warning != null && analyzed.warning!.trim().isNotEmpty) {
      buf.writeln('提取提示：${analyzed.warning!.trim()}');
    }
    buf
      ..writeln()
      ..write('当前尚未提取到可拆题的文字内容。请等待我框选拍照单题或粘贴题干，不要编造题目或答案。');
    return buf.toString();
  }

  static String _buildWhiteboardLecturePrompt({
    required String subject,
    required EduAnalyzedIntake analyzed,
    required int? sprintMinutes,
  }) {
    final fileName = analyzed.extracted.fileName;
    final first = analyzed.firstQuestion;
    final buf = StringBuffer()
      ..writeln('【白板分步精讲】科目：$subject')
      ..writeln('资料：《$fileName》（共 ${analyzed.pageCount} 页，拆出 ${analyzed.questionCount} 道题）');
    if (analyzed.hasMissingTextPages && analyzed.hasText) {
      buf.writeln(
        '说明：共 ${analyzed.pageCount} 页，提取到 ${analyzed.extractedTextPageCount} 页文字，'
        '另有 ${analyzed.missingTextPageCount} 页未提取到文字，如涉及扫描/图片页请提醒我按页截图框选单题。',
      );
    }
    if (sprintMinutes != null && sprintMinutes >= Duration.minutesPerDay) {
      buf.writeln('复习周期：${formatEduReviewDurationLabel(sprintMinutes)}，分阶段讲解和复测。');
    } else if (sprintMinutes != null) {
      buf.writeln('节奏：控制在 $sprintMinutes 分钟冲刺时间盒内，精炼分步讲解。');
    }

    if (first != null) {
      buf
        ..writeln('精讲目标：第 ${first.numberLabel} 题（来源：${first.sourceFile} · ${first.pageLabel}）')
        ..writeln()
        ..writeln(first.buildStudentPrompt())
        ..writeln()
        ..write(
          '要求：请直接在回复里输出单个 dsh-board 围栏 JSON 生成原生分步互动白板（开启 revealStepByStep / "reveal":"step"），'
          '先闭合简短有用的第 1 步 steps[0]（含 body 与简洁的语音讲解 say），供客户端解析并预览，是否展开白板遵循客户端设置。继续在同一 steps 数组续写后续步骤；'
          '无需调用工具绘图，严禁创建 HTML、网页或文件附件，也不要先报计划。'
          '每步配合与步骤同步的视觉高亮线索 cues，并在合适时嵌入互动实验区（interactive lab）供我动手调节验证，'
          '同时标注来源原页（${first.pageLabel}）。',
        );
      return buf.toString();
    }

    if (analyzed.hasText) {
      final firstPage = analyzed.extracted.pages.first;
      final excerpt = _safeExcerpt(firstPage.text, maxChars: 800);
      buf
        ..writeln('精讲节选（${firstPage.label}）：')
        ..writeln()
        ..writeln(excerpt)
        ..writeln()
        ..write(
          '要求：请围绕上方节选直接在回复里输出单个 dsh-board 围栏 JSON 生成原生分步互动白板（开启 revealStepByStep / "reveal":"step"），'
          '先闭合简短有用的第 1 步 steps[0]（含 body 与简洁 say 讲解），供客户端解析并预览，是否展开白板遵循客户端设置。继续在同一 steps 数组续写后续步骤；'
          '无需调用工具绘图，严禁创建 HTML、网页或文件附件，也不要先报计划。'
          '每步配备 cues 高亮引导，并在合适时嵌入互动实验区（interactive lab）直观演示核心概念，注明来源页 ${firstPage.label}。',
        );
      return buf.toString();
    }

    if (analyzed.warning != null && analyzed.warning!.trim().isNotEmpty) {
      buf.writeln('提取提示：${analyzed.warning!.trim()}');
    }
    buf
      ..writeln()
      ..write('当前材料暂无可读文字，请先引导我上传清晰单题截图或粘贴讲义段落，再开启 dsh-board 互动白板精讲。');
    return buf.toString();
  }

  static String _buildQuickReferencePrompt({
    required String subject,
    required EduAnalyzedIntake analyzed,
  }) {
    final fileName = analyzed.extracted.fileName;
    final collectedPages = analyzed.extracted.pages.length;
    final knownSourceTotal = analyzed.extracted.sourcePageCount;
    final summaryPages = knownSourceTotal != null
        ? '共 ${analyzed.pageCount} 页'
        : (analyzed.extracted.truncated ? '已收录 $collectedPages 页，超出上限未完全扫描' : '共 ${analyzed.pageCount} 页');
    final buf = StringBuffer()
      ..writeln('【原页速查】科目：$subject')
      ..writeln('资料：《$fileName》（$summaryPages）');
    if (analyzed.hasMissingTextPages && analyzed.hasText) {
      buf.writeln(
        '说明：共 ${analyzed.pageCount} 页，提取到 ${analyzed.extractedTextPageCount} 页文字，'
        '另有 ${analyzed.missingTextPageCount} 页未提取到文字。',
      );
    }

    if (analyzed.hasText) {
      final pageLabels = [
        for (final page in analyzed.extracted.pages.take(8)) page.label,
      ].join(' / ');
      final suffix = collectedPages > 8 ? ' 等共 $collectedPages 页' : '';
      final totalNote = knownSourceTotal != null && analyzed.pageCount > collectedPages
          ? '（原文共 ${analyzed.pageCount} 页）'
          : '';
      buf.writeln('已收录页签：$pageLabels$suffix$totalNote');

      final firstPage = analyzed.extracted.pages.first;
      final preview = _safeExcerpt(firstPage.text, maxChars: 700);
      buf
        ..writeln()
        ..writeln('首页摘录（${firstPage.label}）：')
        ..writeln(preview);
    } else if (analyzed.warning != null && analyzed.warning!.trim().isNotEmpty) {
      buf.writeln('提取提示：${analyzed.warning!.trim()}');
    }

    buf
      ..writeln()
      ..write(
        '要求：本次仅为原文速查与对照，请严格依据原页内容忠实回答并标注来源页码（如 [P.1 原页]），'
        '不要强制出题、不要插入测验或要求复测，让我查完即走。',
      );
    return buf.toString();
  }

  static String _inferTextFormat(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot > 0 && dot < fileName.length - 1) {
      final ext = fileName.substring(dot + 1).toLowerCase();
      return switch (ext) {
        'md' || 'markdown' => 'md',
        'csv' => 'csv',
        'tsv' => 'tsv',
        _ => 'txt',
      };
    }
    return 'txt';
  }

  static String _nextMaterialId(EduExtractedMaterial extracted, DateTime timestampUtc) {
    final seq = ++_materialIdSeq;
    final fingerprint =
        '${extracted.fileName}|${extracted.format}|${extracted.totalChars}|${timestampUtc.microsecondsSinceEpoch}|$seq';
    final digest = sha256.convert(utf8.encode(fingerprint)).toString().substring(0, 12);
    return 'mat_${timestampUtc.microsecondsSinceEpoch.toRadixString(36)}_$digest';
  }

  static String _safeExcerpt(String raw, {required int maxChars}) {
    final sanitized = stripPromptInjectionLines(raw);
    if (containsAnswerTable(sanitized)) return '';
    final lines = sanitized.split('\n');
    final kept = <String>[];
    var inAnswerBlock = false;
    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final norm = normalizeHalfWidth(trimmed);
      if (isStandaloneAnswerLine(norm)) {
        inAnswerBlock = true;
        continue;
      }
      if (inAnswerBlock) {
        if (_kSectionHeadingRe.hasMatch(norm) || _kNewQuestionStemRe.hasMatch(norm)) {
          inAnswerBlock = false;
        } else {
          continue;
        }
      }
      final stripped = _stripInlineAnswers(trimmed);
      if (stripped.enteredAnswerTail) {
        inAnswerBlock = true;
      }
      if (stripped.text.isEmpty) continue;
      kept.add(stripped.text);
    }
    final joined = kept.join('\n');
    if (joined.length <= maxChars) return joined;
    return '${joined.substring(0, maxChars).trimRight()}…';
  }

  static ({String text, bool enteredAnswerTail}) _stripInlineAnswers(String line) {
    var current = line;
    // Strip balanced parenthesized inline answers such as `（答案：sin(x)）`, `（答案 B）`,
    // `(Answer: 42)`, or single filled-in bare choice blanks `（ B ）`.
    final out = StringBuffer();
    var i = 0;
    final bareLetterPositions = <int>[];
    // Pre-count bare `[（(]\s*[A-H]\s*[）)]` markers not preceded by ASCII identifier chars.
    var scan = 0;
    while (scan < current.length) {
      final c = current.codeUnitAt(scan);
      if (c == 0x28 || c == 0xFF08) {
        var depth = 1;
        var j = scan + 1;
        while (j < current.length && depth > 0) {
          final ch = current.codeUnitAt(j);
          if (ch == 0x28 || ch == 0xFF08) {
            depth++;
          } else if (ch == 0x29 || ch == 0xFF09) {
            depth--;
          }
          j++;
        }
        if (depth == 0) {
          final inner = current.substring(scan + 1, j - 1).trim();
          if (scan > 0 &&
              RegExp(r'^[A-H]$').hasMatch(inner) &&
              !RegExp(r'[A-Za-z0-9_]').hasMatch(current[scan - 1])) {
            bareLetterPositions.add(scan);
          }
          scan = j;
          continue;
        }
      }
      scan++;
    }
    final singleBarePos = bareLetterPositions.length == 1 ? bareLetterPositions.single : -1;

    while (i < current.length) {
      final c = current.codeUnitAt(i);
      if (c == 0x28 || c == 0xFF08) {
        var depth = 1;
        var j = i + 1;
        while (j < current.length && depth > 0) {
          final ch = current.codeUnitAt(j);
          if (ch == 0x28 || ch == 0xFF08) {
            depth++;
          } else if (ch == 0x29 || ch == 0xFF09) {
            depth--;
          }
          j++;
        }
        if (depth == 0) {
          final rawInner = current.substring(i + 1, j - 1);
          final normInner = normalizeHalfWidth(rawInner).trim();
          if (_kParenInlineAnswerInnerRe.hasMatch(normInner)) {
            i = j;
            continue;
          }
          if (i == singleBarePos) {
            final fullWidth = c == 0xFF08 || current.codeUnitAt(j - 1) == 0xFF09;
            final hasPadding = rawInner.length > rawInner.trim().length;
            final after = current.substring(j).trim();
            final atEndOrPunc = after.isEmpty || RegExp(r'^[。.!！?？;；,，]*$').hasMatch(after);
            if (fullWidth || hasPadding || atEndOrPunc) {
              if (!RegExp(r'[?？]\s*$').hasMatch(out.toString())) {
                out.write('（ ）');
              }
              i = j;
              continue;
            }
          }
        }
      }
      out.writeCharCode(c);
      i++;
    }
    current = out.toString().replaceAll(RegExp(r'[ \t]{2,}'), ' ').trim();

    // Strip unparenthesized trailing inline answers (`Answer: ...`, `答案：...`, `解：...`, `解析：...`).
    final norm = normalizeHalfWidth(current);
    final tailMatch = _kTrailingInlineAnswerRe.firstMatch(norm);
    if (tailMatch != null) {
      // Map cutoff safely (if zero-width chars were absent, indices match; otherwise re-match on current).
      final directMatch = _kTrailingInlineAnswerRe.firstMatch(current);
      final cutAt = directMatch?.start ?? (tailMatch.start <= current.length ? tailMatch.start : current.length);
      return (text: current.substring(0, cutAt).trim(), enteredAnswerTail: true);
    }
    return (text: current, enteredAnswerTail: false);
  }
}

// ---------------------------------------------------------------------------
// 3. Exam Sprint State & Controller
// ---------------------------------------------------------------------------

/// Immutable pure-Dart state for an active exam-sprint time-box session.
final class EduActiveSprint {
  const EduActiveSprint({
    required this.subject,
    required this.totalMinutes,
    required this.remainingSeconds,
    required this.queue,
    required this.currentIndex,
    required this.passedIds,
    required this.assistedIds,
    required this.deferredIds,
    required this.paused,
    this.cycle,
    this.saveFailed = false,
  });

  final String subject;
  final int totalMinutes;
  final int remainingSeconds;
  final List<EduParsedQuestion> queue;
  final int currentIndex;
  final Set<String> passedIds;
  final Set<String> assistedIds;
  final Set<String> deferredIds;
  final bool paused;
  final EduReviewCycle? cycle;
  final bool saveFailed;
  List<EduParsedQuestion> get _planned => cycle?.questions ?? queue;

  int get totalQuestions => queue.length;

  /// 1-based display index clamped to `[1, totalQuestions]` (or `0` if empty).
  int get displayIndex => queue.isEmpty ? 0 : (currentIndex + 1).clamp(1, queue.length);

  /// Current active question within the current stage.
  EduParsedQuestion? get currentQuestion =>
      (currentIndex >= 0 && currentIndex < queue.length) ? queue[currentIndex] : null;

  /// Compact, zero-answer-leak preview of the upcoming question, or `null` on the last item.
  String? get nextQuestionPreview {
    final nextIdx = currentIndex + 1;
    if (nextIdx < 0 || nextIdx >= queue.length) return null;
    final next = queue[nextIdx];
    final singleLine = _clipSingleLine(next.studentStem, 56);
    if (singleLine.isEmpty) return '第 ${next.numberLabel} 题';
    return '第 ${next.numberLabel} 题 · $singleLine';
  }

  /// Whether the learner is currently on the final question in [queue].
  bool get isLastQuestion => queue.isNotEmpty && currentIndex >= queue.length - 1;

  int get clampedRemainingSeconds => remainingSeconds < 0 ? 0 : remainingSeconds;

  bool get isTimeUp => cycle == null && clampedRemainingSeconds <= 0;

  /// Planned questions marked independently passed (disjoint from assisted/deferred).
  List<EduParsedQuestion> get passedQuestions => List<EduParsedQuestion>.unmodifiable([
    for (final q in _planned)
      if (passedIds.contains(q.id) && !assistedIds.contains(q.id) && !deferredIds.contains(q.id)) q,
  ]);

  /// Planned questions that required hints, walkthroughs, or still had gaps.
  List<EduParsedQuestion> get assistedQuestions => List<EduParsedQuestion>.unmodifiable([
    for (final q in _planned)
      if (assistedIds.contains(q.id)) q,
  ]);

  /// Planned questions explicitly deferred via 「稍后再看」 (excluding assisted items).
  List<EduParsedQuestion> get deferredQuestions => List<EduParsedQuestion>.unmodifiable([
    for (final q in _planned)
      if (deferredIds.contains(q.id) && !assistedIds.contains(q.id)) q,
  ]);

  /// Planned questions neither passed, assisted, nor deferred yet.
  List<EduParsedQuestion> get notReachedQuestions => List<EduParsedQuestion>.unmodifiable([
    for (final q in _planned)
      if (!passedIds.contains(q.id) && !assistedIds.contains(q.id) && !deferredIds.contains(q.id)) q,
  ]);

  /// Generates a calm, zero-answer-leak end-of-sprint review sheet in Markdown
  /// listing still-wrong / assisted, deferred, and not-reached questions.
  String summaryMarkdown() {
    final totalSec = totalMinutes * 60;
    final remSec = clampedRemainingSeconds;
    final elapsedSec = totalSec > 0 ? (totalSec - remSec).clamp(0, totalSec) : 0;

    final passed = passedQuestions;
    final assisted = assistedQuestions;
    final deferred = deferredQuestions;
    final notReached = notReachedQuestions;

    final buf = StringBuffer();
    if (cycle case final plan?) {
      buf
        ..writeln('## $subject · ${plan.duration}复习周期')
        ..writeln('- 当前：${plan.label} · 第 $displayIndex / $totalQuestions 题');
      if (plan.hasNext) buf.writeln('- 下阶段：${plan.next.label}');
      if (plan.bookId == null) buf.writeln('- 账本复测仅在本次会话中进行。');
      if (saveFailed) buf.writeln('- 进度暂未保存，下次操作会重试。');
    } else {
      buf
        ..writeln('## $subject · $totalMinutes 分钟冲刺复习单')
        ..writeln()
        ..writeln('- 用时：${_formatDuration(elapsedSec)}（剩余 ${_formatDuration(remSec)}）');
    }
    buf
      ..writeln('- 独立过：${passed.length} / ${_planned.length} 题')
      ..writeln(
        '- 待跟进：受助或有漏 ${assisted.length} 题 · 稍后再看 ${deferred.length} 题 · 未及作答 ${notReached.length} 题',
      );

    if (queue.isEmpty) {
      buf
        ..writeln()
        ..write('本次冲刺队列为空，导入试卷或粘贴题目后即可开始。');
      return buf.toString();
    }

    if (assisted.isEmpty && deferred.isEmpty && notReached.isEmpty) {
      buf
        ..writeln()
        ..write('本轮计划内的题目已全部独立过，保持节奏，按 1 天 / 3 天 / 7 天安排换结构复测即可。');
      return buf.toString();
    }

    if (assisted.isNotEmpty) {
      buf
        ..writeln()
        ..writeln('### 受助或有漏（优先换题无提示复测）');
      for (final q in assisted) {
        buf.writeln(_formatSummaryQuestionLine(q));
      }
    }

    if (deferred.isNotEmpty) {
      buf
        ..writeln()
        ..writeln('### 稍后再看（待补做）');
      for (final q in deferred) {
        buf.writeln(_formatSummaryQuestionLine(q));
      }
    }

    if (notReached.isNotEmpty) {
      buf
        ..writeln()
        ..writeln('### 未及作答（留到下一轮）');
      for (final q in notReached) {
        buf.writeln(_formatSummaryQuestionLine(q));
      }
    }

    return buf.toString().trimRight();
  }

  EduActiveSprint copyWith({
    String? subject,
    int? totalMinutes,
    int? remainingSeconds,
    List<EduParsedQuestion>? queue,
    int? currentIndex,
    Set<String>? passedIds,
    Set<String>? assistedIds,
    Set<String>? deferredIds,
    bool? paused,
    EduReviewCycle? cycle,
    bool? saveFailed,
  }) => EduActiveSprint(
    cycle: cycle ?? this.cycle,
    saveFailed: saveFailed ?? this.saveFailed,
    subject: subject ?? this.subject,
    totalMinutes: totalMinutes ?? this.totalMinutes,
    remainingSeconds: remainingSeconds ?? this.remainingSeconds,
    queue: queue == null ? this.queue : List<EduParsedQuestion>.unmodifiable(queue),
    currentIndex: currentIndex ?? this.currentIndex,
    passedIds: passedIds == null ? this.passedIds : Set<String>.unmodifiable(passedIds),
    assistedIds: assistedIds == null ? this.assistedIds : Set<String>.unmodifiable(assistedIds),
    deferredIds: deferredIds == null ? this.deferredIds : Set<String>.unmodifiable(deferredIds),
    paused: paused ?? this.paused,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduActiveSprint &&
          subject == other.subject &&
          totalMinutes == other.totalMinutes &&
          remainingSeconds == other.remainingSeconds &&
          currentIndex == other.currentIndex &&
          paused == other.paused &&
          cycle == other.cycle &&
          saveFailed == other.saveFailed &&
          _listEquals(queue, other.queue) &&
          _setEquals(passedIds, other.passedIds) &&
          _setEquals(assistedIds, other.assistedIds) &&
          _setEquals(deferredIds, other.deferredIds);

  @override
  int get hashCode => Object.hash(
    subject,
    totalMinutes,
    remainingSeconds,
    currentIndex,
    paused,
    cycle,
    saveFailed,
    Object.hashAll(queue),
    Object.hashAllUnordered(passedIds),
    Object.hashAllUnordered(assistedIds),
    Object.hashAllUnordered(deferredIds),
  );

  @override
  String toString() =>
      'EduActiveSprint(subject: $subject, totalMinutes: $totalMinutes, '
      'remainingSeconds: $remainingSeconds, index: $currentIndex/${queue.length}, paused: $paused)';

  static String _formatSummaryQuestionLine(EduParsedQuestion q) {
    final stemPreview = _clipSingleLine(q.studentStem, 72);
    return '- 第 ${q.numberLabel} 题（${q.sourceFile} · ${q.pageLabel}）：$stemPreview';
  }

  static String _formatDuration(int totalSeconds) {
    final clamped = totalSeconds < 0 ? 0 : totalSeconds;
    final hours = clamped ~/ 3600;
    final minutes = (clamped % 3600) ~/ 60;
    final seconds = clamped % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
  }
}

/// Riverpod controller managing an active exam-sprint time-box session.
class EduSprintController extends Notifier<EduActiveSprint?> {
  String? _sessionId;
  int _revision = 0;
  bool _restoreEnabled = false;
  bool _bindingDraft = false;

  void bindNewSession(String id) {
    final current = state;
    if (current == null || _sessionId != null) return;
    _sessionId = id;
    if (current.cycle?.bookId != null) {
      _bindingDraft = true;
      unawaited(_save(current));
    }
  }

  void _update(EduActiveSprint next) {
    state = next;
    if (next.cycle?.bookId != null && identical(state, next)) unawaited(_save(next));
  }

  Future<void> _save(EduActiveSprint next) async {
    final revision = ++_revision;
    final owner = ref.read(eduReviewOwnerProvider);
    if (owner == null) {
      state = next.copyWith(saveFailed: true);
      return;
    }
    final session = _sessionId;
    final store = ref.read(eduReviewStoreProvider);
    var failed = false;
    try {
      await store.save(owner, session, next, bindDraft: _bindingDraft);
    } on Object {
      failed = true;
    }
    if (!ref.mounted || revision != _revision) return;
    if (!failed) _bindingDraft = false;
    if (next.saveFailed != failed) state = next.copyWith(saveFailed: failed);
  }

  /// Only the chat surface restores a cycle. Pure short-sprint planning
  /// must not start an account connection or touch the progress store.
  void enableReviewCycles() {
    if (_restoreEnabled) return;
    _restoreEnabled = true;
    ref.listen(eduReviewOwnerProvider, (previous, next) {
      if (previous != next && (state == null || state?.cycle != null)) {
        state = null;
        unawaited(_restore());
      }
    });
    if (state == null) unawaited(_restore());
  }

  Future<void> _restore() async {
    if (!_restoreEnabled) return;
    _bindingDraft = false;
    final revision = ++_revision;
    final owner = ref.read(eduReviewOwnerProvider);
    final session = _sessionId = ref.read(currentSessionProvider);
    if (owner == null) return;
    final selection = ref.read(currentSessionProvider.notifier).selectionRevision;
    bool current() =>
        ref.mounted &&
        revision == _revision &&
        ref.read(currentSessionProvider.notifier).selectionRevision == selection &&
        ref.read(currentSessionProvider) == session &&
        ref.read(eduReviewOwnerProvider) == owner;
    final store = ref.read(eduReviewStoreProvider);
    try {
      final raw = await store.load(owner, session);
      if (raw == null || !current()) return;
      if (ref.read(eduBookshelfProvider).books.isEmpty) {
        await ref.read(eduBookshelfProvider.notifier).ready;
      }
      if (!current()) return;
      state = EduReviewStore.restore(raw, ref.read(eduBookshelfProvider));
    } on Object {
      // A failed read must not remove any saved progress.
    }
  }

  /// Capture before opening the gate. A timer tick keeps the queue identity,
  /// while restarting even the same paper creates a new queue.
  void Function(bool passed)? bindQuestion(String originalKey, String? sessionId) {
    final sprint = state;
    final question = sprint?.currentQuestion;
    if (sprint == null || question == null || _sessionId != sessionId ||
        eduLedgerKeyForQuestion(subject: sprint.subject, question: question) != originalKey) {
      return null;
    }
    return (passed) {
      if (!ref.mounted || !identical(state?.queue, sprint.queue) ||
          state?.currentQuestion?.id != question.id || _sessionId != sessionId) {
        return;
      }
      if (passed) {
        markPassed(question.id);
      } else {
        markAssisted(question.id);
      }
    };
  }

  @override
  EduActiveSprint? build() {
    // The queue outlives ChatScreen when another desktop surface replaces it.
    void switchScope() {
      state = null;
      unawaited(_restore());
    }

    ref.listen(currentSessionProvider, (_, next) {
      if (next != _sessionId) switchScope();
    });
    ref.listen(activeHostProvider, (previous, next) {
      if (previous != next) switchScope();
    });
    ref.listen(eduHostScopeProvider, (previous, next) {
      if (previous != next) switchScope();
    });
    return null;
  }

  /// Public read-only snapshot of the current active sprint, if any.
  EduActiveSprint? get activeSprint => state;

  /// Starts a new sprint time-box triaged by [planExamSprint] so assisted/wrong
  /// items come first, fresh items second, and already-passed items last within
  /// the 2/3 first-pass budget.
  void start({
    required String subject,
    required List<EduParsedQuestion> allQuestions,
    required int minutes,
    Set<String> assistedOrWrongIds = const {},
    Set<String> passedIds = const {},
    int? targetDifficulty,
    String? sessionId,
    String? bookId,
    StudyLedger ledger = StudyLedger.empty,
  }) {
    if (minutes >= Duration.minutesPerDay && bookId != null) enableReviewCycles();
    ++_revision;
    _bindingDraft = false;
    _sessionId = sessionId ?? ref.read(currentSessionProvider);
    final byKey = {for (final item in ledger.items) item.key: item};
    // A first pass can write only the variant. An actual original record
    // always wins, especially after the student has opened its answer.
    for (final item in ledger.items) {
      final original = item.variantOf;
      if (original != null && item.status == StudyItemStatus.independentPass && !item.assisted && !item.seenAnswer) {
        byKey.putIfAbsent(original, () => item);
      }
    }
    final weak = {...assistedOrWrongIds};
    final passed = {...passedIds};
    for (final q in allQuestions) {
      final item = byKey[eduLedgerKeyForQuestion(subject: subject, question: q)];
      if (item == null) continue;
      if (item.assisted || item.seenAnswer || item.status == StudyItemStatus.viewed ||
          item.status == StudyItemStatus.assistedOrGap || item.status == StudyItemStatus.needsReview) {
        weak.add(q.id);
        passed.remove(q.id);
      } else if (item.status == StudyItemStatus.independentPass) {
        passed.add(q.id);
      }
    }
    final effectiveMinutes = minutes < 1 ? 15 : minutes;
    final planned = planExamSprint(
      questions: allQuestions,
      minutes: effectiveMinutes,
      assistedOrWrongIds: weak,
      passedIds: passed,
      targetDifficulty: targetDifficulty,
    );
    final queue = planned.isNotEmpty
        ? planned
        : (allQuestions.isEmpty ? const <EduParsedQuestion>[] : <EduParsedQuestion>[allQuestions.first]);
    final cleanSubject = normalizeEduSubjectDisplayName(subject);

    final cycle = effectiveMinutes >= Duration.minutesPerDay && queue.isNotEmpty
        ? EduReviewCycle(
            days: effectiveMinutes ~/ Duration.minutesPerDay,
            start: ref.read(eduBookshelfClockProvider)(),
            bookId: bookId,
            questions: queue,
          )
        : null;
    _update(
      EduActiveSprint(
        cycle: cycle,
        subject: cleanSubject.isEmpty ? '考前冲刺' : cleanSubject,
        totalMinutes: effectiveMinutes,
        remainingSeconds: cycle == null ? effectiveMinutes * 60 : 0,
        queue: cycle?.queue() ?? List<EduParsedQuestion>.unmodifiable(queue),
        currentIndex: 0,
        passedIds: const <String>{},
        assistedIds: const <String>{},
        deferredIds: const <String>{},
        paused: false,
      ),
    );
  }

  /// Advances the sprint countdown by one second when active and unpaused.
  void tickSecond() {
    final current = state;
    if (current == null || current.paused || current.remainingSeconds <= 0) return;
    state = current.copyWith(remainingSeconds: current.remainingSeconds - 1);
  }

  /// Toggles pause/resume immediately without confirmation.
  void togglePause() {
    final current = state;
    if (current == null) return;
    _update(current.copyWith(paused: !current.paused));
  }

  /// Crossing a stage boundary pauses until the learner explicitly continues.
  void nextQuestion() {
    final current = state;
    if (current == null || current.queue.isEmpty || (current.paused && current.cycle != null)) return;
    if (current.currentIndex + 1 < current.queue.length) {
      _update(current.copyWith(currentIndex: current.currentIndex + 1));
    } else if (current.cycle case final plan? when plan.hasNext) {
      final next = plan.next;
      _update(
        current.copyWith(
          cycle: next,
          queue: next.queue(assisted: current.assistedIds, deferred: current.deferredIds, passed: current.passedIds),
          currentIndex: 0,
          paused: true,
        ),
      );
    }
  }

  /// Marks the current question as deferred（「稍后再看」）and immediately moves
  /// to the next question when one remains.
  void deferCurrent() {
    final current = state;
    if (current == null || (current.paused && current.cycle != null)) return;
    final question = current.currentQuestion;
    if (question == null) return;

    final nextDeferred = {...current.deferredIds, question.id};
    final nextPassed = {...current.passedIds}..remove(question.id);
    final nextIdx = current.currentIndex + 1 < current.queue.length ? current.currentIndex + 1 : current.currentIndex;

    _update(current.copyWith(currentIndex: nextIdx, passedIds: nextPassed, deferredIds: nextDeferred));
  }

  /// Records [qId] as independently passed within this sprint session.
  void markPassed(String qId) {
    final current = state;
    final id = qId.trim();
    if (current == null || id.isEmpty) return;

    final nextPassed = {...current.passedIds, id};
    final nextAssisted = {...current.assistedIds}..remove(id);
    final nextDeferred = {...current.deferredIds}..remove(id);

    _update(current.copyWith(passedIds: nextPassed, assistedIds: nextAssisted, deferredIds: nextDeferred));
  }

  /// Records [qId] as assisted or having a gap within this sprint session.
  void markAssisted(String qId) {
    final current = state;
    final id = qId.trim();
    if (current == null || id.isEmpty) return;

    final nextAssisted = {...current.assistedIds, id};
    final nextPassed = {...current.passedIds}..remove(id);
    final nextDeferred = {...current.deferredIds}..remove(id);

    _update(current.copyWith(passedIds: nextPassed, assistedIds: nextAssisted, deferredIds: nextDeferred));
  }

  /// A short practice can replace the visible bar without discarding the
  /// saved cycle. Only an explicit end removes calendar progress.
  Future<bool> end({bool clearProgress = true}) async {
    final revision = ++_revision;
    final current = state;
    if (clearProgress && current?.cycle?.bookId != null) {
      final owner = ref.read(eduReviewOwnerProvider);
      if (owner != null) {
        try {
          await ref.read(eduReviewStoreProvider).save(owner, _sessionId, null, bindDraft: _bindingDraft);
        } on Object {
          return false;
        }
        if (!ref.mounted || revision != _revision) return false;
      }
    }
    _sessionId = ref.read(currentSessionProvider);
    state = null;
    return true;
  }
}

/// Primary Riverpod provider for the active exam-sprint time-box session.
final eduSprintControllerProvider = NotifierProvider<EduSprintController, EduActiveSprint?>(
  EduSprintController.new,
);

/// Repeated imports share the same ledger entry and consume one sprint slot.
List<EduParsedQuestion> eduSprintQuestionsForBook(EduSubjectBook book) {
  final seen = <String>{};
  return [
    for (final material in book.materials)
      for (final question in eduQuestionsFromRecord(material))
        if (seen.add(question.id)) question,
  ];
}

/// Builds the canonical study-ledger key for a parsed question.
String eduLedgerKeyForQuestion({
  required String subject,
  required EduParsedQuestion question,
}) {
  final cleanSubject = normalizeEduSubjectDisplayName(subject);
  final effectiveSubject = cleanSubject.isEmpty ? '未分科' : cleanSubject;
  if (question.ledgerKey case final key?) return key;
  final source = question.sourceFile.trim().isEmpty ? '练习' : question.sourceFile.trim();
  final suffix = question.ledgerTag == null ? '' : '·${question.ledgerTag}';
  return '$effectiveSubject/$source·第${question.numberLabel}题$suffix';
}

/// Atomically records a sprint question outcome in [StudyLedgerLocalWriter]
/// (preserving the anti-self-deception invariant) and mirrors the verified
/// result into [EduSprintController].
Future<StudyLedgerWriteResult> recordEduSprintOutcome({
  required EduSprintController sprint,
  required StudyLedgerLocalWriter ledgerWriter,
  required EduParsedQuestion question,
  required bool independentPass,
  String? sessionId,
  String? boardId,
  String? mistake,
  String? note,
  DateTime? now,
}) async {
  final queue = sprint.activeSprint?.queue;
  final subject = sprint.activeSprint?.subject ?? '未分科';
  final key = eduLedgerKeyForQuestion(subject: subject, question: question);
  final sourceRef = '${question.sourceFile} · ${question.pageLabel}';

  final result = independentPass
      ? await ledgerWriter.recordIndependentPass(
          key: key,
          sessionId: sessionId,
          source: question.sourceFile,
          sourceRef: sourceRef,
          boardId: boardId,
          note: note,
          now: now,
        )
      : await ledgerWriter.recordAssist(
          key: key,
          sessionId: sessionId,
          source: question.sourceFile,
          sourceRef: sourceRef,
          boardId: boardId,
          mistake: mistake,
          note: note,
          now: now,
        );

  if (queue == null || !identical(sprint.activeSprint?.queue, queue)) return result;
  if (result.ok) {
    if (independentPass) {
      sprint.markPassed(question.id);
    } else {
      sprint.markAssisted(question.id);
    }
  } else if (result.blocked == 'assisted_attempt') {
    sprint.markAssisted(question.id);
  }
  return result;
}

// ---------------------------------------------------------------------------
// 4. Unified Local Math Check Helper
// ---------------------------------------------------------------------------

/// Offline zero-LLM mathematical equivalence check delegating cleanly to
/// [EduMathVerifier.checkEquivalence].
///
/// Returns `true` when verified equivalent, `false` when verified non-equivalent,
/// or `null` when unparseable/indeterminate (never falsely grades open prose).
bool? verifyEduAnswerLocally(String expected, String actual) =>
    EduMathVerifier.checkEquivalence(expected, actual).equivalent;

// ---------------------------------------------------------------------------
// Private utilities
// ---------------------------------------------------------------------------

String? _trimOrNull(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

String _clipSingleLine(String text, int maxChars) {
  final singleLine = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (singleLine.length <= maxChars) return singleLine;
  return '${singleLine.substring(0, maxChars).trimRight()}…';
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _setEquals<T>(Set<T> a, Set<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (final item in a) {
    if (!b.contains(item)) return false;
  }
  return true;
}
