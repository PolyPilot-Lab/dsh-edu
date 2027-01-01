// Academic Studio STEM Formula Keyboard Bar for DSH-EDU.
//
// Reusable zero-friction formula toolbar for tablets and phones:
// - Categorized pill tabs (`常用` / `代数` / `微积分` / `逻辑与希腊`)
// - Smart template insertion (`(|)/()`, `\frac{|}{}`, `sqrt(|)`, `^(|)`, `_{|}`)
//   that wraps active text selections or places the cursor inside the template
// - Live symbol preview chip, 44dp touch targets, haptic feedback, and
//   built-in backspace / clear helpers.

import 'package:flutter/material.dart';

import '../../feel/feel.dart';
import '../common/pressable.dart';
import '../theme/app_icons.dart';
import '../theme/shapes.dart';
import '../theme/typography.dart';

/// Category tabs for [EduMathKeyboardBar].
enum EduMathKeyCategory {
  common('常用'),
  algebra('代数'),
  calculus('微积分'),
  logicGreek('逻辑与希腊');

  const EduMathKeyCategory(this.label);

  /// Localized Chinese tab pill label.
  final String label;
}

/// Specification for a single STEM key in [EduMathKeyboardBar].
@immutable
final class EduMathKeySpec {
  const EduMathKeySpec({
    required this.id,
    required this.label,
    required this.template,
    required this.category,
    required this.preview,
    this.description,
    this.cursorOffset,
    this.wrapPrefix,
    this.wrapSuffix,
    this.wrapCursorOffsetFromSelectionEnd,
  });

  /// Stable identifier used for widget keys and telemetry.
  final String id;

  /// Short glyph or token displayed on the key cap.
  final String label;

  /// Text inserted when no selection is active.
  final String template;

  /// Category tab this key belongs to.
  final EduMathKeyCategory category;

  /// Visual preview with `|` marking where the cursor lands (e.g. `sqrt(|)`).
  final String preview;

  /// Concise Chinese description shown in the live preview strip.
  final String? description;

  /// Cursor offset relative to insertion point when inserting [template] with
  /// a collapsed cursor. Defaults to `template.length`.
  final int? cursorOffset;

  /// Prefix placed before selected text when wrapping a non-empty selection.
  final String? wrapPrefix;

  /// Suffix placed after selected text when wrapping a non-empty selection.
  final String? wrapSuffix;

  /// Cursor offset relative to the end of the wrapped selection (e.g. `3` for
  /// `wrapSuffix: ')/()'` places the cursor inside the denominator `()/(\|)`).
  /// When `null`, places cursor at the end of `wrapSuffix`.
  final int? wrapCursorOffsetFromSelectionEnd;

  /// Inserts this key's template into [controller], either wrapping the active
  /// selection or placing the cursor inside the inserted template.
  void insertInto(TextEditingController controller) {
    final value = controller.value;
    final text = value.text;
    final selection = value.selection;

    final int start;
    final int end;
    if (!selection.isValid || selection.start < 0 || selection.end < 0) {
      start = text.length;
      end = text.length;
    } else {
      start = selection.start.clamp(0, text.length);
      end = selection.end.clamp(start, text.length);
    }

    final selected = text.substring(start, end);
    final before = text.substring(0, start);
    final after = text.substring(end);

    if (selected.isNotEmpty && (wrapPrefix != null || wrapSuffix != null)) {
      final prefix = wrapPrefix ?? '';
      final suffix = wrapSuffix ?? '';
      final replacement = '$prefix$selected$suffix';
      final relOffset = wrapCursorOffsetFromSelectionEnd ?? suffix.length;
      final newCursor = (start + prefix.length + selected.length + relOffset).clamp(
        0,
        before.length + replacement.length,
      );
      controller.value = TextEditingValue(
        text: '$before$replacement$after',
        selection: TextSelection.collapsed(offset: newCursor),
      );
      return;
    }

    final offset = (cursorOffset ?? template.length).clamp(0, template.length);
    final newCursor = start + offset;
    controller.value = TextEditingValue(
      text: '$before$template$after',
      selection: TextSelection.collapsed(offset: newCursor),
    );
  }

