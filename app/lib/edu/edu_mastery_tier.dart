// Per-lesson optional mastery tier preference for DSH-EDU material intake and
// single-turn composer delivery.
//
// Strictly single-lesson and ephemeral (default `null`): never persisted per
// subject, never alters masked-answer unlocking, hint authorization, or study
// ledger recording, and never injected in quick-reference (`/edu-source`) mode.

import '../state/app_notes.dart';
import '../state/composer_quote.dart' show splitQuote;

/// Optional single-lesson explanation depth and exercise pacing preference.
enum EduMasteryTier {
  /// First encounter with the topic: build intuition and prerequisites first.
  zeroBase(
    label: '零基础',
    shortHint: '从直觉讲起',
  ),

  /// Understands core concepts: jump into representative examples and practice.
  partial(
    label: '懂概念',
    shortHint: '练例题上手',
  ),

  /// Exam sprint: compress basics and target pitfalls and high-difficulty items.
  sprint(
    label: '考前速通',
    shortHint: '直推易错与压轴',
  );

  const EduMasteryTier({
    required this.label,
    required this.shortHint,
  });

  /// Compact pill label displayed in intake and composer UI.
  final String label;

  /// Short pacing description shown beside [label].
  final String shortHint;
}

final RegExp _kQuickReferencePromptRe = RegExp(r'^(?:/edu-source(?:\s|$)|【原页速查】)');

/// Returns true when [text] targets quick-reference original-page lookup, where
/// lesson mastery-tier pacing notes must never be injected.
bool isEduQuickReferencePrompt(String text) => _kQuickReferencePromptRe.hasMatch(splitQuote(text).body.trimLeft());

const String _kMasteryTierGuardrail =
    '规则约束：以上仅调整讲解深度、例题起点与练习梯度，'
    '严禁直接剧透或给出参考答案，绝不改变遮答案独立试做、提示授权与学习账本记录规则。';

/// Builds a concise Chinese single-lesson pacing instruction for [tier].
///
/// Explicitly constrains the model to adjust only explanation depth, starting
/// point, and exercise gradient without spoiling answers or bypassing
/// independent attempt / hint-gating / study-ledger rules.
String buildEduMasteryTierNote(EduMasteryTier tier) {
  final pacing = switch (tier) {
    EduMasteryTier.zeroBase =>
      '本课节奏偏好：零基础（从直觉讲起）。请先用通俗直觉与直观类比铺垫前置概念，'
      '再循序引入符号定义与基础例题，练习梯度从最基础单步拆解起步。',
    EduMasteryTier.partial =>
      '本课节奏偏好：懂概念（练例题上手）。可精简基础定义铺垫，'
      '直接从典型例题、关键变形与常见卡点切入，练习梯度以中等综合题为主。',
    EduMasteryTier.sprint =>
      '本课节奏偏好：考前速通（直推易错与压轴）。跳过基础定义复述，'
      '直接聚焦高频考点、易错陷阱、核心解题思路与压轴综合题梯度。',
  };
  return '$pacing\n$_kMasteryTierGuardrail';
}

const String eduStepHintOnlyNote =
    '本轮作答模式：解题提示。请只给出下一步关键切入提示，不要直接给出完整解答与最终答案，引导我先独立思考。';

/// Composes the final outgoing prompt with optional model-only `<dsh-note>`
/// instructions for whiteboard teaching, single-lesson mastery tier, and
/// step-hint-only mode.
///
/// Keeps all notes inside a single trailing `<dsh-note>` so [withoutAppNotes]
/// and [withAppNotesOf] leave user-visible bubbles and titles clean across
/// text, photo, PDF, and skill-badge sends.
String composeEduOutgoingMessage(
  String text, {
  String? boardTeachingNote,
  EduMasteryTier? masteryTier,
  bool stepHintOnly = false,
}) {
  final hasBoardNote = boardTeachingNote != null && boardTeachingNote.isNotEmpty;
  final quickRef = isEduQuickReferencePrompt(text);
  final effectiveTier = masteryTier != null && !quickRef ? masteryTier : null;
  final effectiveHint = stepHintOnly && !quickRef;
  if (!hasBoardNote && effectiveTier == null && !effectiveHint) return text;
  if (hasBoardNote && effectiveTier == null && !effectiveHint) {
    return '$text\n${appNote(boardTeachingNote)}';
  }
  final parts = <String>[
    if (hasBoardNote) boardTeachingNote.trimRight(),
    if (effectiveHint) eduStepHintOnlyNote,
    if (effectiveTier != null) buildEduMasteryTierNote(effectiveTier),
  ];
  return '$text\n${appNote(parts.join('\n'))}';
}

