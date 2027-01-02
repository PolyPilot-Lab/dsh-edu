// Embedded full-duplex voice lecturing capsule for [EduBoardPage].
// Reuses DSH-EDU's native [VoiceCallController] (hardware AEC + two-stage
// barge-in + streaming TTS) via [EduBoardCallConversation] so tablet students
// can write with Apple Pencil/Stylus, interrupt the teacher mid-sentence, and
// watch real-time dynamic annotations draw onto the whiteboard simultaneously.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../board/edu_board_cue.dart';
import '../../companion/companion_voice.dart';
import '../../companion/companion_voice_source.dart';
import '../../desktop/platform.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../speech/call/edu_board_call.dart';
import '../../speech/call/thinking_cue.dart';
import '../../speech/call/voice_call.dart';
import '../../speech/deepseek_speech.dart';
import '../../speech/read_aloud.dart';
import '../../speech/speech_audio.dart';
import '../../speech/speech_out.dart';
import '../../speech/speech_settings.dart';
import '../../speech/voice_cloud.dart';
import '../../state/voice_state.dart';
import '../chat/voice/voice_bridge.dart';
import '../chat/voice/voice_controller.dart';
import '../common/smooth_size.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_board_desktop_voice.dart';
import 'edu_board_motion.dart';

/// Optional factory for injecting a custom [VoiceCallController] in tests.
typedef EduBoardVoiceControllerFactory = VoiceCallController Function(EduBoardCallConversation conversation);

/// Optional factory for injecting a custom [EduDesktopVoiceSession] on desktop.
typedef EduBoardDesktopVoiceSessionFactory = EduDesktopVoiceSession Function(EduBoardCallConversation conversation);

class EduBoardVoiceDock extends ConsumerStatefulWidget {
  const EduBoardVoiceDock({
    super.key,
    required this.boardTitle,
    required this.contextBuilder,
    required this.onCues,
    this.conversationFactory,
    this.controllerFactory,
    this.desktopSessionFactory,
    this.onBoardUpdated,
    this.onActiveChanged,
    this.onNotice,
    this.playbackSpeed = 1.0,
    this.onPlaybackSpeedChanged,
    this.chalk = false,
    this.compact = false,
    this.showSpeedWhenIdle = true,
    this.iconOnlyWhenIdle = false,
  });

  final String boardTitle;
  final String Function() contextBuilder;
  final void Function(List<EduBoardCue> cues) onCues;
  final CallConversation? Function()? conversationFactory;
  final EduBoardVoiceControllerFactory? controllerFactory;
  final EduBoardDesktopVoiceSessionFactory? desktopSessionFactory;
  final void Function(String rawReply)? onBoardUpdated;
  final ValueChanged<bool>? onActiveChanged;
  final ValueChanged<String>? onNotice;
  final double playbackSpeed;
  final ValueChanged<double>? onPlaybackSpeedChanged;
  final bool chalk;
  final bool compact;
  final bool showSpeedWhenIdle;
  final bool iconOnlyWhenIdle;

  @override
  ConsumerState<EduBoardVoiceDock> createState() => _EduBoardVoiceDockState();
}

class _EduBoardVoiceDockState extends ConsumerState<EduBoardVoiceDock> {
  VoiceCallController? _call;
  EduDesktopVoiceSession? _desktopSession;
  VoiceInputController? _ownedDesktopVoiceInput;
  TextEditingController? _ownedDesktopVoiceText;
  late CompanionVoiceSettings _voice;
  String? _statusNotice;
  Timer? _noticeTimer;
  bool _bargeIn = true;

  bool get _active =>
      (_call != null && _call!.phase != CallPhase.ended) ||
      (_desktopSession != null && _desktopSession!.phase != EduDesktopVoicePhase.ended);
  bool _reportedActive = false;

  void _syncActiveCallback({bool notifyParent = true}) {
    final now = _active;
    if (now != _reportedActive) {
      _reportedActive = now;
      if (notifyParent && mounted) {
        widget.onActiveChanged?.call(now);
      }
    }
  }