  /// Deletes the active selection or the character immediately preceding the
  /// cursor in [controller] (preserving UTF-16 surrogate pairs).
  static void backspaceIn(TextEditingController controller) {
    final value = controller.value;
    final text = value.text;
    if (text.isEmpty) return;

    final selection = value.selection;
    final int start;
    final int end;
    if (!selection.isValid || selection.start < 0 || selection.end < 0) {
      start = text.length;
      end = text.length;
    } else {
      start = selection.start.clamp(0, text.length);
      end = selection.end.clamp(start, text.length);
    }

    if (end > start) {
      controller.value = TextEditingValue(
        text: text.substring(0, start) + text.substring(end),
        selection: TextSelection.collapsed(offset: start),
      );
      return;
    }

    if (start == 0) return;
    var deleteStart = start - 1;
    // Keep UTF-16 surrogate pairs intact.
    final code = text.codeUnitAt(deleteStart);
    if (code >= 0xDC00 && code <= 0xDFFF && deleteStart > 0) {
      final high = text.codeUnitAt(deleteStart - 1);
      if (high >= 0xD800 && high <= 0xDBFF) {
        deleteStart -= 1;
      }
    }
    controller.value = TextEditingValue(
      text: text.substring(0, deleteStart) + text.substring(start),
      selection: TextSelection.collapsed(offset: deleteStart),
    );
  }

  /// Clears all text in [controller] and resets the cursor to offset `0`.
  static void clearIn(TextEditingController controller) {
    controller.value = const TextEditingValue(text: '', selection: TextSelection.collapsed(offset: 0));
  }

