// Reusable tap-to-dictate microphone control for long-input DSH-EDU surfaces
// (Feynman self-explanation, whiteboard follow-up box, closed-book essay
// reasoning, and open-ended micro-retest prompts).
//
// Reuses [chatVoiceInput] / [VoiceInputController] (DeepSeek cloud -> local
// SenseVoice -> system speech fallback) and adds:
// - Tap-to-start / tap-to-stop + cancel UX tailored for 20-60s spoken thoughts
// - Cursor-preserving append (never clobbers existing text) + [onTextChanged]
//   sync for callers relying on TextField.onChanged (e.g. draft maps)
// - Global single-microphone arbitration ([EduDictationArbiter]) coordinated
//   with [VoiceInputController]'s bridge lease so opening a new mic cancels
//   any previously active dictation cleanly without losing last-claimant-wins
// - Automatic read-aloud TTS pause before opening the microphone
// - Monotonic epoch & [scopeKey] guard cancelling in-flight recordings when
//   switching questions/checkpoints or disabling input

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../speech/read_aloud.dart';
import '../chat/voice/chat_voice.dart';
import '../chat/voice/voice_controller.dart';
import '../chat/voice/voice_widgets.dart';
import '../common/pressable.dart';
import '../settings/voice_settings_page.dart';
import '../theme/app_icons.dart';

/// Process-wide single-microphone lease coordinator across all
/// [EduDictationMicButton] instances.
///
/// Ensures at most one modal/inline dictation button holds the device
/// microphone at a time; claiming a new lease synchronously initiates
/// cancellation of any prior holder and chains in-flight teardowns so a newer
/// claimant never starts before an older cancellation finishes.
class EduDictationArbiter {
  EduDictationArbiter._();

  static Object? _activeOwner;
  static TextEditingController? _activeInput;
  static Future<void> Function()? _activeCancel;
  static Future<void>? _pendingCancel;

  /// Synchronous submit guard, including handoff, startup and transcription.
  static bool isBusy(TextEditingController controller) => identical(_activeInput, controller);

  /// Current active dictation owner token, if any (primarily for diagnostics/tests).
  static Object? get activeOwner => _activeOwner;

  static Future<void> _chainPending(Future<void> incoming) {
    final safe = incoming.catchError((Object _) {
      // Best-effort cancellation of superseded recorder.
    });
    final prior = _pendingCancel;
    final combined = prior == null ? safe : Future.wait<void>([prior, safe]).then((_) {});
    late final Future<void> tracked;
    tracked = combined.whenComplete(() {
      if (identical(_pendingCancel, tracked)) _pendingCancel = null;
    });
    _pendingCancel = tracked;
    return tracked;
  }

  /// Synchronously claims exclusive dictation ownership for [owner], kicks off
  /// cancellation of any prior holder, and returns the chained pending-cancel
  /// future (if any) so the caller can reserve its [VoiceInputController]
  /// bridge lease before awaiting teardown.
  static Future<void>? beginClaim(
    Object owner,
    Future<void> Function() cancel, {
    TextEditingController? controller,
  }) {
    final prevOwner = _activeOwner;
    final prevCancel = _activeCancel;
    _activeOwner = owner;
    _activeInput = controller;
    _activeCancel = cancel;
    if (prevOwner != null && !identical(prevOwner, owner) && prevCancel != null) {
      return _chainPending(Future<void>.sync(prevCancel));
    }
    return _pendingCancel;
  }

  /// Releases ownership if [owner] is still the current holder, optionally
  /// tracking an in-flight [pendingCancel] for subsequent claimants.
  static void release(Object owner, {Future<void>? pendingCancel}) {
    if (identical(_activeOwner, owner)) {
      _activeOwner = null;
      _activeInput = null;
      _activeCancel = null;
      if (pendingCancel != null) {
        unawaited(_chainPending(pendingCancel));
      }
    }
  }

  /// Resets arbiter state between isolated tests.
  @visibleForTesting
  static void resetForTest() {
    _activeOwner = null;
    _activeInput = null;
    _activeCancel = null;
    _pendingCancel = null;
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
    this.tooltip,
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

  /// Optional tooltip/semantics label when idle. Defaults to localized
  /// `context.l10n.chatVoiceInput`.
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final hasProviderScope = context.findAncestorWidgetOfExactType<UncontrolledProviderScope>() != null;
    if (controllerFactory == null && !hasProviderScope) {
      return const SizedBox.shrink();
    }
    if (hasProviderScope) {
      // Key by controller identity so swapping controllers disposes the old
      // ConsumerState ref and its chatVoiceInput manual provider listeners.
      return _RiverpodDictationMic(key: ObjectKey(controller), config: this);
    }
    return _StandaloneDictationMic(
      config: this,
      controllerFactory: controllerFactory!,
      onBeforeStart: onBeforeStart,
    );
  }
}

