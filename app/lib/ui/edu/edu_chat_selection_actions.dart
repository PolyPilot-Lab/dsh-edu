// Pure-Dart draft assembly for EDU AI-reply text-selection quick actions
// (「追问此处」 / 「白板精讲」). Kept separate from chat_screen.dart and
// message_selection.dart to keep selection chrome decoupled from EDU workflow
// logic.

import 'package:flutter/services.dart' show TextEditingValue, TextSelection;

import '../../state/composer_quote.dart' show normalizeQuote;
import '../../ui_config/ui_skill.dart' show eduBoardSkillName;

/// Gentle default follow-up prompt used when the composer is empty.
const String kEduAskSelectionPrompt = '关于这一处，能再讲细一点吗？';

/// Resulting composer update for an EDU AI-reply selection action.
final class EduSelectionDraftPlan {
  const EduSelectionDraftPlan({
    required this.quote,
    required this.draftValue,
    this.skillName,
  });

  /// Normalized quote passage for `composerQuoteProvider`.
  final String quote;

  /// Composer text/selection value (never overwrites non-empty user text).
  final TextEditingValue draftValue;

  /// Managed skill to register with the composer (e.g. `edu-board`), if any.
  final String? skillName;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduSelectionDraftPlan &&
          other.quote == quote &&
          other.draftValue == draftValue &&
          other.skillName == skillName;

  @override
  int get hashCode => Object.hash(quote, draftValue, skillName);
}

final RegExp _kLeadingSpace = RegExp(r'^\s');
final RegExp _kEduBoardSkillToken = RegExp(r'(?<!\S)/edu-board(?=\s|$)');

/// Builds the composer plan for 「追问此处」:
/// - Normalizes and clips [selected] with the existing quote rules; returns
///   `null` if blank.
/// - Preserves [currentDraft] verbatim when it already contains non-whitespace
///   text; only prefills [kEduAskSelectionPrompt] when the draft is empty.
EduSelectionDraftPlan? planEduAskSelection({
  required String selected,
  required TextEditingValue currentDraft,
}) {
  final quote = normalizeQuote(selected);
  if (quote.isEmpty) return null;
  final draftValue = currentDraft.text.trim().isEmpty
      ? const TextEditingValue(
          text: kEduAskSelectionPrompt,
          selection: TextSelection.collapsed(offset: kEduAskSelectionPrompt.length),
        )
      : currentDraft;
  return EduSelectionDraftPlan(quote: quote, draftValue: draftValue);
}

/// Builds the composer plan for 「白板精讲」:
/// - Normalizes and clips [selected] with the existing quote rules; returns
///   `null` if blank.
/// - Attaches the `/edu-board` skill token without overwriting existing draft
///   text or duplicating an existing `/edu-board` token.
EduSelectionDraftPlan? planEduBoardSelection({
  required String selected,
  required TextEditingValue currentDraft,
}) {
  final quote = normalizeQuote(selected);
  if (quote.isEmpty) return null;

  const token = '/$eduBoardSkillName';
  final text = currentDraft.text;
  final TextEditingValue draftValue;
  if (text.trim().isEmpty) {
    draftValue = const TextEditingValue(
      text: '$token ',
      selection: TextSelection.collapsed(offset: token.length + 1),
    );
  } else if (_kEduBoardSkillToken.hasMatch(text)) {
    draftValue = currentDraft;
  } else {
    final nextText = _kLeadingSpace.hasMatch(text) ? '$token$text' : '$token $text';
    final shift = nextText.length - text.length;
    final nextSelection = currentDraft.selection.isValid
        ? TextSelection(
            baseOffset: (currentDraft.selection.baseOffset + shift).clamp(0, nextText.length),
            extentOffset: (currentDraft.selection.extentOffset + shift).clamp(0, nextText.length),
          )
        : TextSelection.collapsed(offset: nextText.length);
    draftValue = TextEditingValue(text: nextText, selection: nextSelection);
  }

  return EduSelectionDraftPlan(
    quote: quote,
    draftValue: draftValue,
    skillName: eduBoardSkillName,
  );
}