  /// Default curated Academic Studio STEM key catalog.
  static const List<EduMathKeySpec> defaultKeys = <EduMathKeySpec>[
    // ── 常用 ─────────────────────────────────────────────────
    EduMathKeySpec(
      id: 'frac',
      label: 'a/b',
      template: '()/()',
      cursorOffset: 1,
      wrapPrefix: '(',
      wrapSuffix: ')/()',
      wrapCursorOffsetFromSelectionEnd: 3,
      category: EduMathKeyCategory.common,
      preview: '(|)/()',
      description: '分数',
    ),
    EduMathKeySpec(
      id: 'sqrt',
      label: '√',
      template: 'sqrt()',
      cursorOffset: 5,
      wrapPrefix: 'sqrt(',
      wrapSuffix: ')',
      category: EduMathKeyCategory.common,
      preview: 'sqrt(|)',
      description: '根号',
    ),
    EduMathKeySpec(
      id: 'pow',
      label: 'xⁿ',
      template: '^()',
      cursorOffset: 2,
      wrapPrefix: '^(',
      wrapSuffix: ')',
      category: EduMathKeyCategory.common,
      preview: '^(|)',
      description: '幂次',
    ),
    EduMathKeySpec(
      id: 'sq',
      label: 'x²',
      template: '^2',
      category: EduMathKeyCategory.common,
      preview: '^2|',
      description: '平方',
    ),
    EduMathKeySpec(
      id: 'sub',
      label: 'xₙ',
      template: '_{}',
      cursorOffset: 2,
      wrapPrefix: '_{',
      wrapSuffix: '}',
      category: EduMathKeyCategory.common,
      preview: '_{|}',
      description: '下标',
    ),
    EduMathKeySpec(
      id: 'parens',
      label: '( )',
      template: '()',
      cursorOffset: 1,
      wrapPrefix: '(',
      wrapSuffix: ')',
      category: EduMathKeyCategory.common,
      preview: '(|)',
      description: '括号',
    ),
    EduMathKeySpec(
      id: 'eq',
      label: '=',
      template: ' = ',
      category: EduMathKeyCategory.common,
      preview: ' = |',
      description: '等号',
    ),
    EduMathKeySpec(
      id: 'pm',
      label: '±',
      template: '±',
      category: EduMathKeyCategory.common,
      preview: '±|',
      description: '正负号',
    ),
    EduMathKeySpec(
      id: 'pi',
      label: 'π',
      template: 'π',
      category: EduMathKeyCategory.common,
      preview: 'π|',
      description: '圆周率',
    ),
    EduMathKeySpec(
      id: 'abs',
      label: '|x|',
      template: '||',
      cursorOffset: 1,
      wrapPrefix: '|',
      wrapSuffix: '|',
      category: EduMathKeyCategory.common,
      preview: '|□|',
      description: '绝对值',
    ),

    // ── 代数 ─────────────────────────────────────────────────
    EduMathKeySpec(
      id: 'latex_frac',
      label: r'\frac',
      template: r'\frac{}{}',
      cursorOffset: 6,
      wrapPrefix: r'\frac{',
      wrapSuffix: '}{}',
      wrapCursorOffsetFromSelectionEnd: 2,
      category: EduMathKeyCategory.algebra,
      preview: r'\frac{|}{}',
      description: 'LaTeX 分数',
    ),
    EduMathKeySpec(
      id: 'nth_root',
      label: 'ⁿ√',
      template: r'\sqrt[]{}',
      cursorOffset: 6,
      wrapPrefix: r'\sqrt[3]{',
      wrapSuffix: '}',
      category: EduMathKeyCategory.algebra,
      preview: r'\sqrt[|]{}',
      description: 'n 次方根',
    ),
    EduMathKeySpec(
      id: 'sin',
      label: 'sin',
      template: 'sin()',
      cursorOffset: 4,
      wrapPrefix: 'sin(',
      wrapSuffix: ')',
      category: EduMathKeyCategory.algebra,
      preview: 'sin(|)',
      description: '正弦',
    ),
    EduMathKeySpec(
      id: 'cos',
      label: 'cos',
      template: 'cos()',
      cursorOffset: 4,
      wrapPrefix: 'cos(',
      wrapSuffix: ')',
      category: EduMathKeyCategory.algebra,
      preview: 'cos(|)',
      description: '余弦',
    ),
    EduMathKeySpec(
      id: 'tan',
      label: 'tan',
      template: 'tan()',
      cursorOffset: 4,
      wrapPrefix: 'tan(',
      wrapSuffix: ')',
      category: EduMathKeyCategory.algebra,
      preview: 'tan(|)',
      description: '正切',
    ),
    EduMathKeySpec(
      id: 'ln',
      label: 'ln',
      template: 'ln()',
      cursorOffset: 3,
      wrapPrefix: 'ln(',
      wrapSuffix: ')',
      category: EduMathKeyCategory.algebra,
      preview: 'ln(|)',
      description: '自然对数',
    ),
    EduMathKeySpec(
      id: 'log',
      label: 'log',
      template: 'log()',
      cursorOffset: 4,
      wrapPrefix: 'log(',
      wrapSuffix: ')',
      category: EduMathKeyCategory.algebra,
      preview: 'log(|)',
      description: '对数',
    ),
    EduMathKeySpec(
      id: 'exp',
      label: 'eˣ',
      template: 'exp()',
      cursorOffset: 4,
      wrapPrefix: 'exp(',
      wrapSuffix: ')',
      category: EduMathKeyCategory.algebra,
      preview: 'exp(|)',
      description: '自然指数',
    ),

    // ── 微积分 ───────────────────────────────────────────────
    EduMathKeySpec(
      id: 'integral',
      label: '∫',
      template: '∫()',
      cursorOffset: 2,
      wrapPrefix: '∫(',
      wrapSuffix: ')',
      category: EduMathKeyCategory.calculus,
      preview: '∫(|)',
      description: '积分',
    ),
    EduMathKeySpec(
      id: 'sum',
      label: '∑',
      template: '∑()',
      cursorOffset: 2,
      wrapPrefix: '∑(',
      wrapSuffix: ')',
      category: EduMathKeyCategory.calculus,
      preview: '∑(|)',
      description: '求和',
    ),
    EduMathKeySpec(
      id: 'lim',
      label: 'lim',
      template: 'lim()',
      cursorOffset: 4,
      wrapPrefix: 'lim(',
      wrapSuffix: ')',
      category: EduMathKeyCategory.calculus,
      preview: 'lim(|)',
      description: '极限',
    ),
    EduMathKeySpec(
      id: 'infty',
      label: '∞',
      template: '∞',
      category: EduMathKeyCategory.calculus,
      preview: '∞|',
      description: '无穷大',
    ),
    EduMathKeySpec(
      id: 'ddx',
      label: 'd/dx',
      template: 'd/dx()',
      cursorOffset: 5,
      wrapPrefix: 'd/dx(',
      wrapSuffix: ')',
      category: EduMathKeyCategory.calculus,
      preview: 'd/dx(|)',
      description: '导数算子',
    ),
    EduMathKeySpec(
      id: 'partial',
      label: '∂',
      template: '∂',
      category: EduMathKeyCategory.calculus,
      preview: '∂|',
      description: '偏导符号',
    ),
    EduMathKeySpec(
      id: 'arrow_calc',
      label: '→',
      template: ' → ',
      category: EduMathKeyCategory.calculus,
      preview: ' → |',
      description: '趋近于 / 推出',
    ),

    // ── 逻辑与希腊 ───────────────────────────────────────────
    EduMathKeySpec(
      id: 'le',
      label: '≤',
      template: ' ≤ ',
      category: EduMathKeyCategory.logicGreek,
      preview: ' ≤ |',
      description: '小于等于',
    ),
    EduMathKeySpec(
      id: 'ge',
      label: '≥',
      template: ' ≥ ',
      category: EduMathKeyCategory.logicGreek,
      preview: ' ≥ |',
      description: '大于等于',
    ),
    EduMathKeySpec(
      id: 'neq',
      label: '≠',
      template: ' ≠ ',
      category: EduMathKeyCategory.logicGreek,
      preview: ' ≠ |',
      description: '不等于',
    ),
    EduMathKeySpec(
      id: 'arrow',
      label: '→',
      template: ' → ',
      category: EduMathKeyCategory.logicGreek,
      preview: ' → |',
      description: '推出',
    ),
    EduMathKeySpec(
      id: 'iff',
      label: '⟺',
      template: ' ⟺ ',
      category: EduMathKeyCategory.logicGreek,
      preview: ' ⟺ |',
      description: '等价于',
    ),
    EduMathKeySpec(
      id: 'theta',
      label: 'θ',
      template: 'θ',
      category: EduMathKeyCategory.logicGreek,
      preview: 'θ|',
      description: '希腊字母 theta',
    ),
    EduMathKeySpec(
      id: 'pi_greek',
      label: 'π',
      template: 'π',
      category: EduMathKeyCategory.logicGreek,
      preview: 'π|',
      description: '圆周率 π',
    ),
    EduMathKeySpec(
      id: 'alpha',
      label: 'α',
      template: 'α',
      category: EduMathKeyCategory.logicGreek,
      preview: 'α|',
      description: '希腊字母 alpha',
    ),
    EduMathKeySpec(
      id: 'beta',
      label: 'β',
      template: 'β',
      category: EduMathKeyCategory.logicGreek,
      preview: 'β|',
      description: '希腊字母 beta',
    ),
    EduMathKeySpec(
      id: 'delta',
      label: 'Δ',
      template: 'Δ',
      category: EduMathKeyCategory.logicGreek,
      preview: 'Δ|',
      description: '增量 / 判别式',
    ),
    EduMathKeySpec(
      id: 'lambda',
      label: 'λ',
      template: 'λ',
      category: EduMathKeyCategory.logicGreek,
      preview: 'λ|',
      description: '希腊字母 lambda',
    ),
  ];

