// Compact single-lesson mastery tier selector pills (for material intake) and
// removable composer draft chip (for chat screen).

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../edu/edu_mastery_tier.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// Compact optional 3-tier pill row for [EduMaterialIntakeSheet].
///
/// Tapping the active pill again clears the selection back to `null`.
/// Hidden when [visible] is false (e.g. quick-reference or create-subject flows).
class EduMasteryTierSelector extends StatelessWidget {
  const EduMasteryTierSelector({
    super.key,
    required this.selected,
    required this.onChanged,
    this.visible = true,
  });

  final EduMasteryTier? selected;
  final ValueChanged<EduMasteryTier?> onChanged;
  final bool visible;

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF282520) : const Color(0xFFFFFDF8);
    final wellBg = isDark ? const Color(0xFF2F2B24) : const Color(0xFFF4EFE3);
    final hairline = isDark ? const Color(0xFF3E382F) : const Color(0xFFE5DCC8);
    final ink = isDark ? const Color(0xFFEEE8DC) : const Color(0xFF25221C);
    final mutedInk = isDark ? const Color(0xFFB3AB9C) : const Color(0xFF665E4F);

    return Column(
      key: const ValueKey('edu_mastery_tier_selector'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('本课节奏', style: AppType.eyebrow(color: mutedInk)),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
              decoration: ShapeDecoration(
                color: wellBg,
                shape: AppShape.outlined(hairline, radius: AppShape.sm),
              ),
              child: Text(
                '选填',
                style: theme.textTheme.labelSmall?.copyWith(color: mutedInk, fontSize: 10.5),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                selected == null ? '仅对试做/白板生效，可不选' : '${selected!.shortHint} · 再点取消',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: selected == null ? mutedInk : scheme.primary,
                  fontWeight: selected == null ? FontWeight.w400 : FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpace.sm),
        Wrap(
          spacing: AppSpace.sm,
          runSpacing: AppSpace.sm,
          children: [
            for (final tier in EduMasteryTier.values)
              _TierPill(
                key: ValueKey('edu_mastery_tier_${tier.name}'),
                tier: tier,
                selected: selected == tier,
                accent: scheme.primary,
                onAccent: scheme.onPrimary,
                cardBg: cardBg,
                hairline: hairline,
                ink: ink,
                onTap: () => onChanged(selected == tier ? null : tier),
              ),
          ],
        ),
      ],
    );
  }
}

class _TierPill extends StatelessWidget {
  const _TierPill({
    super.key,
    required this.tier,
    required this.selected,
    required this.accent,
    required this.onAccent,
    required this.cardBg,
    required this.hairline,
    required this.ink,
    required this.onTap,
  });

  final EduMasteryTier tier;
  final bool selected;
  final Color accent;
  final Color onAccent;
  final Color cardBg;
  final Color hairline;
  final Color ink;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: '${tier.label}，${tier.shortHint}',
      child: Material(
        color: selected ? accent : cardBg,
        shape: AppShape.outlined(selected ? accent : hairline, radius: AppShape.sm),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (selected) ...[
                  Icon(AppIcons.selected, size: 13, color: onAccent),
                  const SizedBox(width: 4),
                ],
                Text(
                  tier.label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: selected ? onAccent : ink,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Removable single-lesson mastery-tier pill displayed in the composer tray
/// before sending, matching [QuoteChip]'s concentric capsule geometry.
class EduMasteryTierDraftChip extends StatelessWidget {
  const EduMasteryTierDraftChip({
    super.key,
    required this.tier,
    required this.onRemove,
  });

  final EduMasteryTier tier;
  final VoidCallback onRemove;

  static const double _minHeight = 30.0;
  static const double _glyph = 15.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final style = theme.textTheme.labelMedium?.copyWith(
      color: colors.primary,
      fontWeight: FontWeight.w600,
      height: 1.25,
    );
    final line = MediaQuery.textScalerOf(context).scale(style?.fontSize ?? 12.5) * (style?.height ?? 1.25);
    final height = math.max(_minHeight, line + 12);

    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: '本课节奏：${tier.label}，${tier.shortHint}',
      child: DecoratedBox(
        key: const ValueKey('edu_composer_mastery_tier_chip'),
        decoration: ShapeDecoration(
          color: colors.primary.withValues(alpha: 0.10),
          shape: StadiumBorder(
            side: BorderSide(color: colors.primary.withValues(alpha: 0.28)),
          ),
        ),
        child: SizedBox(
          height: height,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: height,
                child: Center(
                  child: ExcludeSemantics(
                    child: Icon(AppIcons.school, size: _glyph, color: colors.primary),
                  ),
                ),
              ),
              Flexible(
                child: ExcludeSemantics(
                  child: Text(
                    '本课节奏：${tier.label} · ${tier.shortHint}',
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                ),
              ),
              Semantics(
                container: true,
                button: true,
                label: '取消本课节奏',
                child: GestureDetector(
                  key: const ValueKey('edu_composer_mastery_tier_clear'),
                  onTap: onRemove,
                  behavior: HitTestBehavior.opaque,
                  child: SizedBox.square(
                    dimension: height,
                    child: Center(
                      child: Icon(AppIcons.close, size: _glyph, color: colors.primary),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Removable composer mode chip activated by the Home Desk 「解题提示」 button.
/// Keeps the input box completely empty while attaching a model-only step-hint
/// note when the user actually sends their question.
class EduStepHintDraftChip extends StatelessWidget {
  const EduStepHintDraftChip({
    super.key,
    required this.onRemove,
  });

  final VoidCallback onRemove;

  static const double _minHeight = 30.0;
  static const double _glyph = 15.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final style = theme.textTheme.labelMedium?.copyWith(
      color: colors.primary,
      fontWeight: FontWeight.w600,
      height: 1.25,
    );
    final line = MediaQuery.textScalerOf(context).scale(style?.fontSize ?? 12.5) * (style?.height ?? 1.25);
    final height = math.max(_minHeight, line + 12);

    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: '解题提示模式：只给下一步提示',
      child: DecoratedBox(
        key: const ValueKey('edu_composer_step_hint_chip'),
        decoration: ShapeDecoration(
          color: colors.primary.withValues(alpha: 0.10),
          shape: StadiumBorder(
            side: BorderSide(color: colors.primary.withValues(alpha: 0.28)),
          ),
        ),
        child: SizedBox(
          height: height,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: height,
                child: Center(
                  child: ExcludeSemantics(
                    child: Icon(AppIcons.tip, size: _glyph, color: colors.primary),
                  ),
                ),
              ),
              Flexible(
                child: ExcludeSemantics(
                  child: Text(
                    '解题提示 · 只给下一步',
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                ),
              ),
              Semantics(
                container: true,
                button: true,
                label: '取消解题提示模式',
                child: GestureDetector(
                  key: const ValueKey('edu_composer_step_hint_clear'),
                  onTap: onRemove,
                  behavior: HitTestBehavior.opaque,
                  child: SizedBox.square(
                    dimension: height,
                    child: Center(
                      child: Icon(AppIcons.close, size: _glyph, color: colors.primary),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