class _RiverpodDictationMic extends ConsumerStatefulWidget {
  const _RiverpodDictationMic({super.key, required this.config});

  final EduDictationMicButton config;

  @override
  ConsumerState<_RiverpodDictationMic> createState() => _RiverpodDictationMicState();
}

class _RiverpodDictationMicState extends ConsumerState<_RiverpodDictationMic> {
  @override
  Widget build(BuildContext context) {
    final config = widget.config;
    return _StandaloneDictationMic(
      config: config,
      onBeforeStart: () {
        if (config.stopReadAloudOnStart) {
          ref.read(readAloudProvider.notifier).stop();
        }
        config.onBeforeStart?.call();
      },
      controllerFactory:
          config.controllerFactory ?? (input, isMounted) => chatVoiceInput(ref, input, () => mounted && isMounted()),
    );
  }
}

class _StandaloneDictationMic extends StatefulWidget {
  const _StandaloneDictationMic({
    required this.config,
    required this.controllerFactory,
    required this.onBeforeStart,
  });

  final EduDictationMicButton config;
  final EduDictationControllerFactory controllerFactory;
  final VoidCallback? onBeforeStart;

  @override
  State<_StandaloneDictationMic> createState() => _StandaloneDictationMicState();
}

class _StandaloneDictationMicState extends State<_StandaloneDictationMic> {
  final Object _leaseToken = Object();
  late VoiceInputController _voice;
  int _startEpoch = 0;

  EduDictationMicButton get _config => widget.config;

  @override
  void initState() {
    super.initState();
    _attachVoice(_config.controller);
  }

  void _attachVoice(TextEditingController input) {
    _voice = widget.controllerFactory(input, () => mounted);
    _voice.onMessage = _handleVoiceMessage;
    _voice.onDraftChanged = (text) => _config.onTextChanged?.call(text);
    _voice.addListener(_onVoiceChanged);
  }

  void _detachVoice() {
    _voice.removeListener(_onVoiceChanged);
    _voice.onMessage = null;
    _voice.onDraftChanged = null;
    _voice.dispose();
    EduDictationArbiter.release(_leaseToken, pendingCancel: _voice.pendingCancel);
  }