  /// Returns keys filtered by [category] from [source].
  static List<EduMathKeySpec> forCategory(EduMathKeyCategory category, [List<EduMathKeySpec> source = defaultKeys]) =>
      source.where((k) => k.category == category).toList(growable: false);
}

/// Reusable Academic Studio STEM formula keyboard bar.
///
/// Can be bound directly to a [TextEditingController] (automatically inserting
/// templates, handling backspace, and clearing text) or driven via [onInsertKey].
class EduMathKeyboardBar extends StatefulWidget {
  const EduMathKeyboardBar({
    super.key,
    this.controller,
    this.onInsertKey,
    this.onBackspace,
    this.onClear,
    this.keys = EduMathKeySpec.defaultKeys,
    this.initialCategory = EduMathKeyCategory.common,
    this.compact = false,
    this.showPreview = true,
  });

  /// Active text controller to insert templates into.
  final TextEditingController? controller;

  /// Optional custom callback fired after inserting a key (or instead of
  /// [controller] when [controller] is null).
  final ValueChanged<EduMathKeySpec>? onInsertKey;

  /// Optional custom backspace callback (defaults to [EduMathKeySpec.backspaceIn]).
  final VoidCallback? onBackspace;

  /// Optional custom clear callback (defaults to [EduMathKeySpec.clearIn]).
  final VoidCallback? onClear;