  @override
  void didUpdateWidget(covariant EduBoardVoiceDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((widget.playbackSpeed - oldWidget.playbackSpeed).abs() >= 0.001) {
      _desktopSession?.setPlaybackSpeed(widget.playbackSpeed);
    }
  }

  @override
  void dispose() {
    _noticeTimer?.cancel();
    _disposeCall(deferDispose: false, notifyParent: false);
    _disposeDesktopSession(deferDispose: false, notifyParent: false);
    super.dispose();
  }

  void _disposeCall({bool deferDispose = false, bool notifyParent = true}) {
    final c = _call;
    _call = null;
    if (c != null) {
      c.removeListener(_onCallChanged);
      if (c.phase != CallPhase.ended) c.hangUp();
      if (deferDispose) {
        Future<void>.microtask(c.dispose);
      } else {
        c.dispose();
      }
    }
    _syncActiveCallback(notifyParent: notifyParent);
  }

  void _disposeDesktopSession({bool deferDispose = false, bool notifyParent = true}) {
    final session = _desktopSession;
    _desktopSession = null;
    final vi = _ownedDesktopVoiceInput;
    _ownedDesktopVoiceInput = null;
    final text = _ownedDesktopVoiceText;
    _ownedDesktopVoiceText = null;
    if (session != null) {
      session.removeListener(_onDesktopSessionChanged);
      if (session.phase != EduDesktopVoicePhase.ended) {
        unawaited(session.end());
      }
      if (deferDispose) {
        Future<void>.microtask(() {
          session.dispose();
          vi?.dispose();
          text?.dispose();
        });
      } else {
        session.dispose();
        vi?.dispose();
        text?.dispose();
      }
    } else {
      vi?.dispose();
      text?.dispose();
    }
    _syncActiveCallback(notifyParent: notifyParent);
  }

  void _onDesktopSessionChanged() {
    if (!mounted) return;
    final session = _desktopSession;
    if (session != null && session.phase == EduDesktopVoicePhase.ended) {
      _disposeDesktopSession(deferDispose: true);
    }
    setState(() {});
  }

