// The inline reference chip (after DSH's `ReferenceChip`: file / folder /
// conversation icon + label), shared by the composer and the sent bubble, and
// the bubble's text with chips in it.

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../theme/app_icons.dart';
import '../secret_mask.dart';
import 'mention_syntax.dart';

/// 行内引用签:图标 + 名字,很淡的中性底,和一行文字同高。
///
/// ```
/// 看看 ( ▤ main.dart ) 为什么报错
/// ```
///
/// 图标是主色的小线性图标,名字是正文色;太长的名字截断。
class MentionChip extends StatelessWidget {
  const MentionChip({super.key, required this.kind, required this.label, this.style});

  final MentionKind kind;
  final String label;

  /// The surrounding text's style; the chip sizes itself to one line of it.
  final TextStyle? style;

  static const maxWidth = 200.0;

  /// The rest of a reference's characters in the composer: drawn with no
  /// width, so the chip stands in for all of them.
  static const hiddenStyle = TextStyle(
    color: Color(0x00000000),
    fontSize: 0.01,
    letterSpacing: 0,
    wordSpacing: 0,
    decoration: TextDecoration.none,
  );

  /// Dictated text that is not final yet: secondary ink, a step lighter
  /// than the text and darker than the hint.
  static TextStyle provisionalStyle(BuildContext context, TextStyle? base) =>
      TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant);

  static IconData iconFor(MentionKind kind, {String? label}) => switch (kind) {
    MentionKind.file => AppIcons.document,
    MentionKind.folder => AppIcons.folder,
    MentionKind.session => AppIcons.chat,
    MentionKind.skill => _skillIconFor(label),
  };

  static IconData _skillIconFor(String? label) => switch (label) {
    'edu-practice' => AppIcons.lock,
    'edu-board' => AppIcons.write,
    'edu-source' => AppIcons.document,
    'edu-finals' => AppIcons.commandTimeout,
    'dsh-edu' => AppIcons.school,
    'dsh-go-visual' => AppIcons.theme,
    'dsh-go-ui' => AppIcons.configure,
    'dsh-go-plugin' => AppIcons.plugin,
    'dsh-go-guide' => AppIcons.skill,
    'dsh-go-support' => AppIcons.diagnostics,
    'companion-adapt' => AppIcons.companionRoom,
    'pet-theme' => AppIcons.pet,
    'swarm' => AppIcons.hive,
    _ => AppIcons.skill,
  };

  /// Accent color for a concrete skill icon, shared by [MentionChip] and
  /// [SlashPalette] so the palette row and the inserted inline badge match.
  static Color skillIconColorFor(
    String label, {
    required bool dark,
    required ColorScheme colors,
  }) => _skillColorsFor(label, dark: dark, colors: colors).icon;

  static ({Color icon, Color label}) _skillColorsFor(
    String label, {
    required bool dark,
    required ColorScheme colors,
  }) {
    final defaultLabel = dark
        ? Color.lerp(colors.primary, const Color(0xFF6FAEE6), 0.55) ?? colors.primary
        : Color.lerp(colors.primary, const Color(0xFF1E4F8A), 0.40) ?? colors.primary;
    return switch (label) {
      'edu-practice' => (
        icon: dark ? const Color(0xFF58D1A3) : const Color(0xFF156E4F),
        label: dark ? const Color(0xFF74D6B4) : const Color(0xFF156E4F),
      ),
      'edu-board' => (
        icon: dark ? const Color(0xFFF0B454) : const Color(0xFFA85E08),
        label: defaultLabel,
      ),
      'edu-source' => (
        icon: dark ? const Color(0xFFA9A4F8) : const Color(0xFF4342AC),
        label: dark ? const Color(0xFFA5B4FC) : const Color(0xFF3F40A6),
      ),
      'edu-finals' => (
        icon: dark ? const Color(0xFFF39C74) : const Color(0xFFB5471B),
        label: dark ? const Color(0xFFF6B08E) : const Color(0xFF9F3B14),
      ),
      'dsh-edu' => (
        icon: dark ? const Color(0xFFE8B45A) : defaultLabel,
        label: defaultLabel,
      ),
      'dsh-go-visual' => (
        icon: dark ? const Color(0xFFE08CF5) : const Color(0xFF7A3EB1),
        label: defaultLabel,
      ),
      'dsh-go-ui' => (
        icon: dark ? const Color(0xFF5CCCE0) : const Color(0xFF14728A),
        label: defaultLabel,
      ),
      'dsh-go-plugin' => (
        icon: dark ? const Color(0xFF8EA8FF) : const Color(0xFF3D55B8),
        label: defaultLabel,
      ),
      'dsh-go-guide' => (
        icon: dark ? const Color(0xFFE8B45A) : const Color(0xFF9B6116),
        label: defaultLabel,
      ),
      'dsh-go-support' => (
        icon: dark ? const Color(0xFF63D2B6) : const Color(0xFF177867),
        label: defaultLabel,
      ),
      'companion-adapt' => (
        icon: dark ? const Color(0xFFF28FA8) : const Color(0xFFB03F62),
        label: defaultLabel,
      ),
      'pet-theme' => (
        icon: dark ? const Color(0xFFF4A96B) : const Color(0xFFB55C1A),
        label: defaultLabel,
      ),
      'swarm' => (
        icon: dark ? const Color(0xFFF0BE4F) : const Color(0xFF9E690C),
        label: defaultLabel,
      ),
      _ => (icon: defaultLabel, label: defaultLabel),
    };
  }

  static String semanticKind(MentionKind kind) => switch (kind) {
    MentionKind.file => appL10n.chatFile,
    MentionKind.folder => appL10n.chatFolder,
    MentionKind.session => appL10n.chatChat,
    MentionKind.skill => appL10n.featuresSkills,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final base = style ?? DefaultTextStyle.of(context).style;
    final size = base.fontSize ?? 16;
    final dark = theme.brightness == Brightness.dark;

    if (kind == MentionKind.skill) {
      // Inline skill badge (`[icon] edu-practice `) matching compact slash-skill style:
      // per-skill accent icon + tinted semibold label with no bulky pill box.
      final onAccentSurface = !dark && (base.color?.computeLuminance() ?? 0) > 0.7;
      final palette = _skillColorsFor(label, dark: dark, colors: colors);
      final skillColor = onAccentSurface ? base.color! : palette.label;
      final iconColor = onAccentSurface ? base.color! : palette.icon;
      final skillStyle = base.copyWith(
        fontSize: size * 0.97,
        height: 1.15,
        letterSpacing: -0.15,
        fontWeight: FontWeight.w600,
        color: skillColor,
        decoration: TextDecoration.none,
      );
      return Semantics(
        label: l10n.chatMentionSemantics(semanticKind(kind), label),
        excludeSemantics: true,
        child: Container(
          constraints: const BoxConstraints(maxWidth: maxWidth),
          padding: const EdgeInsets.only(right: 1),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Icon(
                iconFor(kind, label: label),
                size: MediaQuery.textScalerOf(context).scale(size * 1.02),
                color: iconColor,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: skillStyle),
              ),
            ],
          ),
        ),
      );
    }

    final labelStyle = base.copyWith(
      fontSize: size * 0.875,
      height: 1.25,
      fontWeight: FontWeight.w500,
      color: colors.onSurface,
      decoration: TextDecoration.none,
    );
    return Semantics(
      label: l10n.chatMentionSemantics(semanticKind(kind), label),
      excludeSemantics: true,
      child: Container(
        constraints: const BoxConstraints(maxWidth: maxWidth),
        margin: const EdgeInsets.symmetric(horizontal: 1),
        padding: const EdgeInsets.fromLTRB(5, 1, 7, 1),
        decoration: ShapeDecoration(
          color: dark ? Colors.white.withValues(alpha: 0.09) : colors.onSurface.withValues(alpha: 0.06),
          shape: const StadiumBorder(),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(iconFor(kind, label: label), size: MediaQuery.textScalerOf(context).scale(size * 0.8125), color: colors.primary),
            const SizedBox(width: 3),
            Flexible(
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false, style: labelStyle),
            ),
          ],
        ),
      ),
    );
  }
}