  /// Key catalog displayed across category tabs.
  final List<EduMathKeySpec> keys;

  /// Category selected initially.
  final EduMathKeyCategory initialCategory;

  /// Narrow-phone compact density (still maintains 44dp touch target height).
  final bool compact;

  /// Whether to render the live symbol preview strip above the keys.
  final bool showPreview;

  static ValueKey<String> categoryTabKey(EduMathKeyCategory category) => ValueKey('math-kb-tab-${category.name}');
  static ValueKey<String> keyButtonKey(String id) => ValueKey('math-kb-key-$id');
  static const ValueKey<String> backspaceKey = ValueKey('math-kb-backspace');
  static const ValueKey<String> clearKey = ValueKey('math-kb-clear');
  static const ValueKey<String> previewKey = ValueKey('math-kb-preview');

  @override
  State<EduMathKeyboardBar> createState() => _EduMathKeyboardBarState();
}

class _EduMathKeyboardBarState extends State<EduMathKeyboardBar> {
  late EduMathKeyCategory _category = widget.initialCategory;
  EduMathKeySpec? _previewKey;

  void _selectCategory(EduMathKeyCategory next) {
    if (_category == next) return;
    Feel.tick();
    setState(() {
      _category = next;
      _previewKey = null;
    });
  }

  void _handleKeyTap(EduMathKeySpec spec) {
    Feel.tick();
    final ctrl = widget.controller;
    if (ctrl != null) {
      spec.insertInto(ctrl);
    }
    widget.onInsertKey?.call(spec);
    if (widget.showPreview) {
      setState(() => _previewKey = spec);
    }
  }

  void _handleBackspace() {
    Feel.tick();
    if (widget.onBackspace != null) {
      widget.onBackspace!();
      return;
    }
    final ctrl = widget.controller;
    if (ctrl != null) {
      EduMathKeySpec.backspaceIn(ctrl);
    }
  }

  void _handleClear() {
    Feel.tick();
    if (widget.onClear != null) {
      widget.onClear!();
      return;
    }
    final ctrl = widget.controller;
    if (ctrl != null) {
      EduMathKeySpec.clearIn(ctrl);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final compact = widget.compact;

    final containerBg = isDark ? scheme.surfaceContainerLow : scheme.surfaceContainerLowest;
    final borderColor = scheme.outlineVariant;
    final keyBg = isDark ? scheme.surfaceContainerHigh : scheme.surface;
    final keyBorder = scheme.outlineVariant.withValues(alpha: isDark ? 0.85 : 0.9);
    final activeKeys = EduMathKeySpec.forCategory(_category, widget.keys);
    final activePreview = _previewKey ?? (activeKeys.isNotEmpty ? activeKeys.first : null);

    return Container(
      decoration: BoxDecoration(
        color: containerBg,
        borderRadius: AppShape.radiusMd,
        border: Border.all(color: borderColor, width: 0.75),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? AppSpace.sm : AppSpace.md,
        vertical: compact ? AppSpace.xs + 2 : AppSpace.sm,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top strip: categorized pill tabs + backspace / clear utility keys.
          Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final cat in EduMathKeyCategory.values) ...[
                        _CategoryPill(
                          key: EduMathKeyboardBar.categoryTabKey(cat),
                          label: cat.label,
                          selected: cat == _category,
                          compact: compact,
                          onTap: () => _selectCategory(cat),
                        ),
                        const SizedBox(width: AppSpace.xs + 2),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(width: AppSpace.xs),
              _UtilityIconButton(
                key: EduMathKeyboardBar.backspaceKey,
                icon: AppIcons.keyLeft,
                tooltip: '退格删除',
                compact: compact,
                onTap: _handleBackspace,
              ),
              const SizedBox(width: AppSpace.xs),
              _UtilityIconButton(
                key: EduMathKeyboardBar.clearKey,
                icon: AppIcons.clearAll,
                tooltip: '清空当前步',
                compact: compact,
                onTap: _handleClear,
              ),
            ],
          ),

          if (widget.showPreview && activePreview != null) ...[
            const SizedBox(height: AppSpace.xs + 2),
            _PreviewBanner(key: EduMathKeyboardBar.previewKey, spec: activePreview, compact: compact),
          ],

          const SizedBox(height: AppSpace.xs + 2),

          // Horizontal scrollable 44dp touch targets for formulas & symbols.
          SizedBox(
            height: 46,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: activeKeys.length,
              separatorBuilder: (_, _) => SizedBox(width: compact ? 6 : 8),
              itemBuilder: (context, index) {
                final spec = activeKeys[index];
                final isPreviewed = _previewKey?.id == spec.id;
                return _MathKeyCap(
                  key: EduMathKeyboardBar.keyButtonKey(spec.id),
                  spec: spec,
                  compact: compact,
                  highlighted: isPreviewed,
                  background: keyBg,
                  borderColor: isPreviewed ? scheme.primary : keyBorder,
                  onTap: () => _handleKeyTap(spec),
                  onHoverChange: (hovered) {
                    if (hovered && widget.showPreview && _previewKey?.id != spec.id) {
                      setState(() => _previewKey = spec);
                    }
                  },
                  onLongPress: () {
                    if (widget.showPreview) {
                      Feel.tick();
                      setState(() => _previewKey = spec);
                    }
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _CategoryPill extends StatelessWidget {
  const _CategoryPill({
    super.key,
    required this.label,
    required this.selected,
    required this.compact,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = selected ? scheme.primary : scheme.surfaceContainerHighest.withValues(alpha: 0.55);
    final fg = selected ? scheme.onPrimary : scheme.onSurfaceVariant;

    return Pressable(
      onTap: onTap,
      haptic: false,
      semanticLabel: '$label符号分组',
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12, vertical: compact ? 5 : 6),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? scheme.primary : scheme.outlineVariant.withValues(alpha: 0.6),
            width: 0.75,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(fontSize: compact ? 11.5 : 12, fontWeight: FontWeight.w600, color: fg, height: 1.2),
        ),
      ),
    );
  }
}

class _UtilityIconButton extends StatelessWidget {
  const _UtilityIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.compact,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final size = compact ? 34.0 : 36.0;
    return Tooltip(
      message: tooltip,
      child: Pressable(
        onTap: onTap,
        haptic: false,
        semanticLabel: tooltip,
        child: Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
            borderRadius: AppShape.radiusSm,
            border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.7), width: 0.75),
          ),
          child: Icon(icon, size: compact ? 16 : 17, color: scheme.onSurfaceVariant),
        ),
      ),
    );
  }
}

