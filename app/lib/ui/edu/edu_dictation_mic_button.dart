// Reusable tap-to-dictate microphone control for long-input DSH-EDU surfaces
// (Feynman self-explanation, whiteboard follow-up box, closed-book essay
// reasoning, and open-ended micro-retest prompts).
//
// Reuses [chatVoiceInput] / [VoiceInputController] (DeepSeek cloud -> local
// SenseVoice -> system speech fallback) and adds:
// - Tap-to-start / tap-to-stop + cancel UX tailored for 20-60s spoken thoughts
// - Cursor-preserving append (never clobbers existing text) + [onTextChanged]
//   sync for callers relying on TextField.onChanged (e.g. draft maps)
// - Global single-microphone arbitration ([EduDictationArbiter]) so opening a
//   new mic cancels any previously active dictation instance
// - Automatic read-aloud TTS pause before opening the microphone
// - Monotonic epoch & [scopeKey] guard cancelling in-flight recordings when
//   switching questions/checkpoints or disabling input

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../speech/read_aloud.dart';
import '../chat/voice/chat_voice.dart';
import '../chat/voice/voice_controller.dart';
import '../chat/voice/voice_widgets.dart';
import '../common/pressable.dart';
import '../theme/app_icons.dart';

/// Process-wide single-microphone lease coordinator across all
/// [EduDictationMicButton] instances.
///
/// Ensures at most one modal/inline dictation button holds the device
/// microphone at a time; claiming a new lease cancels any prior holder cleanly
/// before the new recording starts.
class EduDictationArbiter {
  EduDictationArbiter._();

  static Object? _activeOwner;
  static Future<void> Function()? _activeCancel;

  /// Current active dictation owner token, if any (primarily for diagnostics/tests).
  static Object? get activeOwner => _activeOwner;

  /// Claims exclusive dictation ownership for [owner], cancelling any previous
  /// active holder before returning.
  static Future<void> claim(Object owner, Future<void> Function() cancel) async {
    final prevOwner = _activeOwner;
    final prevCancel = _activeCancel;
    _activeOwner = owner;
    _activeCancel = cancel;
    if (prevOwner != null && !identical(prevOwner, owner) && prevCancel != null) {
      try {
        await prevCancel();
      } catch (_) {
        // Best-effort cancellation of superseded recorder.
      }
    }
  }

  /// Releases ownership if [owner] is still the current holder.
  static void release(Object owner) {
    if (identical(_activeOwner, owner)) {
      _activeOwner = null;
      _activeCancel = null;
    }
  }

  /// Resets arbiter state between isolated tests.
  @visibleForTesting
  static void resetForTest() {
    _activeOwner = null;
    _activeCancel = null;
  }
}

/// Optional factory for injecting a deterministic [VoiceInputController] in
/// tests or custom hosts.
typedef EduDictationControllerFactory = VoiceInputController Function(
  TextEditingController input,
  bool Function() mounted,
);

/// Compact, restrained tap-to-dictate microphone button for DSH-EDU long-input
/// fields.
///
/// Renders quietly as a single microphone icon when idle, expands inline into a
/// compact waveform + stop/cancel capsule while listening or transcribing, and
/// collapses to [SizedBox.shrink] when no recognizer is available (or when
/// mounted outside a [ProviderScope] without [controllerFactory]).
class EduDictationMicButton extends StatelessWidget {
  const EduDictationMicButton({
    super.key,
    required this.controller,
    this.scopeKey,
    this.enabled = true,
    this.compact = false,
    this.hideWhenUnavailable = true,
    this.stopReadAloudOnStart = true,
    this.onTextChanged,
    this.onMessage,
    this.onBeforeStart,
    this.controllerFactory,
    this.iconColor,
    this.activeColor,
    this.surfaceColor,
    this.borderColor,
    this.tooltip = '语音输入',
  });

  static const micButtonKey = ValueKey('edu-dictation-mic');
  static const activeBarKey = ValueKey('edu-dictation-active-bar');
  static const stopButtonKey = ValueKey('edu-dictation-stop');
  static const cancelButtonKey = ValueKey('edu-dictation-cancel');

  final TextEditingController controller;

  /// Question/checkpoint identity. Changing [scopeKey] immediately cancels any
  /// active dictation so late transcripts never leak into the next question.
  final Object? scopeKey;

  /// When false (e.g. read-only or submitting), cancels active dictation and
  /// disables interaction.
  final bool enabled;

  /// Slightly tighter dimensions for dense inline bars (e.g. board follow-up).
  final bool compact;

  /// When true, renders [SizedBox.shrink] if no voice recognizer is available.
  final bool hideWhenUnavailable;