/// Only the active catalog applies to sent bubbles. A skill explicitly
/// handed to an unsent draft must not change older messages.
class SkillBadgeScope extends InheritedWidget {
  const SkillBadgeScope({super.key, required this.labels, required super.child});

  final Set<String> labels;

  @override
  bool updateShouldNotify(SkillBadgeScope oldWidget) => !setEquals(labels, oldWidget.labels);
}

/// 已发送消息的文字:引用画成 [MentionChip],其余照常。
///
/// 含凭据的消息整段交给 [SecretText](遮挡优先,不画签)。
class ReferenceText extends StatelessWidget {
  const ReferenceText(this.text, {super.key, required this.style, this.interactive = false});

  final String text;
  final TextStyle style;

  /// Passed through to [SecretText] (the eye on masked values).
  final bool interactive;

  @override
  Widget build(BuildContext context) {
    final skills = context.dependOnInheritedWidgetOfExactType<SkillBadgeScope>()?.labels;
    final tokens = parseMessageMentions(text, labels: MentionLabels.all, skillLabels: skills);
    if (tokens.isEmpty || findSecrets(text).isNotEmpty) {
      return SecretText(text, style: style, interactive: interactive);
    }
    // A canonical mention in an optimistic bubble: remember its label, the
    // echoed message carries it as plain `@label`.
    for (final t in tokens) {
      if (t.kind == MentionKind.session) MentionLabels.add(t.label);
    }
    final children = <InlineSpan>[];
    var at = 0;
    for (final t in tokens) {
      if (t.start > at) {
        children.add(TextSpan(text: text.substring(at, t.start)));
      }
      children.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: MentionChip(kind: t.kind, label: t.label, style: style),
        ),
      );
      at = t.end;
    }
    if (at < text.length) children.add(TextSpan(text: text.substring(at)));
    return Text.rich(TextSpan(children: children), style: style);
  }
}