class _PreviewBanner extends StatelessWidget {
  const _PreviewBanner({super.key, required this.spec, required this.compact});

  final EduMathKeySpec spec;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10, vertical: 4),
      decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.06), borderRadius: AppShape.radiusXs),
      child: Row(
        children: [
          Text(
            spec.description ?? spec.label,
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              spec.preview,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.mono(size: 12, weight: FontWeight.w600, color: scheme.primary, height: 1.3),
            ),
          ),
        ],
      ),
    );
  }
}

class _MathKeyCap extends StatelessWidget {
  const _MathKeyCap({
    super.key,
    required this.spec,
    required this.compact,
    required this.highlighted,
    required this.background,
    required this.borderColor,
    required this.onTap,
    required this.onHoverChange,
    required this.onLongPress,
  });

  final EduMathKeySpec spec;
  final bool compact;
  final bool highlighted;
  final Color background;
  final Color borderColor;
  final VoidCallback onTap;
  final ValueChanged<bool> onHoverChange;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final minWidth = compact ? 44.0 : 48.0;
    return MouseRegion(
      onEnter: (_) => onHoverChange(true),
      onExit: (_) => onHoverChange(false),
      child: Tooltip(
        message: spec.description != null ? '${spec.description} (${spec.preview})' : spec.preview,
        child: Pressable(
          onTap: onTap,
          onLongPress: onLongPress,
          haptic: false,
          semanticLabel: '插入${spec.description ?? spec.label}',
          child: Container(
            constraints: BoxConstraints(minWidth: minWidth, minHeight: 44),
            padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: highlighted ? scheme.primary.withValues(alpha: 0.1) : background,
              borderRadius: AppShape.radiusSm,
              border: Border.all(color: borderColor, width: highlighted ? 1.2 : 0.75),
            ),
            child: Text(
              spec.label,
              style: AppType.mono(
                size: compact ? 13.5 : 14.5,
                weight: FontWeight.w600,
                color: highlighted ? scheme.primary : scheme.onSurface,
                height: 1.2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