  /// When true and inside a [ProviderScope], stops active [readAloudProvider]
  /// narration before opening the microphone.
  final bool stopReadAloudOnStart;

  /// Invoked whenever dictation writes provisional or final text (or restores
  /// the pre-dictation draft on cancel) into [controller].
  final ValueChanged<String>? onTextChanged;

  /// Optional custom handler for permission/error notices from
  /// [VoiceInputController]. Defaults to a quiet floating [SnackBar].
  final void Function(VoiceMessage message)? onMessage;

  /// Optional extra hook invoked right before starting recording (for example
  /// pausing custom audio playback).
  final VoidCallback? onBeforeStart;

  /// Optional controller factory for hermetic tests or custom voice setups.
  final EduDictationControllerFactory? controllerFactory;

  final Color? iconColor;
  final Color? activeColor;
  final Color? surfaceColor;
  final Color? borderColor;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final hasProviderScope = context.findAncestorWidgetOfExactType<UncontrolledProviderScope>() != null;
    if (controllerFactory == null && !hasProviderScope) {
      return const SizedBox.shrink();
    }
    if (hasProviderScope) {
      return _RiverpodDictationMic(
        controller: controller,
        scopeKey: scopeKey,
        enabled: enabled,
        compact: compact,
        hideWhenUnavailable: hideWhenUnavailable,
        stopReadAloudOnStart: stopReadAloudOnStart,
        onTextChanged: onTextChanged,
        onMessage: onMessage,
        onBeforeStart: onBeforeStart,
        controllerFactory: controllerFactory,
        iconColor: iconColor,
        activeColor: activeColor,
        surfaceColor: surfaceColor,
        borderColor: borderColor,
        tooltip: tooltip,
      );
    }
    return _StandaloneDictationMic(
      controller: controller,
      scopeKey: scopeKey,
      enabled: enabled,
      compact: compact,
      hideWhenUnavailable: hideWhenUnavailable,
      onTextChanged: onTextChanged,
      onMessage: onMessage,
      onBeforeStart: onBeforeStart,
      controllerFactory: controllerFactory!,
      iconColor: iconColor,
      activeColor: activeColor,
      surfaceColor: surfaceColor,
      borderColor: borderColor,
      tooltip: tooltip,
    );
  }
}

class _RiverpodDictationMic extends ConsumerStatefulWidget {
  const _RiverpodDictationMic({
    required this.controller,
    required this.scopeKey,
    required this.enabled,
    required this.compact,
    required this.hideWhenUnavailable,
    required this.stopReadAloudOnStart,
    required this.onTextChanged,
    required this.onMessage,
    required this.onBeforeStart,
    required this.controllerFactory,
    required this.iconColor,
    required this.activeColor,
    required this.surfaceColor,
    required this.borderColor,
    required this.tooltip,
  });

  final TextEditingController controller;
  final Object? scopeKey;
  final bool enabled;
  final bool compact;
  final bool hideWhenUnavailable;
  final bool stopReadAloudOnStart;
  final ValueChanged<String>? onTextChanged;
  final void Function(VoiceMessage message)? onMessage;
  final VoidCallback? onBeforeStart;
  final EduDictationControllerFactory? controllerFactory;
  final Color? iconColor;
  final Color? activeColor;
  final Color? surfaceColor;
  final Color? borderColor;
  final String tooltip;

  @override
  ConsumerState<_RiverpodDictationMic> createState() => _RiverpodDictationMicState();
}

class _RiverpodDictationMicState extends ConsumerState<_RiverpodDictationMic> {
  @override
  Widget build(BuildContext context) {
    return _StandaloneDictationMic(
      controller: widget.controller,
      scopeKey: widget.scopeKey,
      enabled: widget.enabled,
      compact: widget.compact,
      hideWhenUnavailable: widget.hideWhenUnavailable,
      onTextChanged: widget.onTextChanged,
      onMessage: widget.onMessage,
      onBeforeStart: () {
        if (widget.stopReadAloudOnStart) {
          try {
            ref.read(readAloudProvider.notifier).stop();
          } catch (_) {
            // Read-aloud provider may be absent or uninitialized in minimal test scopes.
          }
        }
        widget.onBeforeStart?.call();
      },
      controllerFactory: widget.controllerFactory ??
          (input, mounted) => chatVoiceInput(ref, input, mounted),
      iconColor: widget.iconColor,
      activeColor: widget.activeColor,
      surfaceColor: widget.surfaceColor,
      borderColor: widget.borderColor,
      tooltip: widget.tooltip,
    );
  }
}