/// Returns true when [text] embeds [eduStepHintOnlyNote] inside `<dsh-note>`.
bool hasEduStepHintOnlyNote(String text) {
  if (!text.contains('<dsh-note>')) return false;
  for (final match in _kAppNoteBlockRe.allMatches(text)) {
    final content = match.group(1) ?? '';
    if (content.contains(eduStepHintOnlyNote)) return true;
  }
  return false;
}

final RegExp _kAppNoteBlockRe = RegExp(r'<dsh-note>([\s\S]*?)</dsh-note>');
final RegExp _kAppNoteBlockWithNewlinesRe = RegExp(r'(\n?)<dsh-note>([\s\S]*?)</dsh-note>(\n?)');

/// Extracts the single-lesson [EduMasteryTier] embedded inside `<dsh-note>` of
/// a previously sent prompt [text], or `null` if none is present.
EduMasteryTier? extractEduMasteryTierFromPrompt(String text) {
  if (!text.contains('<dsh-note>')) return null;
  for (final match in _kAppNoteBlockRe.allMatches(text)) {
    final content = match.group(1) ?? '';
    for (final tier in EduMasteryTier.values) {
      if (content.contains(buildEduMasteryTierNote(tier))) return tier;
    }
  }
  return null;
}

/// Removes any embedded single-lesson mastery-tier instructions from
/// `<dsh-note>` blocks in [text], dropping a `<dsh-note>` block completely
/// when nothing else remains inside it.
String stripEduMasteryTierNotes(String text) {
  if (!text.contains('<dsh-note>')) return text;
  return text.replaceAllMapped(_kAppNoteBlockWithNewlinesRe, (match) {
    final beforeNl = match.group(1) ?? '';
    final rawContent = match.group(2) ?? '';
    final afterNl = match.group(3) ?? '';
    var cleaned = rawContent;
    var changed = false;
    for (final tier in EduMasteryTier.values) {
      final note = buildEduMasteryTierNote(tier);
      if (cleaned.contains(note)) {
        cleaned = cleaned.replaceAll(note, '');
        changed = true;
      }
    }
    if (!changed) return match.group(0)!;
    cleaned = cleaned.trim();
    if (cleaned.isEmpty) {
      if (beforeNl.isNotEmpty && afterNl.isNotEmpty) return '\n';
      return '';
    }
    return '$beforeNl${appNote(cleaned)}$afterNl';
  });
}

/// Removes [eduStepHintOnlyNote] from `<dsh-note>` blocks in [text], dropping a
/// `<dsh-note>` block completely when nothing else remains inside it.
String stripEduStepHintOnlyNotes(String text) {
  if (!text.contains('<dsh-note>')) return text;
  return text.replaceAllMapped(_kAppNoteBlockWithNewlinesRe, (match) {
    final beforeNl = match.group(1) ?? '';
    final rawContent = match.group(2) ?? '';
    final afterNl = match.group(3) ?? '';
    if (!rawContent.contains(eduStepHintOnlyNote)) return match.group(0)!;
    final cleaned = rawContent.replaceAll(eduStepHintOnlyNote, '').trim();
    if (cleaned.isEmpty) {
      if (beforeNl.isNotEmpty && afterNl.isNotEmpty) return '\n';
      return '';
    }
    return '$beforeNl${appNote(cleaned)}$afterNl';
  });
}

/// A quoted skill belongs to the old message, not this lesson. After removing
/// the last attachment, only an explicit lesson skill retains the pacing choice.
bool keepsEduMasteryTier(String text, {required bool hasAttachments}) {
  final body = splitQuote(text).body.trimLeft();
  if (_kQuickReferencePromptRe.hasMatch(body)) return false;
  if (hasAttachments) return true;
  final words = body.split(RegExp(r'\s+'));
  return words.contains('/edu-practice') || words.contains('/edu-board');
}

/// Keep unrelated app notes when an edit leaves the original lesson.
String withEduAppNotesOf(String original, String edited, {bool hasAttachments = false}) {
  var combined = withAppNotesOf(original, edited);
  if (isEduQuickReferencePrompt(edited)) {
    combined = stripEduStepHintOnlyNotes(combined);
  }
  if (keepsEduMasteryTier(edited, hasAttachments: hasAttachments)) return combined;
  return stripEduMasteryTierNotes(combined);
}