  @override
  void didUpdateWidget(covariant _StandaloneDictationMic oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.config.controller, _config.controller)) {
      _startEpoch++;
      _detachVoice();
      _attachVoice(_config.controller);
      return;
    }
    final scopeChanged = oldWidget.config.scopeKey != _config.scopeKey;
    final disabled = oldWidget.config.enabled && !_config.enabled;
    if ((scopeChanged || disabled) && _voice.active) {
      _startEpoch++;
      // Invalidate generation & bridge lease synchronously, but defer
      // TextEditingController/listener mutations until after buildScope.
      final pendingCancel = _voice.cancelFromBuild(inputChanged: scopeChanged);
      EduDictationArbiter.release(_leaseToken, pendingCancel: pendingCancel);
    }
  }

  @override
  void dispose() {
    _startEpoch++;
    _detachVoice();
    super.dispose();
  }

  void _onVoiceChanged() {
    if (!_voice.active) {
      EduDictationArbiter.release(_leaseToken, pendingCancel: _voice.pendingCancel);
    }
    if (mounted) setState(() {});
  }

  void _handleVoiceMessage(VoiceMessage message) {
    if (!mounted) return;
    if (_config.onMessage != null) {
      _config.onMessage!(message);
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final l10n = context.l10n;
    final navigator = Navigator.maybeOf(context);
    final hasProviderScope = context.findAncestorWidgetOfExactType<UncontrolledProviderScope>() != null;
    final action = message.openSettings
        ? SnackBarAction(label: l10n.chatGoToSettings, onPressed: () => unawaited(_voice.bridge.openSettings()))
        : message.change && navigator != null && hasProviderScope
        ? SnackBarAction(
            label: l10n.nearbyChange,
            onPressed: () {
              if (!mounted) return;
              Navigator.maybeOf(context)?.push(MaterialPageRoute<void>(builder: (_) => const VoiceSettingsPage()));
            },
          )
        : null;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 4),
          persist: false,
          content: Text(message.text),
          action: action,
        ),
      );
  }

  Future<void> _cancel() {
    _startEpoch++;
    final done = _voice.cancel();
    EduDictationArbiter.release(_leaseToken, pendingCancel: _voice.pendingCancel);
    if (mounted) setState(() {});
    return done;
  }

  Future<void> _startDictation() async {
    if (!_config.enabled || _voice.active) return;
    final epoch = ++_startEpoch;
    Feel.tick();
    // Claim both the EDU arbiter and the shared bridge lease synchronously so a
    // newer non-EDU claimant (e.g. chat) supersedes this start cleanly.
    final pendingCancel = EduDictationArbiter.beginClaim(
      _leaseToken,
      _cancel,
      controller: _config.controller,
    );
    try {
      await _voice.start(
        hold: false,
        waitFor: pendingCancel,
        onBeforeOpen: () {
          if (!mounted || epoch != _startEpoch || !_config.enabled) return;
          widget.onBeforeStart?.call();
        },
      );
    } on Object {
      if (epoch == _startEpoch && _voice.active) {
        unawaited(_voice.cancel());
      }
    } finally {
      if (epoch == _startEpoch) {
        if (!_voice.active) {
          EduDictationArbiter.release(_leaseToken, pendingCancel: _voice.pendingCancel);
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

  Future<void> _cancelDictation() {
    Feel.tick();
    return _cancel();
  }

  @override
  Widget build(BuildContext context) {
    _voice.ensureFresh();
    final l10n = context.l10n;
    final phase = _voice.phase;
    final active = _voice.active;
    if (!active && _config.hideWhenUnavailable && !_voice.available) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final accent = _config.activeColor ?? scheme.primary;
    final onAccent = _config.activeColor == null
        ? scheme.onPrimary
        : ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
        ? Colors.white
        : Colors.black87;
    final fg = _config.iconColor ?? scheme.onSurfaceVariant;
    final bg = _config.surfaceColor ??
        (dark ? Colors.white.withValues(alpha: 0.06) : scheme.onSurface.withValues(alpha: 0.05));
    final border = _config.borderColor ?? scheme.outlineVariant.withValues(alpha: dark ? 0.55 : 0.72);
    final buttonExtent = _config.compact ? 32.0 : 36.0;
    final actionExtent = _config.compact ? 28.0 : 32.0;

    if (!active) {
      final canTap = _config.enabled;
      final idleLabel = _config.tooltip ?? l10n.chatVoiceInput;
      return Tooltip(
        message: idleLabel,
        excludeFromSemantics: true,
        child: Semantics(
          button: true,
          enabled: canTap,
          label: idleLabel,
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
                      size: _config.compact ? 17 : 19,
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
    final stopLabel = l10n.chatStopVoiceInput;
    final cancelLabel = l10n.chatCancelVoiceInput;

    return Container(
      key: EduDictationMicButton.activeBarKey,
      constraints: BoxConstraints(minHeight: buttonExtent),
      padding: EdgeInsets.symmetric(horizontal: _config.compact ? 6 : 8, vertical: 2),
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
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: accent,
                semanticsLabel: l10n.chatTranscribing,
              ),
            ),
            if (!_config.compact) ...[
              const SizedBox(width: 6),
              Text(
                l10n.chatTranscribingEllipsis,
                maxLines: 1,
                softWrap: false,
                style: theme.textTheme.labelSmall?.copyWith(color: accent, fontWeight: FontWeight.w600),
              ),
            ],
          ] else
            SizedBox(
              height: _config.compact ? 26 : 30,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: isListening
                    ? VoiceWaveform(level: _voice.level, active: true)
                    : Semantics(
                        label: l10n.chatStarting,
                        excludeSemantics: true,
                        child: VoiceWaveform(level: _voice.level, active: false),
                      ),
              ),
            ),
          if (isListening) ...[
            const SizedBox(width: 6),
            Tooltip(
              message: stopLabel,
              excludeFromSemantics: true,
              child: Semantics(
                button: true,
                label: stopLabel,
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
                      dimension: actionExtent,
                      child: Center(
                        child: Icon(AppIcons.stopGenerating, size: 13, color: onAccent),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
          SizedBox(width: _config.compact ? 6 : 8),
          Tooltip(
            message: cancelLabel,
            excludeFromSemantics: true,
            child: Semantics(
              button: true,
              label: cancelLabel,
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
                    dimension: actionExtent,
                    child: Center(
                      child: Icon(AppIcons.close, size: 15, color: scheme.onSurface),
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