class _StandaloneDictationMic extends StatefulWidget {
  const _StandaloneDictationMic({
    required this.controller,
    required this.scopeKey,
    required this.enabled,
    required this.compact,
    required this.hideWhenUnavailable,
    required this.onTextChanged,
    required this.onMessage,
    required this.onBeforeStart,
    required this.controllerFactory,
    required this.iconColor,
    required this.activeColor,
    required this.surfaceColor,
    required this.borderColor,
    required this.tooltip,
  });

  final TextEditingController controller;
  final Object? scopeKey;
  final bool enabled;
  final bool compact;
  final bool hideWhenUnavailable;
  final ValueChanged<String>? onTextChanged;
  final void Function(VoiceMessage message)? onMessage;
  final VoidCallback? onBeforeStart;
  final EduDictationControllerFactory controllerFactory;
  final Color? iconColor;
  final Color? activeColor;
  final Color? surfaceColor;
  final Color? borderColor;
  final String tooltip;

  @override
  State<_StandaloneDictationMic> createState() => _StandaloneDictationMicState();
}

class _StandaloneDictationMicState extends State<_StandaloneDictationMic> {
  final Object _leaseToken = Object();
  late VoiceInputController _voice;
  int _startEpoch = 0;
  bool _starting = false;
  bool _listeningToTextWrites = false;
  String _lastSyncedText = '';

  @override
  void initState() {
    super.initState();
    _lastSyncedText = widget.controller.text;
    _attachVoice(widget.controller);
  }

  void _attachVoice(TextEditingController input) {
    _voice = widget.controllerFactory(input, () => mounted);
    _voice.onMessage = _handleVoiceMessage;
    _voice.addListener(_onVoiceChanged);
    input.addListener(_onInputChanged);
  }

  void _detachVoice(TextEditingController input) {
    input.removeListener(_onInputChanged);
    _voice.removeListener(_onVoiceChanged);
    _voice.onMessage = null;
    EduDictationArbiter.release(_leaseToken);
    _voice.dispose();
  }