  void _showNotice(String text) {
    if (widget.onNotice case final onNotice?) {
      onNotice(text);
      return;
    }
    _noticeTimer?.cancel();
    setState(() => _statusNotice = text);
    _noticeTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _statusNotice = null);
    });
  }

  void _onCallChanged() {
    if (!mounted) return;
    final c = _call;
    if (c != null && c.phase == CallPhase.ended) {
      final end = c.ended;
      _disposeCall(deferDispose: true);
      if (end == CallEnd.permission) {
        _showNotice('需要麦克风权限才能开启全双工语音讲解');
      } else if (end == CallEnd.noRecognizer) {
        _showNotice('请先在语音设置中配置语音识别服务');
      } else if (end == CallEnd.microphone || end == CallEnd.failed) {
        _showNotice('本设备暂不支持原生全双工音频，可使用单步朗读/导览');
      }
    }
    setState(() {});
  }

  void _claimAudio() {
    // The host must freeze the lecture before stop() synchronously emits idle.
    _syncActiveCallback();
    ref.read(readAloudProvider.notifier).stop();
  }

  Future<void> _startFullDuplex() async {
    Feel.tick();
    if (_active) return;

    final inner = widget.conversationFactory?.call();
    if (inner == null) {
      _showNotice('请先在对话中打开白板以连接语音老师');
      return;
    }

    final wrapped = EduBoardCallConversation(
      inner: inner,
      contextBuilder: widget.contextBuilder,
      onCues: widget.onCues,
      onBoardUpdated: widget.onBoardUpdated,
    );

    if (widget.controllerFactory case final customFactory?) {
      final ctrl = customFactory(wrapped)..addListener(_onCallChanged);
      setState(() {
        _statusNotice = null;
        _call = ctrl;
      });
      _claimAudio();
      unawaited(ctrl.start());
      return;
    }

    if (isDesktop) {
      final EduDesktopVoiceSession session;
      if (widget.desktopSessionFactory case final customDesktopFactory?) {
        session = customDesktopFactory(wrapped);
      } else {
        final input = TextEditingController();
        final voiceInput = VoiceInputController(
          input: input,
          bridge: ref.read(voiceBridgeProvider),
          client: () => null,
          cloud: (mode) => ref.read(voiceCloudProvider)(mode),
          cloudLikely: () => ref.read(voiceCloudLikelyProvider)(),
          observeLifecycle: false,
        );
        _ownedDesktopVoiceText = input;
        _ownedDesktopVoiceInput = voiceInput;
        session = EduDesktopVoiceSession(
          conversation: wrapped,
          voiceInput: voiceInput,
          readAloud: ref.read(readAloudProvider.notifier),
          playbackSpeed: widget.playbackSpeed,
        );
      }
      session.addListener(_onDesktopSessionChanged);
      setState(() {
        _statusNotice = null;
        _desktopSession = session;
      });
      _claimAudio();
      return;
    }

    final callSettings = ref.read(callSettingsProvider.notifier);
    final voices = ref.read(speechVoiceSettingsProvider.notifier);
    _voice = ref.read(speechVoiceSettingsProvider) ?? voices.defaults;
    final speaker = ref.read(speechSpeakerProvider);
    final audio = ref.read(speechAudioProvider);
    final deepseek = ref.read(deepSeekSpeechProvider);
    final bridge = ref.read(voiceBridgeProvider);

    final ctrl = VoiceCallController(
      audio: audio,
      conversation: wrapped,
      recognizer: () async {
        var next = await voices.ready();
        if (next.source == CompanionVoiceSource.deepseek) {
          final speech = await ref.read(deepSeekSpeechProvider)();
          if (speech == null) {
            next = next.copyWith(source: CompanionVoiceSource.system);
          } else {
            speech.close();
          }
        }
        _voice = next;
        if (!mounted) return null;
        return ref.read(callRecognizerProvider)();
      },
      voice: () => speechOutFor(
        _voice,
        deepseek: deepseek,
        audio: audio,
        speaker: speaker,
        call: true,
        levels: true,
        gap: ref.read(deepSeekSpeechGapProvider),
      ),
      choices: () async {
        final saved = await callSettings.ready();
        _bargeIn = saved.bargeIn;
        return (
          bargeIn: saved.bargeIn,
          speaker: saved.speaker,
          spokenHint: saved.spoken
              ? '你在白板全双工语音讲课中：每次回复严格控制在2-4句自然口语（约50-120字），不要在正文写 \$ 或 LaTeX 反斜杠（请用中文口语读出公式），如需在白板聚焦或圈画，在末尾附1-2条精准 ```dsh-board-cue JSON（note不超过10字）。'
              : null,
          pause: saved.pause,
        );
      },
      permission: () async => await bridge.requestPermission() == VoicePermission.granted,
      cutNote: (heard) => heard.isEmpty ? appL10n.speechCallCutEarly : appL10n.speechCallCutNote(heard),
      thinkingCue: () async {
        if ((await callSettings.ready()).cue && (_call?.cueStill ?? false)) {
          await playThinkingCue(audio);
        }
      },
      keepInBackground: () async => (await callSettings.ready()).background,
      callTitle: '白板共学 · ${widget.boardTitle}',
    )..addListener(_onCallChanged);

    setState(() {
      _statusNotice = null;
      _call = ctrl;
    });
    _claimAudio();
    unawaited(ctrl.start());
  }

  void _toggleMute() {
    final c = _call;
    if (c == null) return;
    Feel.tick();
    c.setMuted(!c.muted);
  }

  void _toggleBargeIn() {
    final c = _call;
    if (c == null) return;
    Feel.tick();
    final next = !_bargeIn;
    setState(() => _bargeIn = next);
    unawaited(c.audio.bargeIn(next).catchError((_) {}));
  }

  void _hangUp() {
    Feel.tick();
    _disposeCall();
    _disposeDesktopSession();
    setState(() {});
  }

  String _phaseLabel(CallPhase phase) => switch (phase) {
    CallPhase.starting => '连接语音…',
    CallPhase.listening => _bargeIn ? '全双工聆听 · 随时插话' : '聆听中',
    CallPhase.hearing => '你在说话…',
    CallPhase.thinking => '老师思考中…',
    CallPhase.speaking => _bargeIn ? '老师讲解中 · 可插话打断' : '老师讲解中',
    CallPhase.ended => '已结束',
  };

  @override
  Widget build(BuildContext context) {
    ref.listen<ReadAloudState>(readAloudProvider, (prev, next) {
      final session = _desktopSession;
      if (session == null) return;
      final activeId = session.activeReadId;
      if (activeId == null) return;
      if (prev?.id == activeId && next.id != activeId) {
        session.notifySpeechFinished(activeId);
      }
    });

    final baseTheme = Theme.of(context);
    final theme = !widget.chalk && baseTheme.brightness == Brightness.dark ? _lightVoiceDockTheme() : baseTheme;
    final scheme = theme.colorScheme;
    final colors = theme.extension<DshColors>() ?? DshColors.of(context);
    final bg = widget.chalk
        ? scheme.surfaceContainerLow.withValues(alpha: 0.95)
        : scheme.surface.withValues(alpha: 0.95);
    final border = scheme.outlineVariant;
    final fg = widget.chalk ? const Color(0xFFEEF5F0) : scheme.onSurface;
    final subFg = widget.chalk ? const Color(0xFFAEC5BA) : colors.textTertiary;
    final accent = widget.chalk ? const Color(0xFF7CC4FF) : scheme.primary;
    final liveGreen = widget.chalk ? const Color(0xFF6EE7B7) : const Color(0xFF16A34A);
    final dangerFg = widget.chalk ? const Color(0xFFFF9080) : const Color(0xFFDB4B37);

    Widget wrapTheme(Widget child) {
      final fadeDuration = EduBoardMotion.of(context, AppMotion.quick);
      final faded = fadeDuration == Duration.zero
          ? child
          : TweenAnimationBuilder<double>(
              key: ValueKey('voice-fade-${_active ? 'live' : 'idle'}'),
              tween: Tween(begin: 0.0, end: 1.0),
              duration: fadeDuration,
              curve: AppMotion.enter,
              builder: (_, opacity, inner) => Opacity(opacity: opacity.clamp(0.0, 1.0), child: inner),
              child: child,
            );
      // On compact phone bars the dock reparents between Expanded and a tight
      // Row slot on hangup, so SmoothSize width animation runs on non-compact layouts only.
      final sized = widget.compact
          ? faded
          : SmoothSize(
              duration: EduBoardMotion.of(context, AppMotion.standard),
              curve: AppMotion.collapseCurve,
              alignment: Alignment.centerRight,
              child: faded,
            );
      return identical(theme, baseTheme) ? sized : Theme(data: theme, child: sized);
    }

    final desktop = _desktopSession;
    if (desktop != null && desktop.phase != EduDesktopVoicePhase.ended) {
      return wrapTheme(
        EduDesktopVoiceCapsule(
          key: const ValueKey('edu-board-voice-live'),
          session: desktop,
          chalk: widget.chalk,
          compact: widget.compact,
          playbackSpeed: widget.playbackSpeed,
          onPlaybackSpeedChanged: widget.onPlaybackSpeedChanged,
          onHangUp: _hangUp,
        ),
      );
    }

    final c = _call;
    if (c != null && c.phase != CallPhase.ended) {
      final level = c.phase == CallPhase.speaking ? c.voiceLevel : c.micLevel;
      final teacherText = c.caption.trim().isNotEmpty ? c.caption.trim() : c.reply.trim();
      final studentText = c.heard.trim();
      final liveLine = switch (c.phase) {
        CallPhase.speaking => teacherText.isNotEmpty ? '师：$teacherText' : '正在朗读白板讲解…',
        CallPhase.hearing => studentText.isNotEmpty ? '我：$studentText' : '正在听你提问…',
        CallPhase.thinking => studentText.isNotEmpty ? '我：$studentText' : '老师正在结合白板手写思考…',
        CallPhase.listening => teacherText.isNotEmpty
            ? '师：$teacherText'
            : studentText.isNotEmpty
            ? '我：$studentText'
            : '',
        CallPhase.starting || CallPhase.ended => '',
      };

      return wrapTheme(
        Container(
          key: const ValueKey('edu-board-voice-live'),
          constraints: BoxConstraints(maxWidth: widget.compact ? 360 : 390),
          padding: EdgeInsets.symmetric(horizontal: widget.compact ? 8 : 10, vertical: 4),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: liveGreen.withValues(alpha: 0.72), width: 1.3),
            boxShadow: [
              BoxShadow(
                color: liveGreen.withValues(alpha: 0.14),
                blurRadius: 12,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final innerWidth = constraints.maxWidth;
              final textScale = MediaQuery.textScalerOf(context).scale(1.0);
              final showSkip = c.phase == CallPhase.speaking || c.phase == CallPhase.thinking;
              // Native capture may not exist yet, so mute and barge-in could appear to work without taking effect.
              final connecting = c.phase == CallPhase.starting;
              final actionCount = connecting ? 1 : (showSkip ? 4 : 3);
              final hasSpeed = widget.onPlaybackSpeedChanged != null;
              final ultraTight = innerWidth < 168;
              final buttonWidth = innerWidth < actionCount * 44
                  ? math.max(40.0, (innerWidth / actionCount).floorToDouble())
                  : 44.0;
              // Keep status + speed + full >=44dp action targets on one row only when
              // there is enough room at the active text scale; otherwise move the action
              // buttons to their own row so 320px + 1.3x font scale never overflows.
              final singleRowNeed =
                  (ultraTight ? 12.0 : 29.5) +
                  82.0 * textScale +
                  (hasSpeed ? 48.0 * textScale + 18.0 : 0.0) +
                  actionCount * buttonWidth +
                  8.0;
              final stackedActions = widget.compact || innerWidth < singleRowNeed;
              final actions = <Widget>[
                if (showSkip)
                  _VoicePillIcon(
                    key: const ValueKey('voice-skip'),
                    icon: AppIcons.stop,
                    tooltip: '打断当前讲解',
                    fg: accent,
                    minWidth: buttonWidth,
                    onTap: () {
                      Feel.tick();
                      c.skip();
                    },
                  ),
                if (!connecting) ...[
                  _VoicePillIcon(
                    key: const ValueKey('voice-bargein'),
                    icon: AppIcons.readAloud,
                    tooltip: _bargeIn ? '插话打断：已开' : '插话打断：已关',
                    fg: _bargeIn ? liveGreen : subFg,
                    minWidth: buttonWidth,
                    onTap: _toggleBargeIn,
                  ),
                  _VoicePillIcon(
                    key: const ValueKey('voice-mute'),
                    icon: c.muted ? AppIcons.micMuted : AppIcons.voice,
                    tooltip: c.muted ? '取消静音' : '静音',
                    fg: c.muted ? dangerFg : fg,
                    minWidth: buttonWidth,
                    onTap: _toggleMute,
                  ),
                ],
                _VoicePillIcon(
                  key: const ValueKey('voice-hangup'),
                  icon: AppIcons.close,
                  tooltip: '结束语音讲解',
                  fg: dangerFg,
                  minWidth: buttonWidth,
                  onTap: _hangUp,
                ),
              ];

              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      if (ultraTight)
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: c.phase == CallPhase.speaking ? accent : liveGreen,
                            shape: BoxShape.circle,
                          ),
                        )
                      else
                        _MiniWaveBars(level: level, color: c.phase == CallPhase.speaking ? accent : liveGreen),
                      SizedBox(width: ultraTight ? 5 : 7),
                      Expanded(
                        child: Text(
                          _phaseLabel(c.phase),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: fg,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (widget.onPlaybackSpeedChanged case final onSpeed?) ...[
                        const SizedBox(width: 4),
                        EduPlaybackSpeedPill(
                          key: const ValueKey('edu-board-playback-speed'),
                          speed: widget.playbackSpeed,
                          onChanged: onSpeed,
                          chalk: widget.chalk,
                          compact: true,
                        ),
                      ],
                      if (!stackedActions) ...[
                        const SizedBox(width: 2),
                        ...actions,
                      ],
                    ],
                  ),
                  if (stackedActions)
                    Align(
                      alignment: Alignment.centerRight,
                      child: Wrap(
                        alignment: WrapAlignment.end,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: actions,
                      ),
                    ),
                  if (liveLine.trim().isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      liveLine.trim(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(color: subFg),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      );
    }

    final desktopMode = isDesktop && widget.controllerFactory == null;

    Widget buildLaunchButton({required bool hideLabel}) => Tooltip(
      message: desktopMode
          ? '开启桌面语音讲解（按键提问 · 随时打断 · 动态批注）'
          : '开启白板全双工语音讲解（支持插话打断与动态批注）',
      child: InkWell(
        key: const ValueKey('edu-board-voice-call'),
        onTap: _startFullDuplex,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: hideLabel && widget.iconOnlyWhenIdle ? 36 : null,
          height: widget.iconOnlyWhenIdle ? 36 : (widget.compact ? 32 : 36),
          alignment: hideLabel && widget.iconOnlyWhenIdle ? Alignment.center : null,
          padding: hideLabel && widget.iconOnlyWhenIdle
              ? EdgeInsets.zero
              : EdgeInsets.symmetric(horizontal: hideLabel ? 8 : 10),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(AppIcons.call, size: 15, color: liveGreen),
              if (!hideLabel) ...[
                const SizedBox(width: 5),
                Text(
                  desktopMode ? '语音讲解' : '全双工讲解',
                  maxLines: 1,
                  softWrap: false,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: fg,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    final Widget idleControls;
    if (widget.showSpeedWhenIdle && widget.onPlaybackSpeedChanged != null) {
      final onSpeed = widget.onPlaybackSpeedChanged!;
      idleControls = LayoutBuilder(
        builder: (context, constraints) {
          final hideLabel =
              widget.iconOnlyWhenIdle || widget.compact || (constraints.maxWidth.isFinite && constraints.maxWidth < 165);
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              EduPlaybackSpeedPill(
                key: const ValueKey('edu-board-playback-speed'),
                speed: widget.playbackSpeed,
                onChanged: onSpeed,
                chalk: widget.chalk,
                compact: widget.compact || (constraints.maxWidth.isFinite && constraints.maxWidth < 140),
                height: widget.compact ? 32 : 36,
              ),
              const SizedBox(width: 5),
              buildLaunchButton(hideLabel: hideLabel),
            ],
          );
        },
      );
    } else {
      idleControls = buildLaunchButton(hideLabel: widget.iconOnlyWhenIdle || widget.compact);
    }

    return wrapTheme(
      Column(
        key: const ValueKey('edu-board-voice-idle-slot'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          idleControls,
          if (_statusNotice case final notice?) ...[
            const SizedBox(height: 6),
            Container(
              key: const ValueKey('edu-board-voice-notice'),
              constraints: const BoxConstraints(maxWidth: 280),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: border),
              ),
              child: Text(
                notice,
                style: theme.textTheme.labelSmall?.copyWith(color: subFg),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

ThemeData? _cachedLightVoiceDockTheme;
ThemeData _lightVoiceDockTheme() => _cachedLightVoiceDockTheme ??= buildLightTheme();

class _MiniWaveBars extends StatelessWidget {
  const _MiniWaveBars({required this.level, required this.color});

  final double level;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final reduced = EduBoardMotion.reduced(context);
    final amp = reduced ? 0.55 : level.clamp(0.08, 1.0);
    final smoothDuration = EduBoardMotion.of(context, EduBoardMotion.waveBarSmooth);
    const weights = [0.55, 0.92, 1.0, 0.80, 0.50];
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < weights.length; i++)
          AnimatedContainer(
            duration: smoothDuration,
            curve: Curves.easeOut,
            width: 2.5,
            height: 4.0 + math.max(2.0, 12.0 * amp * weights[i]),
            margin: const EdgeInsets.symmetric(horizontal: 1),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
      ],
    );
  }
}

class _VoicePillIcon extends StatelessWidget {
  const _VoicePillIcon({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.fg,
    required this.onTap,
    this.minWidth = 44,
  });

  final IconData icon;
  final String tooltip;
  final Color fg;
  final VoidCallback onTap;
  final double minWidth;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: tooltip,
    child: Tooltip(
      excludeFromSemantics: true,
      message: tooltip,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: minWidth, minHeight: 44),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Icon(icon, size: 17, color: fg),
            ),
          ),
        ),
      ),
    ),
  );
}
