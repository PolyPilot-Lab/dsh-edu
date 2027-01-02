// Compact floating quick-follow-up popover shown directly inside the whiteboard
// when the student taps "追问" on a step card or lasso selection.
// Supports optional user text (or empty submit) with a right-side action button
// that immediately dispatches the follow-up and starts lecturing on arrival.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../board/edu_board_model.dart';
import '../edu/edu_dictation_mic_button.dart';
import '../theme/app_icons.dart';
import 'edu_board_motion.dart';

/// Structured quick follow-up request submitted from [EduBoardFollowUpBox].
final class EduBoardFollowUpRequest {
  const EduBoardFollowUpRequest({
    required this.steps,
    this.regionLabel,
    this.question = '',
  });

  final List<EduBoardStep> steps;
  final String? regionLabel;
  final String question;
}

/// Dispatches a direct in-board follow-up message and returns whether it sent.
typedef EduBoardFollowUpHandler = Future<bool> Function(EduBoardFollowUpRequest request);

class EduBoardFollowUpBox extends StatefulWidget {
  const EduBoardFollowUpBox({
    super.key,
    required this.steps,
    this.regionLabel,
    required this.bg,
    required this.border,
    required this.fg,
    required this.subFg,
    required this.accent,
    required this.accentFg,
    required this.chalk,
    required this.onSubmit,
    required this.onCancel,
    this.submitting = false,
    this.dictationControllerFactory,
  });

  final List<EduBoardStep> steps;
  final String? regionLabel;
  final Color bg;
  final Color border;
  final Color fg;
  final Color subFg;
  final Color accent;
  final Color accentFg;
  final bool chalk;
  final ValueChanged<String> onSubmit;
  final VoidCallback onCancel;
  final bool submitting;
  final EduDictationControllerFactory? dictationControllerFactory;

  @override
  State<EduBoardFollowUpBox> createState() => _EduBoardFollowUpBoxState();
}

class _EduBoardFollowUpBoxState extends State<EduBoardFollowUpBox> with SingleTickerProviderStateMixin {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (EduBoardMotion.reduced(context)) {
        _enter.value = 1.0;
      } else {
        _enter.forward();
      }
      _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _enter.dispose();
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    widget.onSubmit(_controller.text.trim());
  }

  String get _targetSummary {
    final steps = widget.steps;
    final region = widget.regionLabel?.trim();
    final regionSuffix = region != null && region.isNotEmpty ? ' · $region' : '';
    if (steps.length == 1) {
      final step = steps.first;
      final title = step.title.trim();
      final titleSuffix = title.isEmpty ? '' : '「$title」';
      return '追问 · 第 ${step.order + 1} 步$titleSuffix$regionSuffix';
    }
    final labels = steps.map((s) => '第 ${s.order + 1} 步').join('、');
    return '追问 · $labels$regionSuffix';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final inputBg = widget.chalk
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.045);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.onCancel,
      },
      child: AnimatedBuilder(
        animation: _enter,
        builder: (context, child) {
          final t = Curves.easeOutCubic.transform(_enter.value);
          return Opacity(
            opacity: t.clamp(0.0, 1.0),
            child: Transform.scale(
              scale: 0.96 + 0.04 * t,
              alignment: Alignment.bottomCenter,
              child: child,
            ),
          );
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Material(
            color: Colors.transparent,
            child: Container(
              key: const ValueKey('edu-board-followup-box'),
              padding: const EdgeInsets.fromLTRB(12, 8, 10, 10),
              decoration: BoxDecoration(
                color: widget.bg,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: widget.accent.withValues(alpha: widget.chalk ? 0.50 : 0.35)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: widget.chalk ? 0.36 : 0.14),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(AppIcons.quote, size: 13, color: widget.accent),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _targetSummary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: widget.subFg,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      InkWell(
                        key: const ValueKey('edu-board-followup-close'),
                        onTap: widget.onCancel,
                        borderRadius: BorderRadius.circular(10),
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: Icon(AppIcons.close, size: 14, color: widget.subFg),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            color: inputBg,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: widget.border.withValues(alpha: 0.7)),
                          ),
                          child: TextField(
                            key: const ValueKey('edu-board-followup-input'),
                            controller: _controller,
                            readOnly: widget.submitting,
                            focusNode: _focusNode,
                            minLines: 1,
                            maxLines: 3,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _submit(),
                            style: theme.textTheme.bodyMedium?.copyWith(color: widget.fg, fontSize: 13.5),
                            decoration: InputDecoration(
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                              border: InputBorder.none,
                              hintText: '补充想问的，或留空直接开讲',
                              hintStyle: theme.textTheme.bodySmall?.copyWith(color: widget.subFg),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      EduDictationMicButton(
                        controller: _controller,
                        scopeKey: _targetSummary,
                        enabled: !widget.submitting,
                        compact: true,
                        controllerFactory: widget.dictationControllerFactory,
                        iconColor: widget.subFg,
                        activeColor: widget.accent,
                        surfaceColor: inputBg,
                        borderColor: widget.border.withValues(alpha: 0.7),
                      ),
                      const SizedBox(width: 6),
                      FilledButton.icon(
                        key: const ValueKey('edu-board-followup-submit'),
                        style: FilledButton.styleFrom(
                          backgroundColor: widget.accent,
                          foregroundColor: widget.accentFg,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          minimumSize: const Size(0, 38),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: _submit,
                        icon: const Icon(AppIcons.play, size: 14),
                        label: const Text('开讲'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