  @override
  void didUpdateWidget(covariant _StandaloneDictationMic oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      _startEpoch++;
      _starting = false;
      _listeningToTextWrites = false;
      _detachVoice(oldWidget.controller);
      _lastSyncedText = widget.controller.text;
      _attachVoice(widget.controller);
      return;
    }
    final scopeChanged = oldWidget.scopeKey != widget.scopeKey;
    final disabled = oldWidget.enabled && !widget.enabled;
    if (scopeChanged || disabled) {
      _lastSyncedText = widget.controller.text;
      if (_starting || _voice.active) {
        _cancelImmediate();
      }
    }
  }

  @override
  void dispose() {
    _startEpoch++;
    _starting = false;
    _listeningToTextWrites = false;
    _detachVoice(widget.controller);
    super.dispose();
  }

  void _onVoiceChanged() {
    if (!mounted) return;
    if (!_voice.active && !_starting) {
      _listeningToTextWrites = false;
      EduDictationArbiter.release(_leaseToken);
    }
    setState(() {});
  }

  void _onInputChanged() {
    final currentText = widget.controller.text;
    if (!_listeningToTextWrites && !_voice.active) {
      _lastSyncedText = currentText;
      return;
    }
    if (currentText == _lastSyncedText) return;
    _lastSyncedText = currentText;
    widget.onTextChanged?.call(currentText);
  }

  void _handleVoiceMessage(VoiceMessage message) {
    if (!mounted) return;
    if (widget.onMessage != null) {
      widget.onMessage!(message);
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
          content: Text(message.text),
        ),
      );
  }

  void _cancelImmediate() {
    _startEpoch++;
    _starting = false;
    _listeningToTextWrites = false;
    EduDictationArbiter.release(_leaseToken);
    if (_voice.active) {
      unawaited(_voice.cancel());
    }
  }

  Future<void> _startDictation() async {
    if (!widget.enabled || _starting || _voice.active) return;
    final epoch = ++_startEpoch;
    _starting = true;
    _lastSyncedText = widget.controller.text;
    _listeningToTextWrites = true;
    Feel.tick();
    if (mounted) setState(() {});

    await EduDictationArbiter.claim(_leaseToken, () async {
      _startEpoch++;
      _starting = false;
      _listeningToTextWrites = false;
      if (_voice.active) {
        await _voice.cancel();
      }
      if (mounted) setState(() {});
    });

    if (!mounted || epoch != _startEpoch || !widget.enabled) {
      _starting = false;
      _listeningToTextWrites = false;
      EduDictationArbiter.release(_leaseToken);
      if (mounted) setState(() {});
      return;
    }

    widget.onBeforeStart?.call();
    try {
      await _voice.start(hold: false);
    } finally {
      if (epoch == _startEpoch) {
        _starting = false;
        if (!_voice.active) {
          _listeningToTextWrites = false;
          EduDictationArbiter.release(_leaseToken);
        }
        if (mounted) setState(() {});
      }
    }
  }

  Future<void> _stopDictation() async {
    if (_voice.phase != VoicePhase.listening) return;
    Feel.tick();
    await _voice.stop();
  }

  Future<void> _cancelDictation() async {
    Feel.tick();
    _startEpoch++;
    _starting = false;
    EduDictationArbiter.release(_leaseToken);
    await _voice.cancel();
    _listeningToTextWrites = false;
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    _voice.ensureFresh();
    final phase = _voice.phase;
    final active = _starting || _voice.active;
    if (!active && widget.hideWhenUnavailable && !_voice.available) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final accent = widget.activeColor ?? scheme.primary;
    final fg = widget.iconColor ?? scheme.onSurfaceVariant;
    final bg = widget.surfaceColor ??
        (dark ? Colors.white.withValues(alpha: 0.06) : scheme.onSurface.withValues(alpha: 0.05));
    final border = widget.borderColor ?? scheme.outlineVariant.withValues(alpha: dark ? 0.55 : 0.72);
    final buttonExtent = widget.compact ? 32.0 : 36.0;

    if (!active) {
      final canTap = widget.enabled;
      return Tooltip(
        message: widget.tooltip,
        child: Semantics(
          button: true,
          enabled: canTap,
          label: widget.tooltip,
          excludeSemantics: true,
          onTap: canTap ? () => unawaited(_startDictation()) : null,
          child: Pressable(
            scale: 0.94,
            enabled: canTap,
            behavior: HitTestBehavior.translucent,
            child: Material(
              color: bg,
              shape: CircleBorder(side: BorderSide(color: border, width: 0.65)),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: EduDictationMicButton.micButtonKey,
                onTap: canTap ? () => unawaited(_startDictation()) : null,
                customBorder: const CircleBorder(),
                child: SizedBox.square(
                  dimension: buttonExtent,
                  child: Center(
                    child: Icon(
                      AppIcons.voice,
                      size: widget.compact ? 17 : 19,
                      color: canTap ? fg : fg.withValues(alpha: 0.4),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final isTranscribing = phase == VoicePhase.transcribing;
    final isListening = phase == VoicePhase.listening;

    return Container(
      key: EduDictationMicButton.activeBarKey,
      constraints: BoxConstraints(minHeight: buttonExtent),
      padding: EdgeInsets.symmetric(horizontal: widget.compact ? 6 : 8, vertical: 2),
      decoration: ShapeDecoration(
        color: Color.alphaBlend(accent.withValues(alpha: dark ? 0.16 : 0.10), scheme.surface),
        shape: StadiumBorder(side: BorderSide(color: accent.withValues(alpha: 0.45), width: 0.9)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isTranscribing) ...[
            SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(strokeWidth: 2, color: accent),
            ),
            if (!widget.compact) ...[
              const SizedBox(width: 6),
              Text(
                '识别中…',
                maxLines: 1,
                softWrap: false,
                style: theme.textTheme.labelSmall?.copyWith(color: accent, fontWeight: FontWeight.w600),
              ),
            ],
          ] else
            SizedBox(
              height: widget.compact ? 26 : 30,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: VoiceWaveform(level: _voice.level, active: isListening),
              ),
            ),
          if (isListening) ...[
            const SizedBox(width: 6),
            Tooltip(
              message: '完成录音',
              child: Semantics(
                button: true,
                label: '完成录音',
                excludeSemantics: true,
                onTap: () => unawaited(_stopDictation()),
                child: Material(
                  color: accent,
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: EduDictationMicButton.stopButtonKey,
                    onTap: () => unawaited(_stopDictation()),
                    customBorder: const CircleBorder(),
                    child: SizedBox.square(
                      dimension: widget.compact ? 24 : 26,
                      child: Center(
                        child: Icon(AppIcons.stopGenerating, size: 12, color: scheme.onPrimary),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(width: 4),
          Tooltip(
            message: '取消录音',
            child: Semantics(
              button: true,
              label: '取消录音',
              excludeSemantics: true,
              onTap: () => unawaited(_cancelDictation()),
              child: Material(
                color: scheme.onSurface.withValues(alpha: dark ? 0.12 : 0.08),
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: EduDictationMicButton.cancelButtonKey,
                  onTap: () => unawaited(_cancelDictation()),
                  customBorder: const CircleBorder(),
                  child: SizedBox.square(
                    dimension: widget.compact ? 24 : 26,
                    child: Center(
                      child: Icon(AppIcons.close, size: 14, color: scheme.onSurface),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
