// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.
// Local changes: rewritten for dsh_client / Riverpod state; keeps the
// floating-composer height sync and the "content scrolls under glass" layout.

import 'dart:async';
import 'dart:math' as math;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../board/edu_board_cue.dart';
import '../../board/edu_board_ink.dart';
import '../../board/edu_board_intent.dart';
import '../../board/edu_board_model.dart';
import '../../board/edu_board_patch.dart';
import '../../board/edu_board_stream.dart';
import '../../edu/edu_bookshelf_model.dart';
import '../../edu/edu_bookshelf_store.dart';
import '../../edu/edu_mastery_tier.dart';
import '../../edu/edu_onboarding_profile.dart';
import '../../edu/edu_workspace_bridge.dart';
import '../../speech/call/chat_call.dart';
import '../../speech/call/voice_call.dart' show CallConversation;
import '../board/edu_board_followup_box.dart';
import '../board/edu_board_hero_tile.dart';
import '../edu/edu_studio_tokens.dart';
import '../board/edu_board_page.dart';
import '../board/edu_board_study.dart';
import '../common/app_sheet.dart';
import '../common/desktop_file_drop_zone.dart';
import '../common/focus_hygiene.dart';
import '../edu/edu_chat_selection_actions.dart';
import '../edu/edu_image_crop_sheet.dart';
import '../edu/edu_mastery_tier_selector.dart';
import '../edu/edu_material_intake_sheet.dart';
import '../edu/edu_media_source_picker.dart';
import '../edu/edu_native_retest.dart';
import '../edu/edu_source_search_sheet.dart';
import '../edu/edu_sprint_bar.dart';
import '../edu/edu_sprint_setup_sheet.dart';
import '../edu/edu_study_desk.dart';
import '../onboarding/edu_onboarding_launch.dart';
import '../onboarding/edu_onboarding_wizard.dart';
import '../agents/header_agents.dart' show HeaderBack;
import '../engine/file_sharing_actions.dart';
import '../engine/root_maintenance_banner.dart';
import '../../diagnostics/app_error_log.dart';
import '../../desktop/platform.dart';
import '../../desktop/ui/desktop_layout_state.dart';
import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../remote/computer/computer_link.dart' show ComputerLink;
import '../../notify/chat_alerts.dart' show AlertKind, approvalText, questionText;
import '../../runtime/local_footprint.dart' show RuntimeMissing;
import '../../runtime/runtime_bridge.dart' show RuntimePhase;
import '../../runtime/runtime_state.dart' show localRuntimeProvider;
import '../../speech/read_aloud.dart';
import '../speech/voice_call_page.dart';
import '../../state/agents_state.dart' show subagentParentProvider;
import '../../state/app_notes.dart';
import '../../state/attachments.dart';
import '../../state/balance_state.dart';
import '../../state/chat_error_text.dart';
import '../../state/chat_state.dart';
import '../../state/commands_state.dart';
import '../../state/compose_inbox.dart';
import '../../state/composer_insert.dart';
import '../../state/phone_skill_use.dart';
import '../../state/composer_quote.dart';
import '../../state/connection_state.dart';
import '../../state/draft_store.dart';
import '../../state/drawer_view_state.dart';
import '../../state/edu_board_split_state.dart';
import '../../state/edu_edition.dart';
import '../../state/edu_host_scope.dart';
import '../../state/edu_material_intake_guard.dart';
import '../../state/edu_onboarding_state.dart';
import '../../state/engine_control.dart';
import '../../state/engine_settings_state.dart' show engineSettingsProvider;
import '../../state/exec_host_state.dart' show execHostStateProvider;
import '../../state/features_state.dart' show agentPresetsProvider, jobsProvider, permissionStateProvider;
import '../../state/fork_prompt_receipt.dart';
import '../../state/hosts_state.dart' show HostKind, HostRef, activeHostProvider, hostLabel, hostsProvider;
import '../../state/media_generation.dart';
import '../../state/mention_state.dart';
import '../../state/models_state.dart';
import '../../state/new_chat_modes.dart';
import '../../state/notify_state.dart' show isViewedChat, viewedChatProvider;
import '../../state/session_search.dart' show folderLabel;
import '../../state/reply_versions_state.dart';
import '../../state/safe_mode_state.dart';
import '../../state/session_modes.dart';
import '../../state/sessions_state.dart';
import '../../state/settings_state.dart';
import '../../state/slim_mode_state.dart';
import '../../state/study_ledger_state.dart';
import '../../state/usage_state.dart';
import '../../state/voice_state.dart';
import '../../state/workspaces_state.dart' show selectedWorkspaceProvider, workspaceTitle;
import '../../usage/usage_stats.dart';
import '../common/brief_notice.dart';
import '../common/expandable_toolbar.dart';
import '../common/fluid_bits.dart';
import '../common/ui_trace.dart';
import '../common/smooth_size.dart';
import '../common/status_dot.dart';
import '../features/all_features_page.dart';
import '../features/session_export_page.dart';
import '../onboarding/local_install.dart';
import '../pets/pet_perch.dart';
import '../pets/pet_stage.dart';
import '../plugins/native/composer_strip.dart' show ComposerStripSlot;
import '../plugins/native/native_composer_bar.dart';
import '../plugins/native/native_taps.dart' show NativeComposerHost, NativeComposerScope, runNativeAction;
import '../plugins/seats/plugin_overlay_layer.dart';
import '../remote/host_status.dart';
import '../safe_mode/engine_failure_card.dart';
import '../safe_mode/safe_mode_banner.dart';
import '../session/exec_host_sheet.dart' show execHostLabel;
import '../session/session_detail_page.dart';
import '../settings/media_settings_page.dart' show MediaSettingsPage, showMediaInstallSheet, showMediaUnavailableSheet;
import '../shell/adaptive/adaptive_layout.dart' show LeftPane, WindowClass;
import '../shell/adaptive/adaptive_scaffold.dart' show AdaptiveChrome, columnMedia;
import '../shell/drawer/folder_sheets.dart';
import '../terminal/terminal_open.dart';
import '../theme/app_icons.dart';
import '../theme/backdrop_frame.dart';
import '../theme/theme.dart';
import '../wallpaper/wallpaper_backdrop.dart';
import '../workspace/workspace_switcher.dart' show showWorkspaceSheet;
import '../workspace/workspaces_page.dart';
import 'balance_widgets.dart';
import 'chat_chrome.dart';
import 'chat_header.dart';
import 'chat_list.dart';
import 'composer.dart';
import 'composer_toast.dart';
import 'reply_feel.dart';
import 'dock/chat_dock.dart';
import 'dock/dock_stack.dart';
import 'dock/timeline_bar.dart';
import 'edu_board_turn.dart';
import 'empty_actions.dart' show EmptyPrimaryPill;
import 'empty_state.dart';
import 'new_chat_options.dart';
import 'media/generate_mode.dart';
import 'media/generate_sheet.dart';
import 'media/media_card.dart' show MediaCardActions, mediaItemBytes;
import 'media/media_format.dart' show chatTitleShown;
import 'mention/mention_chip.dart' show SkillBadgeScope;
import 'mention/mention_controller.dart';
import 'mention/mention_picker.dart';
import 'mention/mention_syntax.dart' show SkillBadgeLabels, parseMessageMentions;
import 'mention/mention_text_controller.dart';
import 'model_sheet.dart';
import 'run_info.dart';
import 'slash_palette.dart';
import 'trajectory_sheet.dart';
import 'usage_sheet.dart';
import 'voice/chat_voice.dart';
import 'voice/voice_controller.dart';
import 'widgets/activity_strip.dart';
import 'widgets/attachments.dart';
import 'widgets/notice_row.dart';
import 'widgets/permission_pill.dart';
import 'widgets/plus_panel.dart';
import 'widgets/quote_chip.dart';
import 'widgets/send_mode.dart';
import 'widgets/read_only_bar.dart';
import 'widgets/phone_skill_banner.dart';
import 'widgets/unknown_results_banner.dart';

/// 聊天页:玻璃顶栏 + 消息列表 + 玻璃输入条。
///
/// 读 [currentSessionProvider];为 null 时是"新对话"空状态,第一次发送时
/// 才建会话(create → select → send)。
class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, this.onOpenDrawer, this.back, this.backdrop = true});

  /// Opens the sessions drawer (the shell owns the drawer).
  final VoidCallback? onOpenDrawer;

  /// Opened over another page (伙伴小屋): the header's 「‹」 returns to it.
  final HeaderBack? back;

  /// False when the shell already paints the page backdrop.
  final bool backdrop;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  final _toTop = defaultTargetPlatform == TargetPlatform.iOS ? StatusBarTop() : null;

  late final AnimationController _splitAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 460),
    reverseDuration: const Duration(milliseconds: 280),
  )..addStatusListener(_onSplitAnimStatus);
  late final AnimationController _railCollapseAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  late final AnimationController _railPeekAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 980),
  );
  Timer? _railPeekDelayTimer;
  bool _lastSplitActive = false;
  bool _splitMounted = false;
  bool _lastRailCollapsed = false;
  bool _lastRailHintActive = false;
  double _stableBoardLayoutW = 0.0;

  String? _boardTrackedSessionId;
  String? _boardTrackedHost;
  bool _boardBaselineReady = false;
  final Set<String> _seenBoardDocIds = {};
  bool _currentSplitCapable = false;
  Timer? _sprintTimer;
  int _sprintRevision = 0;
  (Object, bool Function())? _sprintInFlight;

  EduBoardStreamSnapshot? _latestUnseenEduBoard(String sessionId, List<ChatItem> items) {
    for (var i = items.length - 1; i >= 0; i--) {
      final item = items[i];
      if (item is! AssistantChatItem || !item.text.contains('dsh-board')) continue;
      final snap = _messageBoard(sessionId, item);
      if (snap == null || snap.completedStepCount == 0 || (!snap.isComplete && !item.streaming)) continue;
      if (EduBoardExpandPolicyController.isTutorialBoardId(snap.doc.id)) continue;
      if (_seenBoardDocIds.contains(snap.doc.id)) continue;
      return snap;
    }
    return null;
  }

  void _tryHandleEduBoardArrival(String sessionId) {
    if (!mounted || !ref.read(eduEditionProvider) || sessionId != _boardTrackedSessionId || !_boardBaselineReady) {
      return;
    }
    final state = ref.read(chatProvider(sessionId));
    // The host echo proves delivery even if the HTTP receipt is still in flight.
    if (_sendingLessons.isNotEmpty) {
      final user = state.items.reversed.whereType<UserChatItem>().firstOrNull;
      final echoed = _sendingLessons.keys.where((turn) => turn.hasEcho(user)).lastOrNull;
      if (echoed != null) _sendingLessons.remove(echoed)?.call();
    }
    // Consume only the declined reply's boards, even when a later request
    // already owns the prompt. A queued receipt does not end the current turn.
    _declinedBoardTurns.removeWhere((turn) {
      final rows = turn.inlineReply(state.items);
      if (rows.isEmpty) return false;
      for (final doc in _allClosedEduBoards(sessionId, rows)) {
        if (_seenBoardDocIds.add(doc.id) && !ref.read(eduBoardSplitOpenProvider)) {
          ref.read(eduBoardExpandPolicyProvider.notifier).markBoardArrived(doc.id);
        }
      }
      return !state.running && !state.pending.any(turn.owns) && rows.every((row) => !row.streaming);
    });
    final rawPrompt = ref.read(eduBoardAutoPromptProvider);
    final activePrompt = rawPrompt != null && rawPrompt.sessionId == sessionId ? rawPrompt : null;

    // While the 3s learning prompt is still counting down, hold auto-open so the
    // student has the full 3 seconds to choose while the LLM keeps decomposing.
    if (activePrompt != null && activePrompt.isAsking) return;

    final reply = activePrompt == null ? state.items : _boardTurn?.reply(state.items);
    if (reply == null) return;
    final splitOpen = ref.read(eduBoardSplitOpenProvider);

    if (activePrompt != null && activePrompt.wantsAutoOpen) {
      final snap = _latestUnseenEduBoard(sessionId, reply);
      if (snap == null) return;
      _seenBoardDocIds.add(snap.doc.id);
      final explicitChoice = activePrompt.explicitUserChoice;
      if (explicitChoice) {
        ref.read(eduBoardExpandPolicyProvider.notifier).recordManualExpand(snap.doc.id);
      }
      if (_currentSplitCapable && !splitOpen) {
        final resolved = _resolveEduBoard(sessionId, reply);
        ref.read(eduBoardSplitOpenProvider.notifier).openWith(
              doc: snap.isComplete ? snap.doc : null,
              cues: resolved.cues,
              autoStartLecture: false,
              sessionId: sessionId,
              triggeredAutomatically: !explicitChoice,
            );
      } else if (!_currentSplitCapable && !splitOpen && explicitChoice) {
        ref.read(eduBoardAutoPromptProvider.notifier).consumeBoardHandled();
        _openEduBoard(sessionId, doc: snap.isComplete ? snap.doc : null);
      } else {
        ref.read(eduBoardAutoPromptProvider.notifier).consumeBoardHandled();
      }
      return;
    }

    if (activePrompt != null && activePrompt.staysInChat) {
      final boards = _allClosedEduBoards(sessionId, reply);
      EduBoardDoc? newlyClosed;
      for (final doc in boards) {
        if (_seenBoardDocIds.add(doc.id)) {
          newlyClosed = doc;
        }
      }
      if (newlyClosed != null && !EduBoardExpandPolicyController.isTutorialBoardId(newlyClosed.id) && !splitOpen) {
        ref.read(eduBoardExpandPolicyProvider.notifier).markBoardArrived(newlyClosed.id);
      }
      return;
    }

    // Default path (no active learning prompt for this turn): preserve the
    // existing adaptive 3-open auto-expand state machine on newly closed boards.
    final boards = _allClosedEduBoards(sessionId, state.items);
    EduBoardDoc? newlyClosed;
    for (final doc in boards) {
      if (_seenBoardDocIds.add(doc.id)) {
        newlyClosed = doc;
      }
    }
    if (newlyClosed == null || EduBoardExpandPolicyController.isTutorialBoardId(newlyClosed.id)) {
      return;
    }
    final policy = ref.read(eduBoardExpandPolicyProvider);
    if (_currentSplitCapable && !splitOpen && policy.autoExpands) {
      final resolved = _resolveEduBoard(sessionId, state.items);
      ref.read(eduBoardSplitOpenProvider.notifier).openWith(
            doc: newlyClosed,
            cues: resolved.cues,
            autoStartLecture: false,
            sessionId: sessionId,
            triggeredAutomatically: true,
          );
    } else if (!splitOpen) {
      ref.read(eduBoardExpandPolicyProvider.notifier).markBoardArrived(newlyClosed.id);
    }
  }

  void _syncSprintTimer(EduActiveSprint? sprint) {
    final shouldRun = sprint != null && !sprint.paused && !sprint.isTimeUp;
    if (!shouldRun) {
      _sprintTimer?.cancel();
      _sprintTimer = null;
      return;
    }
    _sprintTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) {
        _sprintTimer?.cancel();
        _sprintTimer = null;
        return;
      }
      ref.read(eduSprintControllerProvider.notifier).tickSecond();
    });
  }

  void _onSplitAnimStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && _splitMounted && mounted) {
      setState(() => _splitMounted = false);
    }
  }

  void _syncRailCollapseAnimation(BuildContext context, bool railCollapsed, {required bool openingFreshSplit}) {
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduced || (openingFreshSplit && railCollapsed)) {
      _lastRailCollapsed = railCollapsed;
      final target = railCollapsed ? 1.0 : 0.0;
      if (_railCollapseAnim.isAnimating || _railCollapseAnim.value != target) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _railCollapseAnim.value = _lastRailCollapsed ? 1.0 : 0.0;
        });
      }
      return;
    }
    if (railCollapsed == _lastRailCollapsed) return;
    _lastRailCollapsed = railCollapsed;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_lastRailCollapsed) {
        _railCollapseAnim.forward();
      } else {
        _railCollapseAnim.reverse();
      }
    });
  }

  void _syncRailPeekAnimation(BuildContext context, bool hintActive) {
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduced || !hintActive) {
      _lastRailHintActive = false;
      _railPeekDelayTimer?.cancel();
      _railPeekDelayTimer = null;
      if (_railPeekAnim.isAnimating || _railPeekAnim.value != 0.0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _lastRailHintActive) return;
          _railPeekAnim.stop();
          _railPeekAnim.value = 0.0;
        });
      }
      return;
    }
    if (_lastRailHintActive) return;
    _lastRailHintActive = true;
    _railPeekDelayTimer?.cancel();
    _railPeekDelayTimer = Timer(const Duration(milliseconds: 300), () {
      if (!mounted || !_lastRailHintActive || !_lastSplitActive || !_lastRailCollapsed) return;
      _railPeekAnim.forward(from: 0.0);
    });
  }

  /// Elastic peek width (in logical pixels) for the first-time right-rail bounce.
  static double _railPeekWidth(double v) {
    if (v <= 0.0 || v >= 1.0) return 0.0;
    const maxPeek = 56.0;
    if (v < 0.42) {
      return (Curves.elasticOut.transform(v / 0.42) * maxPeek).clamp(0.0, maxPeek * 1.18);
    }
    if (v < 0.72) return maxPeek;
    final back = Curves.easeInCubic.transform((v - 0.72) / 0.28);
    return (maxPeek * (1.0 - back)).clamp(0.0, maxPeek);
  }

  void _syncSplitAnimation(BuildContext context, bool splitActive) {
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduced) {
      _lastSplitActive = splitActive;
      _splitMounted = splitActive;
      if (_splitAnim.isAnimating || _splitAnim.value != (splitActive ? 1.0 : 0.0)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _splitAnim.value = _lastSplitActive ? 1.0 : 0.0;
        });
      }
      return;
    }
    if (splitActive == _lastSplitActive) {
      if (splitActive && !_splitMounted) _splitMounted = true;
      return;
    }
    _lastSplitActive = splitActive;
    if (splitActive) {
      _splitMounted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_lastSplitActive) return;
        _splitAnim.forward();
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _lastSplitActive) return;
        if (_splitAnim.value <= 0.0) {
          if (_splitMounted) setState(() => _splitMounted = false);
        } else {
          _splitAnim.reverse();
        }
      });
    }
  }

  void Function()? _endInteraction;
  bool _routeCurrent = true;
  ModalRoute<Object?>? _interactionRoute;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _keyboardInset ??= View.of(context).viewInsets.bottom;
    _interactionRoute = ModalRoute.of<Object?>(context);
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (current == _routeCurrent) return;
    _routeCurrent = current;
    if (current) {
      // A chat opened over this one (伙伴小屋's) may have changed the same draft.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_routeCurrent) return;
        final stored = ref.read(draftStoreProvider).drafts[_draftKey];
        if ((stored?.text ?? '') != _input.text || (stored?.attachments.length ?? 0) != _drafts.length) {
          _showDraft(stored);
        }
      });
      _scheduleInteraction();
    } else {
      _sendToolbar = null;
      _dismissCornerToast();
      _endInteraction?.call();
      _endInteraction = null;
    }
  }

  void _scheduleInteraction() {
    _endInteraction?.call();
    _endInteraction = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_routeCurrent) return;
      _endInteraction?.call();
      final sessionId = ref.read(currentSessionProvider);
      if (sessionId == null) return;
      _endInteraction = ref.read(chatProvider(sessionId).notifier).beginInteraction(() {
        final lifecycle = WidgetsBinding.instance.lifecycleState;
        return mounted &&
            (_interactionRoute?.isCurrent ?? true) &&
            ref.read(currentSessionProvider) == sessionId &&
            (lifecycle == null || lifecycle == AppLifecycleState.resumed);
      });
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _scheduleInteraction();
  }

  @override
  void didChangeMetrics() {
    final inset = View.of(context).viewInsets.bottom;
    final hidden = (_keyboardInset ?? 0) > 0 && inset == 0;
    _keyboardInset = inset;
    if (hidden && (_interactionRoute?.isCurrent ?? true)) _dismissSlashPalette();
  }

  final _input = MentionTextController();

  /// The reply streaming in, as its pieces feel (声音与触感).
  final _texture = StreamTexture();

  /// The composer as plugin controls and ui.json capsules see it.
  late final _nativeHost = _ChatComposerHost(this);

  /// The `@` picker over [_input].
  late final _mentions = MentionPickerController(
    input: _input,
    source: () => ref.read(mentionSourceProvider),
    sessionId: () => ref.read(currentSessionProvider),
    localSessions: () => ref.read(sessionsProvider.future),
    recents: ref.read(mentionRecentsProvider),
  );

  /// Dictation into [_input]. Made in [initState], not on first use: a
  /// read-only conversation never builds the composer, and [dispose] must not
  /// create it from an unmounted ref.
  late final VoiceInputController _voice;

  /// Where [_voice] says it is on, for what waits for a quiet moment.
  late final VoiceInputActiveController _voiceFlag;
  final _focus = FocusNode();

  // Keep this slash draft closed until it leaves slash input or starts again at "/".
  String? _dismissedSlashText;
  final _slashDraft = ValueNotifier<TextEditingValue?>(null);
  double? _keyboardInset;
  final _composerGroup = Object();
  bool _fullscreenDraft = false;

  void _setDraftEditor(bool open) {
    if (open && _voice.active) return;
    setState(() {
      _sendToolbar = null;
      _fullscreenDraft = open;
    });
    if (open) _focus.requestFocus();
  }

  void _updateSlashDraft() {
    final value = _input.value;
    final text = value.text;
    if (_sendToolbar != null && text != _sendToolbar!.text) {
      setState(() => _sendToolbar = null);
    }
    final slash = text.trimLeft().startsWith('/');
    _slashDraft.value = slash ? value : null;
    final dismissed = _dismissedSlashText;
    if (dismissed == null) return;
    final newSlash = text.trim() == '/' && dismissed.trim() != '/';
    _dismissedSlashText = !slash || newSlash ? null : text;
  }

  void _dismissSlashPalette() {
    if (_dismissedSlashText != null || parseSlashInput(_input.text) == null) return;
    setState(() => _dismissedSlashText = _input.text);
  }

  PaletteContent? _slashContent(List<SlashCommand> commands) => _dismissedSlashText != null
      ? null
      : PaletteContent.of(
          commands,
          _input.text,
          caret: _input.selection.isCollapsed ? _input.selection.extentOffset : -1,
        );

  KeyEventResult _composerKey(FocusNode node, KeyEvent event) {
    final composing = _input.value.composing;
    if (composing.isValid && !composing.isCollapsed) return KeyEventResult.ignored;
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape && _sendToolbar != null) {
      _dismissSendToolbar();
      return KeyEventResult.handled;
    }
    final mention = _mentions.handleKey(node, event);
    if (mention != KeyEventResult.ignored) return mention;
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape && _slashContent(_commands) != null) {
      _dismissSlashPalette();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// The list's edges under the page's glass (see [ChatChrome]).
  final _edges = ChatScrollEdges();

  /// Active inline send-mode toolbar intent (when `AppMotion.dynamicToolbar` is on).
  _SendToolbarIntent? _sendToolbar;

  void _dismissSendToolbar() {
    if (_sendToolbar != null) setState(() => _sendToolbar = null);
  }

  /// Picked in the ＋ menu, not sent yet.
  List<DraftAttachment> _drafts = const [];

  /// Optional single-lesson pacing preference for the unsent draft.
  EduMasteryTier? _masteryTier;

  /// Ephemeral step-hint-only composer mode toggled by Home Desk 「解题提示」
  /// without ever dumping canned prompt text into [_input].
  bool _stepHintOnly = false;
  String _draftHostScope = '';

  /// Only this creation may own the composer's busy state.
  Object? _creating;

  /// Only one apply of a session's owed new-chat setup at a time.
  Object? _applyingSetup;

  /// A page/client change retires an intent even when its draft key returns.
  Object _draftScope = Object();

  // Only a successful send can supersede an earlier learning prompt.
  int _promptSendSequence = 0;
  int _lastAcceptedPromptSend = 0;
  final _sendingLessons = <EduBoardTurn, VoidCallback>{};
  EduBoardTurn? _boardTurn;
  final _declinedBoardTurns = <EduBoardTurn>{};

  /// Only this wait may resume a send or clear the composer's busy state.
  Object? _syncWait;

  /// How the last turn ended, for the header's live region.
  String? _spoken;

  /// 每个对话一份草稿:换对话时输入条换成那个对话的字和附件。
  late final DraftStore _draftStore;

  /// The open conversation's id, or `new`.
  late String _draftKey;

  PreparedPhoneSkill? _preparedPhoneSkill;
  PreparedPhoneSkill? _sendingPhoneSkill;
  bool get _phoneSkillSending => _sendingPhoneSkill != null;

  void _dropPreparedPhoneSkill() {
    final prepared = _preparedPhoneSkill;
    _preparedPhoneSkill = null;
    // If send is waiting, its final source predicate will reject. If it already
    // dispatched, only its own completion can report what was accepted.
    if (prepared != null && !identical(prepared, _sendingPhoneSkill)) unawaited(prepared.discard());
  }

  bool _phoneSkillCurrent(PreparedPhoneSkill prepared) =>
      mounted &&
      identical(_preparedPhoneSkill, prepared) &&
      prepared.origin.current(ProviderScope.containerOf(context, listen: false));

  Future<void> _sendPhoneSkill() async {
    final prepared = _preparedPhoneSkill;
    if (prepared == null || _phoneSkillSending) return;
    if (!_phoneSkillCurrent(prepared)) {
      setState(_dropPreparedPhoneSkill);
      _composerToast(appL10n.phoneSkillReplaySourceChanged);
      return;
    }
    setState(() => _sendingPhoneSkill = prepared);
    final chat = ref.read(chatProvider(prepared.origin.sessionId).notifier);
    bool ok = false;
    try {
      // No ordinary input, quote or attachments are consumed. Queue rather than
      // steer an existing turn; the final predicate runs beside client.prompt.
      ok = await chat.send(prepared.text, mode: SendMode.queue, deliveryAllowed: () => _phoneSkillCurrent(prepared));
    } finally {
      if (!ok) unawaited(prepared.discard());
      if (mounted) {
        final showReceipt = _phoneSkillCurrent(prepared);
        setState(() {
          if (identical(_preparedPhoneSkill, prepared)) _preparedPhoneSkill = null;
          if (identical(_sendingPhoneSkill, prepared)) _sendingPhoneSkill = null;
        });
        if (showReceipt) _composerToast(ok ? appL10n.phoneSkillReplayQueued : appL10n.phoneSkillReplaySendUncertain);
      }
    }
  }

  EduMasteryTier? _tierForDraft(EduMasteryTier? tier, String text, List<DraftAttachment> attachments) {
    if (tier == null || !keepsEduMasteryTier(text, hasAttachments: attachments.isNotEmpty)) return null;
    return tier;
  }

  void _saveDraft() {
    if (_masteryTier != null && _tierForDraft(_masteryTier, _input.text, _drafts) == null) {
      setState(() => _masteryTier = null);
    }
    if (_handedSkills.isNotEmpty) {
      final words = _input.text.split(RegExp(r'\s+')).toSet();
      final count = _handedSkills.length;
      _handedSkills.removeWhere((entry) => !words.contains('/${entry.name}'));
      if (count != _handedSkills.length) _updateDraftSkills();
    }
    final hostScope = _draftHostScope.isNotEmpty ? _draftHostScope : ref.read(eduHostScopeProvider);
    _draftStore.save(
      _draftKey,
      _input.text,
      _drafts,
      handedSkills: _handedSkills,
      masteryTierHostScope: hostScope,
      masteryTier: _masteryTier,
    );
  }

  /// Attachments first: setting the text saves both.
  void _showDraft(ChatDraft? draft) {
    final text = draft?.text ?? '';
    _draftHostScope = ref.read(eduHostScopeProvider);
    _drafts = draft?.attachments ?? const [];
    _handedSkills = {...?draft?.handedSkills};
    _masteryTier = _tierForDraft(draft?.masteryTierFor(_draftHostScope), text, _drafts);
    _updateDraftSkills();
    _input.restoreDraft(text);
  }

  void _reportVoice() => _voiceFlag.set(_voice.active);

  void _switchDraft(String? sessionId) {
    final key = sessionId ?? 'new';
    if (key == _draftKey) return;
    _dropPreparedPhoneSkill();
    _fullscreenDraft = false;
    _draftScope = Object();
    _creating = null;
    _syncWait = null;
    _composerToastWait?.cancel();
    if (_voice.active) unawaited(_voice.cancel());
    _mentions.dismiss();
    _dismissedSlashText = null;
    _sendToolbar = null;
    _edges.resetBottom();
    _saveDraft();
    _draftKey = key;
    _spoken = null;
    _editing = false;
    _stepHintOnly = false;
    setState(() => _showDraft(ref.read(draftStoreProvider).drafts[key]));
  }

  /// 没有会话时的错误(建会话失败),会话内的错误走 ChatState.error。
  ChatError? _localError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scheduleInteraction();
    ref.listenManual(currentSessionProvider, (_, _) => _scheduleInteraction());
    _voice = chatVoiceInput(ref, _input, () => mounted);
    _voiceFlag = ref.read(voiceInputActiveProvider.notifier);
    _voice.addListener(_reportVoice);
    _draftKey = ref.read(currentSessionProvider) ?? 'new';
    _draftStore = ref.read(draftStoreProvider.notifier);
    // Start reading what earlier sessions still owe before the first send.
    ref.read(owedSetupsProvider.notifier);
    // Load a saved manual lock before the first lecture is requested.
    if (ref.read(eduEditionProvider)) ref.read(eduBoardExpandPolicyProvider);
    _input.addListener(_updateSlashDraft);
    _showDraft(ref.read(draftStoreProvider).drafts[_draftKey]);
    _input.addListener(_saveDraft);
    ref.listenManual(currentSessionProvider, (_, next) {
      // Another conversation: nothing of this one is read aloud any more.
      ref.read(readAloudProvider.notifier).stop();
      ref.read(eduBoardSplitRequestProvider.notifier).clear();
      ref.read(eduBoardExpandPolicyProvider.notifier).clearPendingBoard();
      ref.read(eduBoardQuickExitPromptProvider.notifier).dismiss();
      _sendingLessons.clear();
      _declinedBoardTurns.clear();
      _boardTurn = null;
      ref.read(eduBoardAutoPromptProvider.notifier).clear();
      ref.read(eduBoardChatRailUnreadProvider.notifier).clear();
      _dismissCornerToast();
      _switchDraft(next);
    });
    // Repointing an SSH profile can keep both the client and the session ID.
    void retireConnection() {
      _dropPreparedPhoneSkill();
      _draftScope = Object();
      _dismissCornerToast();
      _sendingLessons.clear();
      _declinedBoardTurns.clear();
      _boardTurn = null;
      ref.read(eduBoardAutoPromptProvider.notifier).clear();
      // A create failure (and its Host's raw error) belongs to the old client.
      if (_creating != null || _syncWait != null || _sendToolbar != null || _fullscreenDraft || _localError != null) {
        setState(() {
          _fullscreenDraft = false;
          _creating = null;
          _syncWait = null;
          _sendToolbar = null;
          _localError = null;
        });
      }
    }

    ref.listenManual(eduHostScopeProvider, (previous, next) {
      retireConnection();
      if (previous == next) return;
      _draftHostScope = next;
      final nextTier = _tierForDraft(
        ref.read(draftStoreProvider).drafts[_draftKey]?.masteryTierFor(next),
        _input.text,
        _drafts,
      );
      if (_masteryTier != nextTier || _stepHintOnly) {
        setState(() {
          _masteryTier = nextTier;
          _stepHintOnly = false;
        });
      }
    });
    ref.listenManual(activeConnectionProvider.select((c) => c.value?.client), (_, _) => retireConnection());
    // A create, and its failure, belong to their host, and another host may
    // keep the client (an unknown SSH host falls back to this one).
    ref.listenManual(activeHostProvider, (previous, next) {
      if (previous == next) return;
      // A → B → A may coalesce before the derived host scope is read, so
      // rotate the draft scope too to invalidate any in-flight hint restore.
      _draftScope = Object();
      _sprintRevision++;
      _dismissCornerToast();
      if (_creating == null && _localError == null && !_stepHintOnly) return;
      setState(() {
        _creating = null;
        _localError = null;
        _stepHintOnly = false;
      });
    });
    ref.listenManual(eduBoardChatRailCollapsedProvider, (previous, next) {
      if (next && previous != true) _dismissCornerToast();
    });
    ref.listenManual(eduBoardSplitOpenProvider, (previous, next) {
      if (previous != next) _dismissCornerToast();
    });
    // Saved drafts arrive a moment after launch.
    ref.listenManual(draftStoreProvider.select((s) => s.loaded), (_, loaded) {
      if (loaded && _input.text.isEmpty && _drafts.isEmpty && _masteryTier == null) {
        setState(() => _showDraft(ref.read(draftStoreProvider).drafts[_draftKey]));
      }
    });
    // Opening the chat counts as "open" for the balance (throttled to 1/min).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(balanceProvider.notifier).refresh();
      // Asked for from another page before this one was built.
      if (mounted && ref.read(repairDraftProvider) != null) _takeRepairDraft();
      if (mounted && ref.read(composerInsertProvider) != null) {
        _takeComposerInsert();
      }
      if (mounted && ref.read(readyComposeProvider) != null) _takeCompose();
      if (mounted && ref.read(eduEditionProvider) && ref.read(eduPendingStarterLessonProvider) != null) {
        _takePendingStarterLesson();
      }
      if (mounted && ref.read(eduEditionProvider)) {
        _syncAllEduOnboardingMilestones();
      }
    });
  }

  void _markEduOnboardingMilestone(EduFirstDayMilestone milestone) {
    if (!mounted || !ref.read(eduEditionProvider)) return;
    final onboardingState = ref.read(eduOnboardingProvider);
    if (!eduShouldTrackOnboardingMilestones(onboardingState)) return;
    if (onboardingState.profile.completedMilestones.contains(milestone)) return;
    unawaited(ref.read(eduOnboardingProvider.notifier).completeMilestone(milestone));
  }

  void _syncEduOnboardingMilestonesFromLedger(StudyLedger ledger) {
    final hasRealPass = ledger.items.any((item) => item.status == StudyItemStatus.independentPass);
    if (hasRealPass) {
      _markEduOnboardingMilestone(EduFirstDayMilestone.passFirstClosedBook);
    }
  }

  void _syncEduOnboardingMilestonesFromBookshelf(EduBookshelfState bookshelf) {
    final hasMaterial = bookshelf.books.any((book) => book.materials.isNotEmpty);
    if (hasMaterial) {
      _markEduOnboardingMilestone(EduFirstDayMilestone.importOrAskQuestion);
    }
  }

  void _syncAllEduOnboardingMilestones() {
    if (!mounted || !ref.read(eduEditionProvider)) return;
    final onboardingState = ref.read(eduOnboardingProvider);
    if (!eduShouldTrackOnboardingMilestones(onboardingState)) return;
    final ledger = ref.read(studyLedgerProvider).value;
    if (ledger != null) _syncEduOnboardingMilestonesFromLedger(ledger);
    _syncEduOnboardingMilestonesFromBookshelf(ref.read(eduBookshelfProvider));
  }

  void _openStarterLessonBoard(EduOnboardingProfile profile, {EduOnboardingStarterLesson? lesson}) {
    final target = lesson ?? profile.recommendedStarterLesson;
    final doc = parseEduBoard(target.boardJson);
    if (doc != null) {
      _openEduBoard(
        ref.read(currentSessionProvider),
        doc: doc,
        autoStartLecture: profile.voiceLecturingEnabled,
      );
      return;
    }
    _compose(target.promptToTutor, quoteChip: false);
  }

  void _takePendingStarterLesson() {
    if (!mounted || !ref.read(eduEditionProvider)) return;
    final lesson = ref.read(eduPendingStarterLessonProvider.notifier).take();
    if (lesson == null) return;
    _openStarterLessonBoard(ref.read(eduOnboardingProvider).profile, lesson: lesson);
  }

  void _handleFirstDayMilestone(EduFirstDayMilestone milestone, EduOnboardingProfile profile) {
    switch (milestone) {
      case EduFirstDayMilestone.tryInteractiveBoard:
        _openStarterLessonBoard(profile);
      case EduFirstDayMilestone.importOrAskQuestion:
        unawaited(_openMaterialIntake());
      case EduFirstDayMilestone.passFirstClosedBook:
        final due = ref.read(studyLedgerProvider).value?.dueRetestItems().toList() ?? const <StudyLedgerItem>[];
        if (due.isNotEmpty) {
          unawaited(_openDueRetestPrompt());
        } else {
          _openStarterLessonBoard(profile);
        }
    }
  }

  Future<void> _replayEduOnboarding() async {
    final origin = ComposeOrigin.capture(ref);
    final hostScope = ref.read(eduHostScopeProvider);
    EduOnboardingStarterLesson? pendingStarter;
    dismissEditableFocus();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (routeCtx) => EduOnboardingWizard(
          includeWelcomeSandbox: true,
          isReplay: true,
          onLaunchStarterLesson: (lesson) => pendingStarter = lesson,
          onComplete: () => Navigator.of(routeCtx).pop(),
        ),
      ),
    );
    if (!mounted || pendingStarter == null || !ref.read(eduEditionProvider)) return;
    if (!origin.isCurrent(ref) || ref.read(eduHostScopeProvider) != hostScope) return;
    _openStarterLessonBoard(ref.read(eduOnboardingProvider).profile, lesson: pendingStarter);
  }

  void _takeRepairDraft() {
    final text = ref.read(repairDraftProvider.notifier).take();
    if (text == null || !mounted) return;
    ref.read(currentSessionProvider.notifier).select(null);
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _focus.requestFocus();
  }

  /// Skills handed over from 技能: `/name` alone is then a message, never a
  /// command whose name merely starts the same way (a new chat has no skill
  /// list to tell them apart).
  var _handedSkills = <DraftSkill>{};
  Set<String> _catalogSkills = SkillBadgeLabels.all;

  void _updateDraftSkills() {
    final host = ref.read(activeHostProvider);
    _input.updateSkillLabels(
      _handedSkills.isEmpty
          ? _catalogSkills
          : {
              ..._catalogSkills,
              for (final skill in _handedSkills)
                if (skill.host == host) skill.name,
            },
    );
  }

  void _rememberSkill(String name) {
    if (SkillBadgeLabels.all.contains(name)) return;
    _handedSkills.add((host: ref.read(activeHostProvider), name: name));
    _updateDraftSkills();
  }

  /// 技能 › 「在对话里用」/「新对话里用」: the word into that conversation's
  /// composer (null: a new one) at the caret, focused, confirmed above it.
  void _takeComposerInsert() {
    final insert = ref.read(composerInsertProvider.notifier).take();
    if (insert == null || !mounted) return;
    if (insert.phoneSkill case final prepared?) {
      if (!prepared.origin.current(ProviderScope.containerOf(context, listen: false)) ||
          insert.sessionId != prepared.origin.sessionId) {
        unawaited(prepared.discard());
        _composerToast(appL10n.phoneSkillReplaySourceChanged);
        return;
      }
      setState(() {
        _dropPreparedPhoneSkill();
        _preparedPhoneSkill = prepared;
      });
      return;
    }
    if (ref.read(currentSessionProvider) != insert.sessionId) {
      ref.read(currentSessionProvider.notifier).select(insert.sessionId);
    }
    _switchDraft(insert.sessionId);
    if (insert.attachment case final attachment?) {
      if (!_addDrafts([attachment])) return;
    }
    if (insert.skill case final name?) _rememberSkill(name);
    _input.value = insertComposerToken(_input.value, insert.token);
    _saveDraft();
    _revealBoardComposer();
    _focus.requestFocus();
    _composerCornerToast(composerInsertedText);
  }

  ComposerCornerNoticeHandle? _cornerToastHandle;
  int _cornerToastToken = 0;
  VoidCallback? _cornerToastRailListener;
  final _cornerToastHeader = GlobalKey();
  final _cornerToastChatSlot = GlobalKey();

  void _clearCornerToastRailWait() {
    final listener = _cornerToastRailListener;
    if (listener == null) return;
    _cornerToastRailListener = null;
    _railCollapseAnim.removeListener(listener);
  }

  void _dismissCornerToast() {
    _cornerToastToken++;
    _clearCornerToastRailWait();
    _cornerToastHandle?.dismiss();
    _cornerToastHandle = null;
  }

  bool _isSplitRailCollapsed() =>
      _currentSplitCapable &&
      ref.read(eduBoardSplitOpenProvider) &&
      ref.read(eduBoardChatRailCollapsedProvider);

  /// Shows a compact top-right confirmation popup tinted to the active
  /// environment rather than a full-width bottom SnackBar banner.
  void _composerCornerToast(String message) {
    _clearCornerToastRailWait();
    final token = ++_cornerToastToken;
    final scope = _draftScope;
    final origin = ComposeOrigin.capture(ref);
    // A reconnect can keep both the selected client and its draft.
    final mux = ref.read(activeConnectionProvider).value?.client.mux;
    final generation = mux?.generation;
    final readyNumber = mux?.lastReadyGenerationNumber;
    bool generationChanged() =>
        !identical(generation, mux?.generation) || mux?.lastReadyGenerationNumber != readyNumber;
    bool stillValid() =>
        mounted &&
        token == _cornerToastToken &&
        _routeCurrent &&
        (_interactionRoute?.isCurrent ?? true) &&
        identical(scope, _draftScope) &&
        origin.isCurrent(ref) &&
        !generationChanged() &&
        !_isSplitRailCollapsed();

    void scheduleShow({required bool allowRailWait}) {
      WidgetsBinding.instance
        ..addPostFrameCallback((_) {
          if (!stillValid()) return;
          if (_currentSplitCapable && ref.read(eduBoardSplitOpenProvider) && _railCollapseAnim.value > 0.05) {
            if (!allowRailWait) return;
            void onRailTick() {
              if (!stillValid()) {
                _clearCornerToastRailWait();
                return;
              }
              if (_railCollapseAnim.value > 0.05) return;
              _clearCornerToastRailWait();
              scheduleShow(allowRailWait: false);
            }

            _cornerToastRailListener = onRailTick;
            _railCollapseAnim.addListener(onRailTick);
            return;
          }
          final headerContext = _cornerToastHeader.currentContext;
          if (headerContext == null) return;
          final header = headerContext.findRenderObject();
          if (header is! RenderBox || !header.hasSize) return;
          final overlayState = Overlay.maybeOf(context);
          final overlay = overlayState?.context.findRenderObject();
          if (overlay is! RenderBox || !overlay.hasSize) return;
          final slotRender = _cornerToastChatSlot.currentContext?.findRenderObject();
          final slotBox = slotRender is RenderBox && slotRender.hasSize ? slotRender : header;
          final slotLeft = slotBox.localToGlobal(Offset.zero, ancestor: overlay).dx.clamp(0.0, overlay.size.width);
          final slotRight = slotBox
              .localToGlobal(Offset(slotBox.size.width, 0), ancestor: overlay)
              .dx
              .clamp(0.0, overlay.size.width);
          final visibleWidth = slotRight - slotLeft;
          if (visibleWidth < 140.0) return;

          final headerPadding = MediaQuery.maybePaddingOf(headerContext) ?? EdgeInsets.zero;
          final overlayPadding = MediaQuery.maybePaddingOf(overlayState!.context) ?? EdgeInsets.zero;
          // Anchor horizontally to the chat column's measured right edge inside
          // the overlay so wide detail panels and stripped landscape cutouts stay clear.
          final edgeGap = math.max(0.0, overlay.size.width - slotRight);
          final rightInset = math.max(edgeGap + headerPadding.right, overlayPadding.right);
          final usableWidth = math.max(0.0, visibleWidth - headerPadding.left - headerPadding.right);
          final maxPopupWidth = math.max(140.0, math.min(280.0, usableWidth - 32.0));
          final typingTop = ChatChrome.headerHeightOf(context, typing: true) + composerToastGap;
          // The sprint bar can wrap in a narrow rail. Measure the whole header in overlay coordinates.
          final top = ChatChrome.typingOf(context)
              ? typingTop
              : header.localToGlobal(Offset(0, header.size.height), ancestor: overlay).dy + composerToastGap;
          _cornerToastHandle = showComposerCornerToast(
            context,
            message,
            topOffset: top,
            typingTopOffset: typingTop,
            rightOffset: rightInset + 16.0,
            maxWidth: maxPopupWidth,
            theme: Theme.of(headerContext),
            dismissOn: mux?.states.where((_) => generationChanged()),
          );
        })
        ..ensureVisualUpdate();
    }

    scheduleShow(allowRailWait: true);
  }

  /// A toast about the composer (a fork's 「返回原对话」, an inserted skill): above
  /// it, once the frame has laid out whatever just went into it (编辑后重发's text)
  /// and the capsule has finished growing to it.
  void _composerToast(String message, {String? actionLabel, VoidCallback? onAction}) {
    void show() {
      if (!mounted) return;
      showComposerToast(
        context,
        message,
        composerHeight: _edges.veilHeight.value + ChatLayout.overlap,
        actionLabel: actionLabel,
        onAction: onAction,
      );
    }

    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted) return;
        _composerToastWait?.cancel();
        // A composer that has just been focused is still opening.
        final opening = _composerOpens(context) && _focus.hasFocus;
        _composerToastWait = Timer(AppMotion.of(context, opening ? AppMotion.emphasized : AppMotion.quick), show);
      })
      ..ensureVisualUpdate();
  }

  Timer? _composerToastWait;

  /// A phone's composer opens into two rows while typing. A window too short for the
  /// extra row keeps it on one: the model is on the side panel's 信息 there.
  bool _composerOpens(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return size.width < WindowClass.mediumMin && size.height >= WindowClass.compactHeight;
  }

  @override
  void dispose() {
    _dismissCornerToast();
    _toTop?.dispose();
    _sprintTimer?.cancel();
    _sprintTimer = null;
    _splitAnim.dispose();
    _railCollapseAnim.dispose();
    _railPeekDelayTimer?.cancel();
    _railPeekDelayTimer = null;
    _railPeekAnim.dispose();
    _dropPreparedPhoneSkill();
    WidgetsBinding.instance.removeObserver(this);
    _endInteraction?.call();
    _endInteraction = null;
    _draftScope = Object();
    _creating = null;
    _syncWait = null;
    _composerToastWait?.cancel();
    _input.removeListener(_updateSlashDraft);
    _slashDraft.dispose();
    _input.removeListener(_saveDraft);
    _mentions.dispose();
    _voice.removeListener(_reportVoice);
    _voice.dispose();
    // The page is gone, and its dictation with it.
    final flag = _voiceFlag;
    scheduleMicrotask(() => flag.set(false));
    _input.dispose();
    _focus.dispose();
    _edges.dispose();
    super.dispose();
  }

  /// The open session, or a new one (create → select → apply the model picked
  /// on the new-chat screen). Null when it could not be created.
  /// [onCreated]: the session this call made, once it is selected, even when its
  /// picks then fail to apply and null comes back.
  Future<String?> _ensureSession({required bool Function() isCurrent, void Function(String id)? onCreated}) async {
    if (!isCurrent()) return null;
    final current = ref.read(currentSessionProvider);
    if (current != null) {
      // A session made on the new-chat screen may still owe its picks (a
      // failed apply, kept across screens and restarts): settle them first.
      // (The saved ones are read when this screen starts, long before a send.)
      final host = ref.read(activeHostProvider);
      final owed = ref.read(owedSetupsProvider.notifier).of(host, current);
      if (owed != null && !await _applyOwedSetup(host, current, owed, isCurrent)) return null;
      return current;
    }
    if (_creating != null) return null;
    final origin = ComposeOrigin.capture(ref);
    final host = origin.host;
    final pendingFolder = ref.read(pendingSessionFolderProvider);
    // What the chips show is what the session gets: a pick the Host no
    // longer offers falls back to the default, a Host default not offered
    // (hidden, or gone with its plugin) to the offered one. It goes with the
    // create itself: a Host default that is gone would fail that first.
    final presets = ref.read(agentPresetsProvider).value;
    final picked = ref.read(pendingNewChatModesProvider).preset;
    final preset = newChatPresetToApply(presets, picked);
    final hostScope = ref.read(eduHostScopeProvider);
    final attempt = Object();
    bool ownsCreation() => identical(_creating, attempt) && _matchesHostScope(hostScope) && isCurrent();
    // A second select(null) retires this draft even though the key stays 'new'.
    // Only check the original selection until we select the created session ourselves.
    bool ownsNewChat() => ownsCreation() && origin.isCurrent(ref);
    setState(() {
      _creating = attempt;
      _localError = null;
    });
    try {
      final String sessionId;
      try {
        sessionId = await SessionsController.withCreateCurrentCheck(
          ownsNewChat,
          () => ref
              .read(sessionsProvider.notifier)
              .create(
                agentPreset: preset,
                onPresetFallback: (missing, used) {
                  if (!ownsNewChat()) return;
                  final name = presets?.where((p) => p.id == used).firstOrNull?.name ?? used;
                  _toast(
                    missing == null
                        ? appL10n.chatPresetFallbackNoDefault(name)
                        : appL10n.chatPresetFallback(missing, name),
                  );
                },
              ),
        );
      } catch (e) {
        if (ownsNewChat()) {
          // Like a failed send: the kind and Host code only, never its message.
          appErrorLog.record(
            AppErrorSource.session,
            'chat_create_failure host=${host.kind.name} category=${chatFailureCategory(e)}${chatFailureCode(e)}',
            StackTrace.empty,
          );
          setState(() => _localError = chatError(e, action: appL10n.chatCreateFailed));
        }
        return null;
      }
      // A completed create may outlive its page, client or new-chat draft.
      // Check before any selection, migration, deletion or model side effect.
      if (!ownsNewChat() || _draftKey != 'new') return null;
      if (ref.read(pendingSessionFolderProvider) != pendingFolder) return null;
      if (pendingFolder != null) {
        await ref
            .read(drawerViewProvider.notifier)
            .moveSessions(
              [sessionId],
              pendingFolder,
              isCurrent: () => ownsNewChat() && ref.read(pendingSessionFolderProvider) == pendingFolder,
            );
        if (!ownsNewChat() || ref.read(pendingSessionFolderProvider) != pendingFolder) return null;
      }
      // Picked again while the session was being made: switched to after,
      // as any pick was before it went with the create.
      final repicked = ref.read(pendingNewChatModesProvider).preset;
      final latest = ref.read(agentPresetsProvider).value;
      final setup = OwedSetup(
        preset: repicked == picked
            ? null
            : newChatPresetToApply(latest, repicked) ?? defaultPreset(newChatPresets(latest))?.id,
        permission: newChatPermissionToApply(
          ref.read(permissionStateProvider(null)).value,
          ref.read(pendingNewChatModesProvider).permission,
        ),
        model: ref.read(pendingModelProvider),
      );
      _draftKey = sessionId;
      _saveDraft();
      if (!ownsCreation() || _draftKey != sessionId) return null;
      ref.read(eduSprintControllerProvider.notifier).bindNewSession(sessionId);
      ref.read(currentSessionProvider.notifier).select(sessionId);
      if (!ownsCreation() || _draftKey != sessionId || ref.read(currentSessionProvider) != sessionId) return null;
      onCreated?.call(sessionId);
      ref.read(composerQuoteProvider.notifier).move('new', sessionId);
      ref.read(generateModeProvider.notifier).move('new', sessionId);
      if (!ownsCreation() || _draftKey != sessionId) return null;
      _draftStore.clear('new');
      if (preset != null || !setup.isEmpty) {
        if (!ownsCreation()) return null;
        // The picks move to the session: the preset came with it, the rest
        // owed until the Host confirms each.
        ref.read(pendingNewChatModesProvider.notifier).clear();
        ref.read(pendingModelProvider.notifier).select(null);
      }
      if (!setup.isEmpty) {
        ref.read(owedSetupsProvider.notifier).put(host, sessionId, setup);
        if (!ownsCreation()) return null;
        if (!await _applyOwedSetup(host, sessionId, setup, ownsCreation)) return null;
      }
      if (!ownsCreation() || _draftKey != sessionId || ref.read(currentSessionProvider) != sessionId) return null;
      return sessionId;
    } finally {
      if (mounted && identical(_creating, attempt)) setState(() => _creating = null);
    }
  }

  /// Applies what [sessionId] still owes from the new-chat screen before its
  /// first prompt: the preset first (it may bring its own defaults), then the
  /// permission and model picks on top. Each pick stays owed (owedSetupsProvider,
  /// across screens and restarts) until the Host confirms it, and is retried
  /// on the next send: the message must not go out under a setup the person
  /// did not choose.
  Future<bool> _applyOwedSetup(HostRef host, String sessionId, OwedSetup owed, bool Function() isCurrent) async {
    if (_applyingSetup != null) return false;
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) return false;
    // What the Host confirms is recorded even if this screen goes meanwhile.
    final container = ProviderScope.containerOf(context, listen: false);
    final setups = ref.read(owedSetupsProvider.notifier);
    final attempt = Object();
    _applyingSetup = attempt;
    bool current() => identical(_applyingSetup, attempt) && mounted && isCurrent();
    try {
      if (owed.preset case final preset?) {
        await client.selectAgentPreset(sessionId, preset);
        setups.settled(host, sessionId, preset: preset);
        if (!current()) return false;
      }
      if (owed.permission case final permission?) {
        final CommandResult result;
        try {
          result = await client.setPermissionPreset(sessionId, permission);
        } finally {
          container.invalidate(permissionStateProvider(sessionId));
        }
        if (!result.success) throw DshRemoteException('permission', result.text ?? permission);
        setups.settled(host, sessionId, permission: permission);
        if (!current()) return false;
      }
      if (owed.model case final model?) {
        // setModel says itself what went wrong.
        if (!await ref.read(chatProvider(sessionId).notifier).setModel(model)) return false;
        setups.settled(host, sessionId, model: model);
        if (!current()) return false;
      }
      return true;
    } catch (e) {
      // The session exists by now, so the new-chat error slot is gone: say it
      // where the person is looking. The message stays in the composer.
      if (current()) _toast(chatErrorText(e, action: appL10n.viewNewChatModesFailed));
      return false;
    } finally {
      if (identical(_applyingSetup, attempt)) _applyingSetup = null;
    }
  }

  Future<void> _send({SendMode mode = SendMode.now}) async {
    _dismissSendToolbar();
    // The `@` picker is open on a typed name: sending picks its marked row.
    if (_mentions.pickHighlighted()) return;
    final typed = _input.text.trim();
    final drafts = _drafts;
    final masteryTier = _masteryTier;
    final stepHintOnly = _stepHintOnly;
    if ((typed.isEmpty && drafts.isEmpty) || _creating != null || _syncWait != null) return;
    // Generation mode: an ordinary message whose first line is the
    // parameter header (media-generation §8, revision of 2026-10-28).
    final generate = ref.read(generateModeProvider).byKey[_draftKey];
    if (generate != null && !_generateReady(generate, typed, drafts)) return;
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) return;
    final generation = client.mux.generation;
    final scope = _draftScope;
    final hostScope = ref.read(eduHostScopeProvider);
    bool ownsDraft() =>
        _matchesHostScope(hostScope) && identical(_draftScope, scope) && _sameConnection(client, generation);
    // 引用追问: the passage above the composer goes in front, as a quote.
    final quote = ref.read(composerQuoteProvider)[_draftKey];
    final asked = quote == null ? typed : withQuote(quote, typed);
    // The header grammar refuses what it can't carry (§4.6.4): nothing goes.
    final written = generate?.tryMessage(asked);
    if (written != null && written.text == null) {
      _toast(switch (written.code) {
        GenerateHeaderCode.missingPrompt => appL10n.mediaNoDescription,
        GenerateHeaderCode.tooLong => appL10n.mediaDescriptionTooLong,
        _ => appL10n.mediaErrorGeneric,
      });
      return;
    }
    final text = written?.text ?? asked;

    // With attachments or a quote the line is a message, even if it starts
    // with "/".
    if (drafts.isEmpty && quote == null && generate == null) {
      final input = parseSlashInput(text);
      // A bare "/": the palette is open, the person picks a row.
      if (input != null && !input.hasArgs && input.token.isEmpty) return;
      final slash = _slashFor(text);
      if (slash != null) {
        final (command, line, picked) = slash;
        if (picked) {
          _pick(command, atCaret: false);
        } else {
          await _runSlash(command, line);
        }
        return;
      }
    }

    final sessionId = await _ensureSession(isCurrent: ownsDraft);
    if (sessionId == null || !ownsDraft() || _draftKey != sessionId) return;
    final chat = ref.read(chatProvider(sessionId).notifier);
    if (!ref.read(chatProvider(sessionId)).controlReady) {
      if (mode == SendMode.interrupt) return;
      // session/create can finish before its first follow snapshot. Keep
      // the draft visible while waiting; a timeout must not eat the message.
      final wait = Object();
      bool current() => identical(_syncWait, wait) && _draftKey == sessionId && ownsDraft();
      setState(() => _syncWait = wait);
      try {
        final ready = await chat.waitForSync(isCurrent: current);
        if (!ready ||
            !current() ||
            _input.text.trim() != typed ||
            !identical(_drafts, drafts) ||
            _masteryTier != masteryTier ||
            _stepHintOnly != stepHintOnly ||
            ref.read(composerQuoteProvider)[sessionId] != quote) {
          return;
        }
      } finally {
        if (mounted && identical(_syncWait, wait)) setState(() => _syncWait = null);
      }
    }
    // Creation/model application can also await while the composer is edited,
    // even when the session's baseline is already available on return.
    if (!ownsDraft() ||
        _draftKey != sessionId ||
        _input.text.trim() != typed ||
        !identical(_drafts, drafts) ||
        _masteryTier != masteryTier ||
        _stepHintOnly != stepHintOnly ||
        ref.read(composerQuoteProvider)[sessionId] != quote) {
      return;
    }
    final handedSkills = _handedSkills;
    _handedSkills = {};
    setState(() {
      _drafts = const [];
      _masteryTier = null;
      _stepHintOnly = false;
    });
    // A new message: the reply being read aloud is old news.
    ref.read(readAloudProvider.notifier).stop();
    if (ref.read(eduEditionProvider)) {
      ref.read(eduBoardExpandPolicyProvider.notifier).onUserSentMessage();
    }
    _input.clear();
    _updateDraftSkills();
    // An already empty field does not notify, and the saved draft still holds the attachments.
    _saveDraft();
    ref.read(composerQuoteProvider.notifier).clear(sessionId);

    // One open question and nothing else waiting: the text is its answer
    // (a steer would wait behind the question).
    final current = ref.read(chatProvider(sessionId));
    final sendSequence = ++_promptSendSequence;
    final bool ok;
    var countsAsStudyQuestion = false;
    if (current.singleQuestion case final request?
        when drafts.isEmpty &&
            quote == null &&
            generate == null &&
            mode == SendMode.now &&
            current.openApproval == null) {
      ok = await chat.answer(request, [QuestionAnswer(request.questions.single.id, custom: text)]);
    } else {
      final edu =
          ref.read(eduEditionProvider) && widget.back == null && ref.read(subagentParentProvider(sessionId)) == null;
      final detected = edu && generate == null
          ? detectEduLearningIntent(
              typed,
              hasAttachments: drafts.isNotEmpty,
              attachmentNames: [for (final d in drafts) d.name],
              quotedText: quote,
            )
          : EduLearningIntent.none;
      countsAsStudyQuestion =
          edu &&
          generate == null &&
          eduCountsAsStudySubmission(
            typed,
            hasAttachments: drafts.isNotEmpty,
            handedSkillNames: handedSkills.map((s) => s.name),
          );
      // A quote or @file usually asks about existing work, not a new lesson.
      final intent =
          detected.isLearning &&
              detected.kind != EduLearningKind.whiteboard &&
              (quote != null || parseMessageMentions(typed).isNotEmpty)
          ? EduLearningIntent.none
          : detected;
      // A bare upload is not by itself a request to solve the exercise.
      final lecture = intent.isLearning && intent.kind != EduLearningKind.uploadStudy;
      final activeMasteryTier = edu && generate == null ? _tierForDraft(masteryTier, typed, drafts) : null;
      final message = composeEduOutgoingMessage(
        text,
        boardTeachingNote: lecture ? eduBoardTeachingNote : null,
        masteryTier: activeMasteryTier,
        stepHintOnly: edu && generate == null && stepHintOnly,
      );
      final declined = edu && !intent.isLearning && explicitlyDeclinesEduBoard(typed);
      final turn = intent.isLearning || declined ? EduBoardTurn(message, current) : null;
      void accept() {
        if (!edu ||
            sendSequence <= _lastAcceptedPromptSend ||
            !ownsDraft() ||
            ref.read(currentSessionProvider) != sessionId ||
            !ref.read(eduEditionProvider)) {
          return;
        }
        _lastAcceptedPromptSend = sendSequence;
        final prompt = ref.read(eduBoardAutoPromptProvider.notifier);
        if (mode == SendMode.now && !current.running && current.pending.isEmpty) _declinedBoardTurns.clear();
        if (declined && turn != null) _declinedBoardTurns.add(turn);
        if (turn == null || declined || ref.read(eduBoardSplitOpenProvider)) {
          prompt.clear();
          return;
        }
        // Closing a previous draft later (even after withdrawal) must not
        // reintroduce it through the ordinary auto-expand path.
        for (final item in current.items.whereType<AssistantChatItem>()) {
          if (!item.streaming || !item.text.contains('dsh-board')) continue;
          final earlier = _messageBoard(sessionId, item);
          if (earlier != null) _seenBoardDocIds.add(earlier.doc.id);
        }
        _boardTurn = turn;
        prompt.startPrompt(sessionId: sessionId, topic: intent.topic, splitCapable: _currentSplitCapable);
        final policy = ref.read(eduBoardExpandPolicyProvider);
        if (intent.kind == EduLearningKind.whiteboard &&
            policy.loaded &&
            policy.policy != EduBoardExpandPolicy.manualLocked) {
          prompt.chooseOpenBoard();
        }
      }

      // Listen before dispatch, but only replace a prompt on a receipt or its own echo.
      if (turn != null) _sendingLessons[turn] = accept;
      ok = await _sendVersionPrompt(
        chat,
        sessionId,
        message,
        client,
        attachments: drafts,
        mode: mode,
        onRequestId: turn == null ? null : (id) => turn.requestId = id,
      );
      final awaitingReceipt = turn == null || _sendingLessons.remove(turn) != null;
      if (ok && awaitingReceipt) accept();
      // A generation request, counted on top of its turn.
      if (ok && generate != null && ownsDraft()) ref.read(usageStatsProvider.notifier).count(UsageCount.gen);
    }
    // The send sound once it has really gone: not for a slash command, an @ pick, or a failed send.
    if (ok && ownsDraft()) {
      Feel.cue(Cue.send);
      if (countsAsStudyQuestion) {
        _markEduOnboardingMilestone(EduFirstDayMilestone.importOrAskQuestion);
      }
    }
    if (!ok && _sameHost(client, hostScope)) {
      _giveBack(
        sessionId,
        typed,
        drafts,
        hostScope: hostScope,
        quote: quote,
        handedSkills: handedSkills,
        masteryTier: masteryTier,
        stepHintOnly: stepHintOnly && identical(_draftScope, scope) && sendSequence == _promptSendSequence,
      );
    }
  }

  // A failed send belongs to the Host that accepted it. The controller may
  // retire its continuation after reconnect; do not restore its draft into a
  // replacement Host merely because it uses the same session id.
  bool _sameConnection(DshClient client, MuxGeneration? generation) =>
      mounted &&
      identical(ref.read(activeConnectionProvider).value?.client, client) &&
      identical(client.mux.generation, generation);

  /// A send that did not go out (`send` is false only then) comes back on the Host that had
  /// it, over a reconnect too (#1416); never into a replacement Host.
  bool _sameHost(DshClient client, String scope) =>
      _matchesHostScope(scope) && identical(ref.read(activeConnectionProvider).value?.client, client);

  bool _matchesHostScope(String scope) => mounted && ref.read(eduHostScopeProvider) == scope;

  bool _ownsComposer(String scope, String? sessionId) =>
      _matchesHostScope(scope) && ref.read(currentSessionProvider) == sessionId;

  /// 没发出去:把字、附件和引用还给那个对话(用户还没开始打新的才还)。
  void _giveBack(
    String sessionId,
    String text,
    List<DraftAttachment> attachments, {
    required String hostScope,
    String? quote,
    Set<DraftSkill> handedSkills = const {},
    EduMasteryTier? masteryTier,
    bool stepHintOnly = false,
  }) {
    final quotes = ref.read(composerQuoteProvider.notifier);
    if (quote != null && ref.read(composerQuoteProvider)[sessionId] == null) {
      quotes.set(sessionId, quote);
    }
    if (!_matchesHostScope(hostScope)) return;
    if (_draftKey != sessionId) {
      // Moved on to another conversation: back into its own draft.
      if (ref.read(draftStoreProvider).drafts[sessionId]?.hasContentFor(hostScope) != true) {
        _draftStore.save(
          sessionId,
          text,
          attachments,
          handedSkills: handedSkills,
          masteryTierHostScope: hostScope,
          masteryTier: masteryTier,
        );
      }
      return;
    }
    if (stepHintOnly && _input.text.isEmpty && _drafts.isEmpty) {
      setState(() => _stepHintOnly = true);
    }
    if (_drafts.isEmpty) setState(() => _drafts = attachments);
    if (_masteryTier == null && masteryTier != null && _input.text.isEmpty) {
      setState(() {
        _draftHostScope = hostScope;
        _masteryTier = masteryTier;
      });
    }
    if (_input.text.isEmpty) {
      _handedSkills = {...handedSkills};
      _updateDraftSkills();
      _input.restoreDraft(text);
    }
    _saveDraft();
  }

  Future<bool> _sendVersionPrompt(
    ChatController chat,
    String sessionId,
    String text,
    DshClient client, {
    required List<DraftAttachment> attachments,
    SendMode mode = SendMode.now,
    ValueChanged<String>? onRequestId,
  }) async {
    final host = ref.read(activeHostProvider);
    final index = ref.read(replyVersionsProvider).value;
    String? requestId;
    Future<bool> captureRequest(String id) async {
      requestId = id;
      onRequestId?.call(id);
      return true;
    }

    if (index == null || index.host != host || !index.needsPrompt(sessionId)) {
      return chat.send(
        text,
        attachments: attachments,
        mode: mode,
        beforeDeliver: onRequestId == null ? null : captureRequest,
      );
    }
    final container = ProviderScope.containerOf(context, listen: false);
    final versions = ref.read(replyVersionsProvider.notifier);
    final sent = await chat.send(text, attachments: attachments, mode: mode, beforeDeliver: captureRequest);
    final dispatched = requestId;
    if (dispatched != null && (sent || chat.awaitingPromptOutcome(dispatched))) {
      unawaited(_bindVersionPrompt(container, versions, host, client, sessionId, dispatched));
    }
    return sent;
  }

  Future<void> _bindVersionPrompt(
    ProviderContainer container,
    ReplyVersionsController versions,
    HostRef host,
    DshClient client,
    String sessionId,
    String requestId,
  ) async {
    final seq = await waitForForkPrompt(container, sessionId: sessionId, requestId: requestId, client: client);
    if (seq == null) return;
    try {
      if (container.read(activeHostProvider) != host) return;
    } on StateError {
      // The scope closed after the receipt arrived.
      return;
    }
    await versions.bindChildPrompt(host, sessionId, seq);
  }

  /// Send the original prompt in the new version. A failed send keeps its
  /// draft; [send] false only puts it there.
  Future<void> _resend(
    String hostScope,
    String sessionId,
    String text,
    List<DraftAttachment> images, {
    bool send = true,
  }) async {
    if (!_matchesHostScope(hostScope)) return;
    final scope = _draftScope;
    if (send) {
      final client = ref.read(activeConnectionProvider).value?.client;
      if (client == null) return;
      final chat = ref.read(chatProvider(sessionId).notifier);
      final ok = await _sendVersionPrompt(chat, sessionId, text, client, attachments: images);
      if (ok || !_sameHost(client, hostScope)) return;
    }
    final (:quote, :body) = splitQuote(withoutAppNotes(text));
    final quickRef = isEduQuickReferencePrompt(body);
    final masteryTier = quickRef ? null : extractEduMasteryTierFromPrompt(text);
    _giveBack(
      sessionId,
      body,
      images,
      hostScope: hostScope,
      quote: quote,
      masteryTier: masteryTier,
      stepHintOnly: !quickRef && identical(scope, _draftScope) && hasEduStepHintOnlyNote(text),
    );
  }

  /// A selection sheet or board route can survive switching conversations.
  void _quote(String hostScope, String? sessionId, String passage) {
    if (!_ownsComposer(hostScope, sessionId)) return;
    if (sessionId == null) {
      _compose(passage, quoteChip: false);
      return;
    }
    ref.read(composerQuoteProvider.notifier).set(sessionId, passage);
    _focus.requestFocus();
  }

  void _applyEduSelectionPlan(String hostScope, String sessionId, EduSelectionDraftPlan? plan) {
    if (plan == null || !_ownsComposer(hostScope, sessionId)) return;
    ref.read(composerQuoteProvider.notifier).set(sessionId, plan.quote);
    if (plan.skillName case final skill?) _rememberSkill(skill);
    if (_draftKey == sessionId && plan.draftValue.text != _input.text) {
      _input.restoreDraft(plan.draftValue.text);
      if (plan.draftValue.selection.isValid) {
        _input.selection = plan.draftValue.selection;
      }
      _saveDraft();
    }
    _focus.requestFocus();
  }

  CallConversation _eduBoardCallFactory({String? sessionId}) {
    final host = ref.read(activeHostProvider);
    final container = ProviderScope.containerOf(context, listen: false);
    var pinned = sessionId ?? ref.read(currentSessionProvider);
    return ChatCallConversation(container, () async {
      if (!mounted || ref.read(activeHostProvider) != host) return null;
      final id = pinned;
      if (id != null) return id;
      String? created;
      final made = await _ensureSession(isCurrent: () => mounted, onCreated: (newId) => created = newId);
      pinned = made ?? created;
      return made;
    });
  }

  EduBoardFollowUpHandler _followUpFor(String? sessionId) {
    final origin = ComposeOrigin.capture(ref);
    final host = ref.read(eduHostScopeProvider);
    return (request) async {
      if (!mounted || !origin.isCurrent(ref) || sessionId != origin.sessionId || ref.read(eduHostScopeProvider) != host) {
        return false;
      }
      return _sendEduBoardFollowUp(request, sessionId, host);
    };
  }

  Future<bool> _sendEduBoardFollowUp(EduBoardFollowUpRequest request, String? sessionId, String host) async {
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) return false;
    final generation = client.mux.generation;
    final scope = _draftScope;
    bool ownsDraft() => mounted && identical(_draftScope, scope) && _sameConnection(client, generation);

    final targetSessionId = sessionId ?? await _ensureSession(isCurrent: ownsDraft);
    bool current() => ownsDraft() && ref.read(currentSessionProvider) == targetSessionId && ref.read(eduHostScopeProvider) == host;
    if (targetSessionId == null || !current()) return false;

    final chat = ref.read(chatProvider(targetSessionId).notifier);
    if (!ref.read(chatProvider(targetSessionId)).controlReady) {
      final ready = await chat.waitForSync(isCurrent: current);
      if (!ready || !current()) return false;
    }

    ref.read(readAloudProvider.notifier).stop();
    final payload = buildEduBoardFollowUpPayload(
      steps: request.steps,
      regionLabel: request.regionLabel,
      question: request.question,
    );
    final wireMessage = '${payload.visibleMessage}\n${appNote(payload.modelNote)}';
    final ok = await _sendVersionPrompt(
      chat,
      targetSessionId,
      wireMessage,
      client,
      attachments: const [],
    );
    if (ok) Feel.cue(Cue.send);
    return ok;
  }

  void _revealBoardComposer() {
    if (_currentSplitCapable && ref.read(eduBoardSplitOpenProvider)) {
      ref.read(eduBoardChatRailCollapsedProvider.notifier).set(false);
    }
  }

  void _injectInkVision(String hostScope, String? sessionId, DraftAttachment snapshot, String prompt) {
    if (!_ownsComposer(hostScope, sessionId)) return;
    if (!_addDrafts([snapshot])) return;
    _revealBoardComposer();
    _compose(prompt, quoteChip: false);
    _composerToast('已截取手写板书附到输入框，核对后点击发送');
  }

  bool Function() _materialOwner(ComposeOrigin origin) {
    final scope = _draftScope;
    final client = ref.read(activeConnectionProvider).value?.client;
    final generation = client?.mux.generation;
    final readyNumber = client?.mux.lastReadyGenerationNumber;
    return () =>
        mounted &&
        identical(scope, _draftScope) &&
        origin.isCurrent(ref) &&
        identical(ref.read(activeConnectionProvider).value?.client, client) &&
        identical(client?.mux.generation, generation) &&
        client?.mux.lastReadyGenerationNumber == readyNumber;
  }

  DesktopDropScope _captureMaterialDrop() {
    final current = _materialOwner(ComposeOrigin.capture(ref));
    final stillIdle = ref.read(eduMaterialIntakeGuardProvider).captureIdle();
    final drafts = _drafts;
    return (
      heldBytes: totalAttachmentBytes(drafts),
      isCurrent: () =>
          current() &&
          stillIdle() &&
          identical(drafts, _drafts) &&
          ref.read(currentSessionProvider) == null &&
          ref.read(activeConnectionProvider).value?.hasDsh == true,
    );
  }

  Future<void> _openMaterialIntake({({String name, Uint8List bytes})? initialFile}) =>
      ref.read(eduMaterialIntakeGuardProvider).run(() => _runMaterialIntake(initialFile));

  Future<void> _runMaterialIntake(({String name, Uint8List bytes})? initialFile) async {
    final origin = ComposeOrigin.capture(ref);
    final current = _materialOwner(origin);
    try {
      await ref.read(eduBookshelfProvider.notifier).ready;
    } on EduBookshelfReadException {
      if (current()) _composerToast('书架暂时无法读取，请稍后重试');
      return;
    }
    if (!mounted || !current() || !isForegroundRoute(context)) return;
    final bookshelfState = ref.read(eduBookshelfProvider);
    final ledger = ref.read(studyLedgerProvider).value ?? StudyLedger.empty;
    final existingSubjects = bookshelfState.selectableSubjectNames(ledger.subjects.map((s) => s.name));

    final picker = ref.read(attachmentPickerProvider);
    final result = await showEduMaterialIntakeSheet(
      context,
      existingSubjects: existingSubjects,
      initialFile: initialFile,
      onAnalyzePreview: (name, bytes, text) async => previewEduIntakeMaterial(name, bytes, text),
      onPickFile: () => pickEduIntakeFile(picker, heldBytes: totalAttachmentBytes(_drafts)),
      onPickPhoto: () => pickEduIntakePhoto(context, picker),
    );
    if (result == null || !current()) return;

    if (!result.hasMaterial || result.mode == EduIntakeMode.createSubjectOnly) {
      final bookshelf = ref.read(eduBookshelfProvider.notifier);
      final book = await bookshelf.ensureSubject(result.subject.trim());
      if (!current()) return;
      await bookshelf.setActiveSubject(book.id);
      if (current()) _composerToast('已新建科目「${book.name}」');
      return;
    }

    final analyzed = EduMaterialIntakePipeline.analyze(
      fileName: result.sourceName,
      bytes: result.imageBytes,
      rawText: result.rawText,
    );

    EduMaterialRecord? savedMaterial;
    try {
      savedMaterial = await EduMaterialIntakePipeline.persistToBookshelf(
        bookshelf: ref.read(eduBookshelfProvider.notifier),
        subjectName: result.subject,
        analyzed: analyzed,
      );
      if (!current()) return;
      final book = ref.read(eduBookshelfProvider).bookByNameOrLedgerSubject(result.subject);
      if (book != null) {
        await ref.read(eduBookshelfProvider.notifier).setActiveSubject(book.id);
      }
    } on Object {
      // Best-effort offline persistence when filesystem is unavailable.
    }
    if (!current()) return;
    final request = buildEduIntakeRequest(
      result,
      analyzed,
      origin: origin,
      subject: ref.read(eduBookshelfProvider).ledgerSubjectForName(result.subject),
      savedMaterial: savedMaterial,
    );
    if (savedMaterial != null) {
      _markEduOnboardingMilestone(EduFirstDayMilestone.importOrAskQuestion);
    }
    if (request != null) _applyCompose(request);
  }

  bool _submitHomeBoardTopic(String rawTopic) {
    final topic = rawTopic.trim();
    if (topic.isEmpty ||
        !mounted ||
        ref.read(currentSessionProvider) != null ||
        _draftKey != 'new' ||
        ref.read(activeConnectionProvider).value?.hasDsh != true) {
      return false;
    }
    final store = ref.read(draftStoreProvider);
    if (_creating != null || _syncWait != null || ref.read(eduMaterialIntakeGuardProvider).busy || !store.loaded) {
      _composerToast('正在处理上一项操作，请稍后再开始白板讲解');
      return false;
    }
    if (_voice.active || ref.read(generateModeProvider).byKey[_draftKey] != null) {
      _composerToast(_voice.active ? '请先结束语音输入，再开始白板讲解' : '请先退出底部输入框的生成模式，再开始白板讲解');
      return false;
    }
    if (_stepHintOnly) {
      _composerToast('请先退出解题提示模式，再开始白板讲解');
      return false;
    }
    if (_input.text.isNotEmpty ||
        _drafts.isNotEmpty ||
        _masteryTier != null ||
        store.drafts[_draftKey]?.hasContentFor(_draftHostScope) == true ||
        ref.read(composerQuoteProvider)[_draftKey] != null) {
      _composerToast('请先发送或清空底部草稿、附件和引用，再开始白板讲解');
      return false;
    }
    final onboardingState = ref.read(eduOnboardingProvider);
    final prompt = eduDeskPromptWithTutorStyle('【白板分步精讲】$topic', onboardingState);
    _compose(prompt, quoteChip: false, focus: false);
    unawaited(_send());
    return true;
  }

  void _toggleStepHintMode() {
    Feel.tick();
    final enabling = !_stepHintOnly;
    setState(() => _stepHintOnly = enabling);
    if (enabling) _focus.requestFocus();
  }

  Future<void> _openSourceSearch() async {
    final hostScope = ref.read(eduHostScopeProvider);
    try {
      await ref.read(eduBookshelfProvider.notifier).ready;
    } on EduBookshelfReadException {
      // Proceed with whatever bookshelf state is already loaded in memory.
    }
    if (!mounted || ref.read(eduHostScopeProvider) != hostScope) return;
    final bookshelf = ref.read(eduBookshelfProvider);
    await showEduSourceSearchSheet(
      context,
      bookshelf: bookshelf,
      initialSubjectId: bookshelf.activeSubjectId,
      onImportMaterial: () => unawaited(_openMaterialIntake()),
      onOpenHit: (hit, query) => showEduMaterialSourceViewer(
        context,
        ref,
        hit.book,
        hit.material,
        highlightQuery: query,
        targetPageNumber: hit.pageNumber,
        targetPageLabel: hit.pageLabel,
      ),
    );
  }

  Future<void> _resumeDeskItem(StudyLedgerItem item) => openEduLedgerItemNative(context, ref, item);

  void _openDeskSubject(String subjectId) {
    final bookshelf = ref.read(eduBookshelfProvider);
    final book = bookshelf.bookById(subjectId);
    if (book != null) {
      unawaited(ref.read(eduBookshelfProvider.notifier).setActiveSubject(book.id));
      ref.read(eduBookshelfFocusSubjectProvider.notifier).focus(book.id);
    } else {
      ref.read(eduBookshelfFocusSubjectProvider.notifier).focus(subjectId);
    }
    final layout = AdaptiveChrome.layoutOf(context);
    if (layout?.left != LeftPane.sidebar) {
      widget.onOpenDrawer?.call();
    }
  }

  Future<void> _openDueRetestPrompt() async {
    final ledger = ref.read(studyLedgerProvider).value ?? StudyLedger.empty;
    final due = ledger.dueRetestItems().toList();
    final target = due.isNotEmpty ? due : ledger.pendingItems.toList();
    await showNativeLedgerRetest(context, ref, target);
  }

  bool Function() _captureSprintDraft({Object? runningQueue}) {
    final revision = ++_sprintRevision;
    final origin = ComposeOrigin.capture(ref);
    final scope = _draftScope;
    final host = ref.read(eduHostScopeProvider);
    final client = ref.read(activeConnectionProvider).value?.client;
    final generation = client?.mux.generation;
    final readyNumber = client?.mux.lastReadyGenerationNumber;
    final text = _input.text;
    final drafts = _drafts;
    return () =>
        mounted &&
        _sprintRevision == revision &&
        identical(_draftScope, scope) &&
        origin.isCurrent(ref) &&
        ref.read(eduHostScopeProvider) == host &&
        identical(ref.read(activeConnectionProvider).value?.client, client) &&
        identical(client?.mux.generation, generation) &&
        client?.mux.lastReadyGenerationNumber == readyNumber &&
        identical(ref.read(eduSprintControllerProvider)?.queue, runningQueue) &&
        _input.text == text &&
        identical(_drafts, drafts);
  }

  Future<void> _startQuickSprint({int? minutes}) async {
    if (_sprintInFlight case (_, final activeCurrent) when activeCurrent()) {
      return;
    }
    final runningQueue = ref.read(eduSprintControllerProvider)?.queue;
    final current = _captureSprintDraft(runningQueue: runningQueue);
    final token = Object();
    _sprintInFlight = (token, current);
    try {
      final ledger = await ref
          .read(studyLedgerProvider.future)
          .then<StudyLedger?>((value) => value, onError: (_) => null);
      if (!mounted || !current()) return;
      if (ledger == null) {
        _composerToast('学习账本暂时无法读取，请稍后重试');
        return;
      }

      final bookshelf = ref.read(eduBookshelfProvider);
      final options = buildEduSprintSubjectOptions(bookshelf: bookshelf, ledger: ledger);

      EduSprintSubjectOption? chosenOption = options.firstOrNull;
      var selectedMinutes = minutes;
      if (selectedMinutes == null) {
        final choice = await showEduSprintSetupSheet(
          context,
          options: options,
          initialSubjectId: bookshelf.activeSubjectId,
          isCurrent: current,
        );
        if (choice == null || !current()) return;
        chosenOption = choice.subject;
        selectedMinutes = choice.minutes;
      }

      if (chosenOption == null || !chosenOption.hasQuestions) {
        ref.read(eduSprintControllerProvider.notifier).end();
        _compose(
          buildEduReviewFallbackPrompt(
            subjectName: chosenOption?.displayName,
            minutes: selectedMinutes,
          ),
          quoteChip: false,
        );
        _composerToast('当前暂无已拆出题目，已填入考前复习请求');
        return;
      }

      final resolvedSubject = chosenOption.ledgerSubject.isEmpty ? '考前复习' : chosenOption.ledgerSubject;
      final ctrl = ref.read(eduSprintControllerProvider.notifier);
      ctrl.start(
        subject: resolvedSubject,
        allQuestions: chosenOption.questions,
        minutes: selectedMinutes,
        examRoute: chosenOption.examRoute,
        ledger: ledger,
        sessionId: ref.read(currentSessionProvider),
      );
      final started = ref.read(eduSprintControllerProvider);
      if (started != null) {
        final displayMinutes = selectedMinutes >= 1 ? selectedMinutes : started.totalMinutes;
        final durationLabel = formatEduReviewDurationLabel(displayMinutes);
        final spanText = displayMinutes >= 1440 ? '$durationLabel复习周期' : durationLabel;
        _loadSprintQuestionPrompt(started, toast: '已开始考前复习（$spanText，共 ${started.totalQuestions} 题）');
      }
    } finally {
      if (identical(_sprintInFlight?.$1, token)) {
        _sprintInFlight = null;
      }
    }
  }

  void _loadSprintQuestionPrompt(EduActiveSprint sprint, {String? toast}) {
    final q = sprint.currentQuestion;
    if (q != null) {
      // A ledger entry has no source question for the learner to answer yet.
      final prompt = switch (q.ledgerKey) {
        final key? =>
          '闭卷复测 · 科目：${sprint.subject}（${formatEduReviewDurationLabel(sprint.totalMinutes)}）\n'
              '进度：第 ${sprint.displayIndex} / ${sprint.totalQuestions} 题\n'
              '本题白板的 ledgerKey 请原样填写「$key」。\n${q.studentStem}',
        null => EduMaterialIntakePipeline.buildQuestionPrompt(
          subject: sprint.subject,
          question: q,
          questionIndex: sprint.currentIndex,
          totalQuestions: sprint.totalQuestions,
          sprintMinutes: sprint.totalMinutes,
        ),
      };
      _compose(prompt, quoteChip: false);
    }
    if (toast != null && mounted) {
      _composerToast(toast);
    }
  }

  void _cancelSprint() {
    _sprintRevision++;
    _sprintTimer?.cancel();
    _sprintTimer = null;
    ref.read(eduSprintControllerProvider.notifier).end();
    _composerToast('已取消倒计时');
  }

  Future<void> _showSprintSummary(BuildContext railContext, EduActiveSprint sprint) async {
    if (!mounted || !identical(ref.read(eduSprintControllerProvider)?.queue, sprint.queue)) return;
    final summary = sprint.summaryMarkdown();
    ref.read(eduSprintControllerProvider.notifier).end();
    final current = _captureSprintDraft();
    final insertToComposer = await showAppSheet<bool>(
      railContext,
      isScrollControlled: true,
      builder: (sheetCtx) {
        final theme = Theme.of(sheetCtx);
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.72),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(AppIcons.school, size: 18, color: theme.colorScheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${sprint.subject} · 复习单',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      IconButton(
                        tooltip: '关闭',
                        onPressed: () => Navigator.of(sheetCtx).pop(false),
                        icon: const Icon(AppIcons.close, size: 18),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Flexible(
                    child: SingleChildScrollView(
                      child: SelectableText(
                        summary,
                        style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(sheetCtx).pop(false),
                        child: const Text('收起'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        onPressed: () => Navigator.of(sheetCtx).pop(true),
                        icon: const Icon(AppIcons.send, size: 15),
                        label: const Text('带入输入框继续复盘'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (insertToComposer != true || !current()) return;
    final target = sprint.assistedQuestions.isNotEmpty
        ? '优先针对「受助或有漏」中的第一道题'
        : sprint.deferredQuestions.isNotEmpty
        ? '优先针对「稍后再看」中的第一道题'
        : sprint.notReachedQuestions.isNotEmpty
        ? '优先针对「未及作答」中的第一道题'
        : '按间隔复习计划';
    _compose('$summary\n\n请基于以上复习单，$target生成换结构闭卷复测题，暂不提供提示与答案。', quoteChip: false);
  }

  void _openEduBoard(
    String? sessionId, {
    bool toggle = false,
    bool autoStartLecture = false,
    EduBoardDoc? doc,
  }) {
    Feel.tick();
    final shellWindow = AdaptiveChrome.layoutOf(context)?.window ?? MediaQuery.sizeOf(context);
    final splitCapable =
        ref.read(eduEditionProvider) && widget.back == null && WindowClass.ofSize(shellWindow) == WindowClass.expanded;
    final isClosingToggle =
        splitCapable && toggle && doc == null && !autoStartLecture && ref.read(eduBoardSplitOpenProvider);
    if (!isClosingToggle) {
      dismissEditableFocus();
      _markEduOnboardingMilestone(EduFirstDayMilestone.tryInteractiveBoard);
    }
    if (splitCapable) {
      final split = ref.read(eduBoardSplitOpenProvider.notifier);
      if (toggle && doc == null && !autoStartLecture) {
        split.toggle();
      } else {
        split.openWith(
          doc: doc,
          autoStartLecture: autoStartLecture,
          sessionId: sessionId,
        );
      }
      return;
    }
    final resolved = doc != null
        ? _ResolvedEduBoard(doc: doc, cues: const [], branchLinks: doc.branchLinks)
        : _resolveEduBoard(
            sessionId,
            sessionId == null ? const [] : ref.read(chatProvider(sessionId)).items,
          );
    final archive = ref.read(eduBoardArchiveProvider);
    final study = EduBoardStudy(ProviderScope.containerOf(context, listen: false), sessionId);
    final boardHost = ref.read(eduHostScopeProvider);
    final routeFollowUp = _followUpFor(sessionId);
    EduBoardPage page(_ResolvedEduBoard board, {required bool followUpRunning}) => EduBoardPage(
      doc: board.doc,
      initialCues: board.cues,
      branchLinks: board.branchLinks,
      isStreaming: board.isStreaming,
      pendingStepTitle: board.pendingStepTitle,
      rawBoardJson: board.rawBoardJson,
      archive: archive,
      autoStartLecture: autoStartLecture,
      onQuote: (passage) => _quote(boardHost, sessionId, passage),
      onFollowUp: routeFollowUp,
      followUpRunning: followUpRunning,
      study: study,
      onSubmitInkVision: (snapshot, prompt) => _injectInkVision(boardHost, sessionId, snapshot, prompt),
      callConversationFactory: _eduBoardCallFactory,
    );

    // A phone route lives outside ChatScreen's rebuilds. Follow live board updates
    // and streaming `dsh-board-patch` replies so follow-up lecturing starts in-place.
    final source = resolved.source;
    var current = resolved;
    final content = sessionId != null
        ? Consumer(
            builder: (_, ref, _) {
              final running = ref.watch(chatProvider(sessionId).select((s) => s.running));
              final sig = ref.watch(chatProvider(sessionId).select((s) => _eduBoardSignature(s.items)));
              if (sig.isNotEmpty &&
                  ref.watch(eduHostScopeProvider) == boardHost &&
                  ref.watch(currentSessionProvider) == sessionId) {
                final items = ref.read(chatProvider(sessionId)).items;
                final latest = _resolveEduBoard(
                  sessionId,
                  items,
                  fenceIndex: source?.fenceIndex,
                  sourceRowKey: source?.rowKey,
                );
                if (source == null ? latest.source != null : latest.source == source) {
                  current = latest;
                }
              }
              return page(current, followUpRunning: running);
            },
          )
        : page(resolved, followUpRunning: false);
    unawaited(Navigator.of(context).push(EduBoardPage.routeFor(content)));
  }

  /// [message] into the composer, its leading quote back above it as the
  /// chip (「编辑后重发」 of a message that quoted something), a generation
  /// request's header back as the mode. [quoteChip] false
  /// keeps it all as text (shared text: the chip would cut a long quote);
  /// [restoreMode] false takes a leading header as text too (a description
  /// from a card); [focus] false leaves the keyboard down (dictation).
  void _compose(String message, {bool quoteChip = true, bool restoreMode = true, bool focus = true}) {
    var text = message;
    // A valid generation request, where this host can generate: its header
    // becomes the mode again, the description (as it was) the text. Anywhere
    // else the whole message stays as it was, header and all (§4.6.6).
    if (quoteChip && restoreMode && _generationOn) {
      if (GenerateHeader.parse(text) case (:final header, :final description)) {
        _restoreGenerate(header);
        text = description;
      }
    }
    final (:quote, :body) = quoteChip ? splitQuote(text) : (quote: null, body: text);
    if (quote != null) {
      ref.read(composerQuoteProvider.notifier).set(_draftKey, quote);
    }
    final shown = quote == null ? text : body;
    _input.value = TextEditingValue(
      text: shown,
      selection: TextSelection.collapsed(offset: shown.length),
    );
    if (focus) _focus.requestFocus();
  }

  bool _takingCompose = false;

  /// The share sheet, a launcher shortcut, the tile, a file opened with the
  /// app (ui/shell/system_entry_host.dart): 新对话, its composer filled — the
  /// shared text under what was there, attachments after its own — and
  /// focused, or listening for 「语音输入」. Nothing is sent.
  void _takeCompose() {
    if (_takingCompose) return;
    _takingCompose = true;
    try {
      // The queue itself, not readyComposeProvider: this runs inside its
      // notification.
      while (mounted && ref.read(draftStoreProvider).loaded) {
        final request = ref.read(composeInboxProvider.notifier).take();
        if (request == null) break;
        // Drop a retired handoff before changing either the selection or its draft.
        if (request.origin?.isCurrent(ref) == false) continue;
        if (ref.read(currentSessionProvider) != null) {
          ref.read(currentSessionProvider.notifier).select(null);
        }
        _switchDraft(null);
        _applyCompose(request);
      }
    } finally {
      _takingCompose = false;
    }
  }

  void _applyCompose(ComposeRequest request) {
    if (request.origin?.isCurrent(ref) == false) return;
    final merged = mergeIntoDraft(
      text: _input.text,
      attachments: _drafts,
      request: request,
      filesAllowed: canStageFiles(ref.read(activeConnectionProvider).value, ref.read(activeHostProvider)),
    );
    final skill = request.skill?.trim() ?? '';
    // A material skill and its attachment are one operation. Never apply it
    // to files already in the draft if the incoming material was refused.
    if (skill.isNotEmpty && merged.problem != null) {
      _composerToast(merged.problem!);
      return;
    }
    setState(() {
      _draftHostScope = ref.read(eduHostScopeProvider);
      _drafts = merged.attachments;
      _sendToolbar = null;
    });
    if (skill.isNotEmpty) {
      const intakeSkills = {
        '/$kEduPracticeSkillName',
        '/$kEduBoardSkillName',
        '/$kEduSourceSkillName',
      };
      if (request.text.trim().isEmpty && intakeSkills.contains(merged.text.trim())) {
        _input.clear();
      } else if (merged.text != _input.text) {
        _compose(merged.text, quoteChip: false, focus: false);
      }
      _rememberSkill(skill);
      _input.value = insertComposerToken(_input.value, '/$skill');
      if (!request.voice) _focus.requestFocus();
    } else {
      _compose(merged.text, quoteChip: false, focus: !request.voice);
    }
    if (request.masteryTier != null || skill.isNotEmpty) {
      _masteryTier = skill == kEduSourceSkillName ? null : request.masteryTier;
    }
    _saveDraft();
    if (request.voice) {
      _fullscreenDraft = false;
      _focus.unfocus();
      unawaited(_voice.start());
    }
    if (merged.problem ?? request.note case final line?) {
      showComposerToast(context, line, composerHeight: _edges.veilHeight.value + ChatLayout.overlap);
    }
  }

  _SendToolbarIntent _captureSendIntent(String sessionId) {
    final client = ref.read(activeConnectionProvider).value?.client;
    return _SendToolbarIntent(
      scope: _draftScope,
      sessionId: sessionId,
      client: client,
      generation: client?.mux.generation,
      readyNumber: client?.mux.lastReadyGenerationNumber,
      text: _input.text,
      drafts: _drafts,
      quote: ref.read(composerQuoteProvider)[sessionId],
      masteryTier: _masteryTier,
      stepHintOnly: _stepHintOnly,
    );
  }

  bool _matchesSendIntent(_SendToolbarIntent intent) =>
      mounted &&
      identical(_draftScope, intent.scope) &&
      _draftKey == intent.sessionId &&
      ref.read(currentSessionProvider) == intent.sessionId &&
      intent.client != null &&
      _sameConnection(intent.client!, intent.generation) &&
      intent.client!.mux.lastReadyGenerationNumber == intent.readyNumber &&
      _input.text == intent.text &&
      identical(_drafts, intent.drafts) &&
      _masteryTier == intent.masteryTier &&
      _stepHintOnly == intent.stepHintOnly &&
      ref.read(composerQuoteProvider)[intent.sessionId] == intent.quote;

  void _pickSendToolbarMode(SendMode mode) {
    final intent = _sendToolbar;
    if (intent == null) return;
    setState(() => _sendToolbar = null);
    if (!_matchesSendIntent(intent)) return;
    Feel.tick();
    unawaited(_send(mode: mode));
  }

  /// 「接着说」: what is said goes into the draft at the caret; null without dictation.
  VoidCallback? get _dictateMore => !_voice.available || _voice.active
      ? null
      : () {
          _dismissSendToolbar();
          Feel.tick();
          _focus.unfocus();
          unawaited(_voice.start());
        };

  /// Long-press on send: how this message should land while a turn runs, else 接着说.
  Future<void> _sendOptions() async {
    final sessionId = ref.read(currentSessionProvider);
    final running = sessionId != null && ref.read(chatProvider(sessionId)).running;
    if (!running) return (_dictateMore ?? _send)();
    // The choice belongs to the draft and connection that opened this menu.
    // A surviving sheet or toolbar must not send a newly selected conversation or draft.
    final intent = _captureSendIntent(sessionId);
    if (AppMotion.dynamicToolbar(context)) {
      setState(() => _sendToolbar = intent);
      return;
    }
    final mode = await showSendModeSheet(context, onDictate: _dictateMore);
    if (mode == null || !_matchesSendIntent(intent)) {
      return;
    }
    await _send(mode: mode);
  }

  /// 「立即发送」 / 「发送」 on a waiting message.
  Future<void> _sendNow(String hostScope, String sessionId, PendingPrompt prompt) async {
    if (!_ownsComposer(hostScope, sessionId)) return;
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) return;
    final generation = client.mux.generation;
    final scope = _draftScope;
    final lost = await ref.read(chatProvider(sessionId).notifier).sendNow(prompt);
    if (_matchesHostScope(hostScope) && _sameConnection(client, generation)) {
      _giveBackLost(hostScope, sessionId, lost, scope);
    }
  }

  /// A waiting message taken out to go again did not make it back: into the
  /// composer, like any send that failed.
  void _giveBackLost(String hostScope, String sessionId, List<PendingPrompt> lost, Object scope) {
    final prompt = lost.firstOrNull;
    if (prompt == null) return;
    final (:quote, :body) = splitQuote(withoutAppNotes(prompt.text));
    final quickRef = isEduQuickReferencePrompt(body);
    final masteryTier = quickRef ? null : extractEduMasteryTierFromPrompt(prompt.text);
    _giveBack(
      sessionId,
      body,
      prompt.attachments,
      hostScope: hostScope,
      quote: quote,
      masteryTier: masteryTier,
      stepHintOnly: !quickRef && identical(scope, _draftScope) && hasEduStepHintOnlyNote(prompt.text),
    );
  }

  /// "撤回" on a queued message: out of the inbox and back into the composer
  /// (unless the person already started typing something new).
  Future<void> _withdraw(String hostScope, String sessionId, PendingPrompt prompt) async {
    if (!_ownsComposer(hostScope, sessionId)) return;
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) return;
    final generation = client.mux.generation;
    final readyNumber = client.mux.lastReadyGenerationNumber;
    final scope = _draftScope;
    final ok = await ref.read(chatProvider(sessionId).notifier).withdrawQueued(prompt);
    if (!mounted ||
        !ok ||
        !_matchesHostScope(hostScope) ||
        !_sameConnection(client, generation) ||
        client.mux.lastReadyGenerationNumber != readyNumber) {
      return;
    }
    if (ref.read(currentSessionProvider) == sessionId) {
      _sendingLessons.removeWhere((turn, _) => turn.owns(prompt));
      _declinedBoardTurns.removeWhere((turn) => turn.owns(prompt));
      if (_boardTurn?.owns(prompt) ?? false) {
        _boardTurn = null;
        ref.read(eduBoardAutoPromptProvider.notifier).clear();
      }
    }
    if (_draftKey != sessionId) {
      // The queue removal succeeded, but its text still belongs to that chat.
      // Preserve an existing draft as a whole, including its quote.
      if (ref.read(draftStoreProvider).drafts[sessionId]?.hasContentFor(hostScope) != true) {
        _giveBackLost(hostScope, sessionId, [prompt], scope);
      }
      return;
    }
    var restored = false;
    final text = withoutAppNotes(prompt.text);
    final (:quote, :body) = splitQuote(text);
    final quickRef = isEduQuickReferencePrompt(body);
    final masteryTier = quickRef ? null : extractEduMasteryTierFromPrompt(prompt.text);
    final canRestoreText = _input.text.trim().isEmpty && text.isNotEmpty;
    final canRestoreAttachments = _drafts.isEmpty && prompt.attachments.isNotEmpty;
    if (!quickRef &&
        identical(scope, _draftScope) &&
        _drafts.isEmpty &&
        _input.text.trim().isEmpty &&
        (canRestoreText || canRestoreAttachments) &&
        hasEduStepHintOnlyNote(prompt.text)) {
      setState(() => _stepHintOnly = true);
    }
    if (_masteryTier == null &&
        masteryTier != null &&
        (canRestoreText || (canRestoreAttachments && _input.text.trim().isEmpty))) {
      setState(() {
        _draftHostScope = hostScope;
        _masteryTier = masteryTier;
      });
      restored = true;
    }
    if (canRestoreAttachments) {
      setState(() => _drafts = prompt.attachments);
      restored = true;
    }
    if (canRestoreText) {
      if (quote != null && ref.read(composerQuoteProvider)[sessionId] == null) {
        ref.read(composerQuoteProvider.notifier).set(sessionId, quote);
      }
      _input.text = body;
      restored = true;
    }
    if (restored) {
      _saveDraft();
      _focus.requestFocus();
    }
    showBriefNotice(context, restored ? appL10n.chatWithdrawnEditable : appL10n.chatWithdrawn);
  }

  // ---------------------------------------------------------------------------
  // 附件

  Future<void> _attach() async {
    final room = maxAttachments - _drafts.length;
    final client = ref.read(activeConnectionProvider).value?.client;
    // A draft or connection that changes away and back still retires this pick.
    final scope = _draftScope;
    final generation = client?.mux.generation;
    final readyNumber = client?.mux.lastReadyGenerationNumber;
    var hostRetired = false;
    bool ownsDraft() =>
        mounted &&
        !hostRetired &&
        identical(_draftScope, scope) &&
        identical(ref.read(activeConnectionProvider).value?.client, client) &&
        identical(client?.mux.generation, generation) &&
        client?.mux.lastReadyGenerationNumber == readyNumber;
    // A derived connection can coalesce A -> B -> A before its next read.
    // Observe the selected Host directly for this picker attempt only.
    final hostChanges = ref.listenManual(activeHostProvider, (previous, next) {
      if (previous != next) hostRetired = true;
    });
    try {
      final sessionId = ref.read(currentSessionProvider);
      final usage = sessionId == null ? null : ref.read(sessionUsageProvider(sessionId));
      final edu = ref.read(eduEditionProvider);
      final choice = await showPlusPanel(
        context,
        files: canStageFiles(ref.read(activeConnectionProvider).value, ref.read(activeHostProvider)),
        sessionId: sessionId,
        contextUse: (fraction: usage?.contextFraction, used: usage?.contextTokens, window: usage?.contextWindow),
        generate: !edu && ref.read(mediaPluginProvider) != MediaPluginState.absent,
        call: !edu && !isDesktop,
        dsh: !edu,
        edu: edu,
      );
      if (choice is MaterialIntakeChoice) {
        if (ownsDraft() && mounted) await _openMaterialIntake();
        return;
      }
      if (choice is CallChoice) {
        if (ownsDraft() && mounted) await _startCall(ownsDraft);
        return;
      }
      if (choice is ContextChoice) {
        if (sessionId != null && ownsDraft()) _openUsage(sessionId, ref.read(chatProvider(sessionId)).model);
        return;
      }
      if (choice is GenerateChoice) {
        if (ownsDraft()) _enterGenerate();
        return;
      }
      if (choice is NativeToolChoice) {
        if (ownsDraft() && mounted) {
          final scope = DshGoScope(sessionId: ref.read(currentSessionProvider));
          unawaited(runNativeAction(context, ref, choice.action, scope: scope, composer: _nativeHost));
        }
        return;
      }
      if (choice is! AttachChoice || !ownsDraft()) return;
      if (room <= 0) {
        _toast(appL10n.chatAttachmentLimit(maxAttachments));
        return;
      }
      final source = choice.source;
      final picker = ref.read(attachmentPickerProvider);
      final PickedAttachments picked;
      try {
        picked = switch (source) {
          AttachSource.gallery => PickedAttachments(await picker.pickImages(limit: room)),
          AttachSource.camera => PickedAttachments([?await picker.takePhoto()]),
          AttachSource.files => await picker.pickFiles(limit: room, heldBytes: totalAttachmentBytes(_drafts)),
        };
      } on PlatformException catch (e) {
        if (!ownsDraft()) return;
        _toast(
          e.code.contains('denied') || e.code.contains('permission')
              ? appL10n.chatAttachmentPermission
              : chatErrorText(e, action: appL10n.chatOpenAttachmentFailed),
        );
        return;
      } catch (e) {
        if (!ownsDraft()) return;
        _toast(chatErrorText(e, action: appL10n.chatReadFailed));
        return;
      }
      if (!ownsDraft()) return;
      _addDrafts(picked.attachments, problem: picked.problem);
    } finally {
      hostChanges.close();
    }
  }

  /// An image from the keyboard (screenshot, sticker): into the tray, not sent.
  void _pasteContent(KeyboardInsertedContent content) {
    final picture = keyboardPicture(content);
    if (picture == null) return _toast(appL10n.chatReadImageFailed);
    _addDrafts([picture]);
  }

  bool _addDrafts(List<DraftAttachment> picked, {String? problem}) {
    final (:ok, problem: said) = admitDrafts(_drafts, picked, problem: problem);
    if (ok.isNotEmpty) {
      setState(() {
        _drafts = [..._drafts, ...ok];
        _sendToolbar = null;
      });
      _saveDraft();
    }
    if (said != null) _toast(said);
    return ok.isNotEmpty;
  }

  void _removeDraft(DraftAttachment a) {
    setState(() {
      _drafts = [
        for (final d in _drafts)
          if (d.id != a.id) d,
      ];
      _sendToolbar = null;
    });
    _saveDraft();
  }

  Future<void> _cropDraft(DraftAttachment draft) async {
    if (!mounted || !draft.isImage) return;
    final originDraftKey = _draftKey;
    final originScope = _draftScope;
    if (_drafts.every((d) => d.id != draft.id)) return;
    final cropped = await showEduImageCropSheet(context, name: draft.name, bytes: draft.bytes);
    if (cropped == null || !mounted || _draftKey != originDraftKey || !identical(_draftScope, originScope)) {
      return;
    }
    final idx = _drafts.indexWhere((d) => d.id == draft.id);
    if (idx < 0) return;
    final replacement = DraftAttachment.sniff(cropped.name, cropped.bytes);
    final heldWithoutOld = totalAttachmentBytes(_drafts) - _drafts[idx].size;
    final problem = attachmentProblem(replacement) ?? attachmentBudgetProblem(heldWithoutOld, replacement);
    if (problem != null) {
      _toast(problem);
      return;
    }
    setState(() {
      _drafts = [
        for (var i = 0; i < _drafts.length; i++)
          if (i == idx) replacement else _drafts[i],
      ];
      _sendToolbar = null;
    });
    _saveDraft();
  }

  void _toast(String message) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));
  }

  // ---------------------------------------------------------------------------
  // 生成模式 (docs/design/media-generation.md §4.2)

  /// The last mode came from 编辑: the hint asks how to change it.
  bool _editing = false;

  /// This host can generate now: the plugin runs, its catalogue reads, and a
  /// configured service with its key offers a model (media-generation §4.3).
  bool get _generationOn =>
      ref.read(mediaPluginProvider) == MediaPluginState.ready && ref.read(mediaCatalogProvider).configured;

  /// Into generation mode for this conversation: its own mode if it has one,
  /// else the kind used last ([kind] picks one). A host that only offers the
  /// plugin gets 「在此主机上安装」; a catalogue that is missing, damaged or
  /// of an unknown version, 「生成模式不可用」 (chat goes on as usual).
  void _enterGenerate({GenerateKind? kind, bool edit = false}) {
    if (ref.read(mediaPluginProvider) != MediaPluginState.ready) {
      unawaited(showMediaInstallSheet(context));
      return;
    }
    final catalog = ref.read(mediaCatalogProvider);
    if (catalog.status == MediaCatalogStatus.loading) {
      _whenSettingsRead(() => _enterGenerate(kind: kind, edit: edit));
      return;
    }
    if (!catalog.usable) {
      unawaited(showMediaUnavailableSheet(context));
      return;
    }
    if (!catalog.configured) {
      unawaited(_configureMedia(kind: kind, edit: edit));
      return;
    }
    final modes = ref.read(generateModeProvider);
    // This conversation's own mode keeps its model even when the host no
    // longer has it (the sheet then asks); a fresh one starts on this host's.
    final own = modes.byKey[_draftKey];
    var params = own ?? (kind == null ? modes.start : modes.startOf(kind)).startOn(catalog);
    if (kind != null && params.kind != kind) params = modes.startOf(kind).startOn(catalog);
    // A kind the host has no model for: the one it has.
    final kinds = catalog.kinds;
    if (!kinds.contains(params.kind)) params = modes.startOf(kinds.first).startOn(catalog);
    ref.read(generateModeProvider.notifier).set(_draftKey, params.fitTo(catalog));
    setState(() => _editing = edit);
    _focus.requestFocus();
  }

  /// [then] once the engine settings (and with them the catalogue) are read,
  /// if this draft is still the one on screen.
  void _whenSettingsRead(VoidCallback then) {
    final key = _draftKey;
    unawaited(
      ref.read(engineSettingsProvider.future).then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
        if (!mounted || _draftKey != key) return;
        if (ref.read(mediaCatalogProvider).status == MediaCatalogStatus.loading) return;
        then();
      }),
    );
  }

  /// The plugin is there with no service yet: 图像与视频 first, then the
  /// mode once a service is set up.
  Future<void> _configureMedia({GenerateKind? kind, bool edit = false}) async {
    final key = _draftKey;
    dismissEditableFocus();
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MediaSettingsPage()));
    if (!mounted || _draftKey != key || !ref.read(mediaCatalogProvider).configured) return;
    _enterGenerate(kind: kind, edit: edit);
  }

  /// A generation request back in the composer (编辑后重发): exactly its
  /// values become this conversation's mode, its model by marker or by a
  /// name only one choice has; otherwise the sheet asks (§4.6.5).
  void _restoreGenerate(GenerateHeader header) {
    ref
        .read(generateModeProvider.notifier)
        .set(_draftKey, GenerateParams.fromHeader(header, ref.read(mediaCatalogProvider)));
    setState(() => _editing = false);
  }

  /// × on the capsule: out of the mode; the text stays.
  void _exitGenerate() {
    ref.read(generateModeProvider.notifier).set(_draftKey, null);
    setState(() => _editing = false);
  }

  void _openGenerateSheet(GenerateParams params) {
    final key = _draftKey;
    unawaited(
      showGenerateSheet(
        context,
        params: params,
        onChanged: (next) {
          if (ref.read(generateModeProvider).byKey[key] != null) {
            ref.read(generateModeProvider.notifier).set(key, next);
          }
        },
      ),
    );
  }

  /// Whether [params] can go with [typed] and [drafts]; says why not.
  bool _generateReady(GenerateParams params, String typed, List<DraftAttachment> drafts) {
    if (typed.isEmpty) {
      _toast(appL10n.mediaNoDescription);
      return false;
    }
    // A model this host can't pin to one service is never guessed (§4.6.5).
    final model = ref.read(mediaCatalogProvider).resolve(params.model, params.kind)?.model;
    if (model == null) {
      _toast(appL10n.mediaPickModelFirst);
      return false;
    }
    final pictures = drafts.where((d) => d.isImage).length;
    if (pictures > 0 && model.maxRefs == 0) {
      _toast(appL10n.mediaNoRefs);
      return false;
    }
    if (params.isVideo && pictures >= 2 && !model.lastFrame) {
      _toast(appL10n.mediaNoLastFrame);
      return false;
    }
    if (pictures > model.maxRefs) {
      _toast(appL10n.mediaRefLimit(model.maxRefs));
      return false;
    }
    return true;
  }

  /// ↻ on a card: the same request again, as a new generation message — when
  /// the card's model pins one of this host's choices. Otherwise it is 修改:
  /// the person sees the values and picks.
  Future<void> _regenerateMedia(String sessionId, MediaMeta meta) async {
    final prompt = meta.prompt ?? '';
    if (prompt.trim().isEmpty) return;
    if (_generationOn) {
      final catalog = ref.read(mediaCatalogProvider);
      final params = GenerateParams.fromMeta(meta, catalog);
      final text = catalog.resolve(params.model, params.kind) == null ? null : params.tryMessage(prompt).text;
      if (text != null) {
        Feel.tick();
        await ref.read(chatProvider(sessionId).notifier).send(text);
        return;
      }
    }
    _reviseMedia(meta);
  }

  /// 修改: the card's description back in the composer as it was, in
  /// generation mode with the card's values where this host can generate.
  void _reviseMedia(MediaMeta meta) {
    final prompt = meta.prompt ?? '';
    if (prompt.trim().isEmpty) return;
    if (_generationOn) {
      ref
          .read(generateModeProvider.notifier)
          .set(_draftKey, GenerateParams.fromMeta(meta, ref.read(mediaCatalogProvider)));
      setState(() => _editing = false);
    }
    _compose(prompt, restoreMode: false);
  }

  /// ⋯ › 编辑 / 做成视频: the picture into the tray, generation mode on.
  Future<void> _reuseMedia(String sessionId, MediaMeta meta, MediaItem item, {required bool video}) async {
    final scope = _draftScope;
    try {
      final bytes = await mediaItemBytes(ref, sessionId, item);
      if (!mounted || !identical(scope, _draftScope)) return;
      _addDrafts([DraftAttachment.sniff(item.name, bytes)]);
      _enterGenerate(kind: video ? GenerateKind.video : GenerateKind.image, edit: !video);
    } catch (e) {
      if (mounted) _toast(chatErrorText(e, action: appL10n.chatReadImageFailed));
    }
  }

  Future<void> _pickNewChatFolder() async {
    final scope = _draftScope;
    final host = ref.read(activeHostProvider);
    bool current() =>
        mounted &&
        identical(scope, _draftScope) &&
        ref.read(activeHostProvider) == host &&
        ref.read(currentSessionProvider) == null;
    final view = ref.read(drawerViewProvider);
    final selected = ref.read(pendingSessionFolderProvider);
    final pick = await showMoveToFolderSheet(
      context,
      folders: view.folders,
      counts: {for (final f in view.folders) f.id: f.sessionIds.length},
      currentFolder: selected,
      anyFiled: selected != null,
      title: context.l10n.shellFolders,
      allowCreate: false,
    );
    if (pick == null || !current()) return;
    final String? folderId;
    switch (pick) {
      case PickFolder(:final folderId):
        if (ref.read(drawerViewProvider).byId(folderId) == null) return;
        ref.read(pendingSessionFolderProvider.notifier).select(folderId);
        return;
      case PickNoFolder():
        folderId = null;
      case PickNewFolder():
        return;
    }
    ref.read(pendingSessionFolderProvider.notifier).select(folderId);
  }

  // ---------------------------------------------------------------------------
  // 斜杠指令

  List<SlashCommand> get _commands => ref.read(slashCommandsProvider(ref.read(currentSessionProvider)));

  /// What sending [text] means as a command: an exact name runs as typed;
  /// a partial name picks the palette's first row (`picked`). Null = a
  /// normal message (not a command line, or an unknown name with input,
  /// such as a path).
  (SlashCommand, String, bool)? _slashFor(String text) {
    final input = parseSlashInput(text);
    if (input == null) return null;
    final commands = _commands;
    final exact = resolveSlashCommand(commands, input.token);
    // `/skill …` is a message: the Host loads the skill from its text.
    if (exact?.kind == SlashCommandKind.skill) return null;
    if (exact != null) {
      return (exact, '/${exact.name}${input.rest ?? ''}', false);
    }
    if (input.hasArgs) return null;
    if (_handedSkills.contains((host: ref.read(activeHostProvider), name: input.token)) ||
        SkillBadgeLabels.all.contains(input.token)) {
      return null;
    }
    final matches = filterSlashCommands(commands, input.token);
    if (matches.isEmpty) return null;
    return (matches.first, '/${matches.first.name}', true);
  }

  /// A row picked in the palette: app commands and commands without input run
  /// now; commands that take input go into the composer for the arguments.
  void _pick(SlashCommand command, {bool atCaret = true}) {
    _dismissSlashPalette();
    final value = _input.value;
    final caret = atCaret && value.selection.isValid ? value.selection.end : value.text.length;
    final (:leading, :suffix) = slashCompletionContext(_commands, value.text, caret);
    if (slashPickInsertsText(command, hasSuffix: suffix.isNotEmpty)) {
      if (command.kind == SlashCommandKind.skill) {
        _rememberSkill(command.name);
        _input.insertSkill(command.name, start: leading, end: value.text.length - suffix.length);
        _focus.requestFocus();
        return;
      }
      final prefix = '${value.text.substring(0, leading)}/${command.name}';
      final separator = suffix.isEmpty || !RegExp(r'^\s').hasMatch(suffix) ? ' ' : '';
      final text = '$prefix$separator$suffix';
      _input.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: (prefix.length + 1).clamp(0, text.length)),
      );
      _focus.requestFocus();
      return;
    }
    _runSlash(command, '/${command.name}');
  }

  Future<void> _runSlash(SlashCommand command, String line) async {
    Feel.tick();
    switch (command.kind) {
      case SlashCommandKind.app:
        _input.clear();
        switch (command.name) {
          case 'new':
            ref.read(currentSessionProvider.notifier).select(null);
          case 'model':
            await _showModelSheet();
          case 'features':
            dismissEditableFocus();
            await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AllFeaturesPage()));
          case 'terminal':
            dismissEditableFocus();
            await openTerminal(context, ref, sessionId: ref.read(currentSessionProvider));
          case 'export':
            if (ref.read(eduEditionProvider)) return;
            final sessionId = ref.read(currentSessionProvider);
            if (sessionId == null) {
              _toast(appL10n.chatOpenChatFirst);
              return;
            }
            dismissEditableFocus();
            await Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => SessionExportPage(sessionId: sessionId)));
        }
      case SlashCommandKind.skill:
        _pick(command);
      case SlashCommandKind.host:
        final client = ref.read(activeConnectionProvider).value?.client;
        if (client == null) return;
        final generation = client.mux.generation;
        final scope = _draftScope;
        final text = _input.text;
        final drafts = _drafts;
        final quote = ref.read(composerQuoteProvider)[_draftKey];
        bool ownsDraft() => identical(_draftScope, scope) && _sameConnection(client, generation);
        final sessionId = await _ensureSession(isCurrent: ownsDraft);
        if (sessionId == null ||
            !ownsDraft() ||
            _draftKey != sessionId ||
            _input.text != text ||
            !identical(_drafts, drafts) ||
            ref.read(composerQuoteProvider)[sessionId] != quote) {
          return;
        }
        _input.clear();
        await ref.read(chatProvider(sessionId).notifier).runCommand(line);
    }
  }

  void _openUsage(String sessionId, ModelSelection? model) {
    final turns = ref.read(chatProvider(sessionId)).turns;
    showUsageSheet(context, sessionId: sessionId, model: model, speed: speedFigure(tracesTokensPerSecond(turns)));
  }

  /// The header's 语音通话 key: a call with the conversation on screen.
  void _callFromHeader() {
    Feel.tick();
    final scope = _draftScope;
    unawaited(_startCall(() => mounted && identical(_draftScope, scope)));
  }

  /// 「语音通话」 with this conversation (a new chat gets its conversation
  /// with the first thing said); [ownsDraft]: still the conversation it was asked from.
  Future<void> _startCall(bool Function() ownsDraft) async {
    final host = ref.read(activeHostProvider);
    // Dictation gives the microphone back first (what it heard so far goes, as on a draft switch).
    await _voice.cancel();
    if (!mounted || !ownsDraft() || ref.read(activeHostProvider) != host) return;
    final sessionId = ref.read(currentSessionProvider);
    final listed = sessionId == null ? null : ref.read(chatProvider(sessionId)).title;
    final title = listed != null && listed.trim().isNotEmpty ? chatTitleShown(listed.trim()) : appL10n.commonNewChat;
    // The call stays with the conversation it began in, whatever is opened meanwhile.
    var pinned = sessionId;
    unawaited(
      openChatCall(
        context,
        title: title,
        session: () async {
          // Another host now: its conversation of the same id is not this call's.
          if (!mounted || ref.read(activeHostProvider) != host) return null;
          final id = pinned;
          if (id == null) {
            // Begun on the new-chat screen: another conversation opened since is not this call's.
            if (ref.read(currentSessionProvider) != null) return null;
            String? created;
            final made = await _ensureSession(isCurrent: () => mounted, onCreated: (id) => created = id);
            // Made but its picks failed to apply: still this call's, the next line retries them.
            pinned = made ?? created;
            return made;
          }
          // Picks it still owes (a failed apply on the new-chat screen) are settled before it is spoken to.
          final owed = ref.read(owedSetupsProvider.notifier).of(host, id);
          if (owed != null && !await _applyOwedSetup(host, id, owed, () => mounted)) return null;
          return id;
        },
      ),
    );
  }

  /// The stop key; what waits in the inbox goes right away (see
  /// [ChatController.cancel]).
  Future<void> _stop() async {
    final sessionId = ref.read(currentSessionProvider);
    if (sessionId == null) return;
    final client = ref.read(activeConnectionProvider).value?.client;
    if (client == null) return;
    final generation = client.mux.generation;
    final hostScope = ref.read(eduHostScopeProvider);
    final scope = _draftScope;
    final lost = await ref.read(chatProvider(sessionId).notifier).cancel();
    if (_matchesHostScope(hostScope) && _sameConnection(client, generation)) {
      _giveBackLost(hostScope, sessionId, lost, scope);
    }
  }

  /// The engine could not be reached: try again.
  void _reconnect() {
    final host = ref.read(activeHostProvider);
    if (host.kind == HostKind.local) {
      ref.invalidate(localConnectionProvider);
    } else {
      ref.read(remoteConnectionProvider(host).notifier).retry();
    }
  }

  void _onSuggestion(ChatSuggestion suggestion) {
    if (ref.read(eduEditionProvider)) {
      switch (suggestion.label) {
        case eduBoardTutorialLabel:
          _openEduBoard(ref.read(currentSessionProvider));
          return;
        case '请给我一步提示':
          _toggleStepHintMode();
          return;
        case '查讲义原页':
          unawaited(_openSourceSearch());
          return;
        case '按科目查看待练习题':
          unawaited(_openDueRetestPrompt());
          return;
      }
    }
    _input.value = TextEditingValue(
      text: suggestion.prompt,
      selection: TextSelection.collapsed(offset: suggestion.prompt.length),
    );
    _focus.requestFocus();
  }

  Future<void> _showModelSheet() {
    final sessionId = ref.read(currentSessionProvider);
    final selection = sessionId == null ? ref.read(pendingModelProvider) : ref.read(chatProvider(sessionId)).model;
    return showModelSheet(
      context,
      current: selection ?? ref.read(currentModelCatalogProvider)?.defaultSelection,
      onSelected: _modelTarget(),
    );
  }

  /// 「换模型」 after the engine refused the model. DSH follows the official
  /// model listing, so the catalog read earlier may be stale: read it again.
  void _switchModel() {
    ref.invalidate(modelCatalogProvider);
    unawaited(_showModelSheet());
  }

  /// Where a model picked in a sheet opened now goes: the conversation open
  /// now (with none, the next new chat), on this host. The sheet can outlive
  /// that — the conversation deleted on the host while the catalog is read
  /// again, another conversation or host chosen — and a pick then goes to
  /// neither, rather than to whatever is open by then.
  ValueChanged<ModelSelection> _modelTarget() {
    final scope = ref.read(modelSelectionScopeProvider);
    final client = ref.read(activeConnectionProvider).value?.client;
    final generation = client?.mux.generation;
    final sessionId = ref.read(currentSessionProvider);
    return (selection) {
      if (!mounted ||
          client == null ||
          !_sameConnection(client, generation) ||
          ref.read(activeConnectionProvider).isLoading ||
          ref.read(activeConnectionProvider).hasError ||
          !identical(ref.read(modelSelectionScopeProvider), scope) ||
          ref.read(currentSessionProvider) != sessionId) {
        return;
      }
      if (sessionId == null) {
        ref.read(pendingModelProvider.notifier).select(selection);
      } else {
        // A newer pick replaces a model still owed from the new-chat screen.
        ref.read(owedSetupsProvider.notifier).dropModel(ref.read(activeHostProvider), sessionId);
        ref.read(chatProvider(sessionId).notifier).setModel(selection);
      }
    };
  }

  /// What a computer without DSH offers: start it, or install it first.
  ChatIdleAction _noDshAction(HostRef host) {
    final l10n = context.l10n;
    final link = ref.read(hostLinkProvider(host));
    final install = link is ComputerLink && !link.dshInstalled;
    return ChatIdleAction(
      message: install ? l10n.computerNoDshTitle : l10n.computerDshIdleTitle,
      label: install ? l10n.computerInstallDsh : l10n.computerStartDsh,
      onTap: () async {
        final messenger = ScaffoldMessenger.maybeOf(context);
        try {
          await (link as ComputerLink).useDsh(install: install);
        } catch (e) {
          messenger?.showSnackBar(SnackBar(content: Text(l10n.computerDshFailed('$e'))));
        }
      },
    );
  }

  Widget? _buildEduDeskConnectionBanner(
    BuildContext context, {
    required bool connected,
    required bool connecting,
    required bool starting,
    required bool tidying,
    required VoidCallback? onReconnect,
    required ChatIdleAction? idle,
  }) {
    if (connected) return null;
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final retry = onReconnect;
    final effectiveIdle = retry != null ? null : idle;
    final message = retry != null
        ? l10n.commonEngineUnreachable
        : effectiveIdle != null
        ? effectiveIdle.message
        : starting
        ? (tidying ? l10n.phoneEngineTidyingFilesEllipsis : l10n.viewEmptyStarting)
        : connecting
        ? l10n.viewEmptyConnecting
        : l10n.viewEmptyDisconnected;
    final action = retry != null
        ? EmptyPrimaryPill(key: const ValueKey('reconnect'), label: l10n.viewEmptyReconnect, onTap: retry)
        : effectiveIdle != null
        ? EmptyPrimaryPill(key: ValueKey(effectiveIdle.label), label: effectiveIdle.label, onTap: effectiveIdle.onTap)
        : null;

    return Container(
      key: EduStudyDesk.disconnectedBannerKey,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: ShapeDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        shape: AppShape.outlined(theme.colorScheme.outlineVariant.withValues(alpha: 0.72), radius: AppShape.md),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                retry != null ? AppIcons.offline : AppIcons.reconnecting,
                size: 15,
                color: retry != null ? dsh.warning : theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  message,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
          if (action != null) ...[
            const SizedBox(height: 10),
            Center(child: action),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final sessionId = ref.watch(currentSessionProvider);
    final connAsync = ref.watch(activeConnectionProvider);
    final conn = connAsync.value;
    final host = ref.watch(activeHostProvider);
    // A computer without DSH is connected for its agents, not for conversations.
    final connected = conn != null && conn.hasDsh;
    final local = host.isLocal;
    final starting = local && ref.watch(localRuntimeProvider.select((s) => s.status.phase == RuntimePhase.starting));
    final tidying = starting && ref.watch(localRuntimeProvider.select((s) => s.status.tidyingFiles));
    // The engine stopped on its own: the failure card above the empty state
    // carries the recovery, so the empty state offers no second one.
    final failureCard = local && ref.watch(localRuntimeProvider.select((s) => EngineFailureCard.visibleFor(s.status)));
    // 本机 down for good: no runtime (notInstalled), or stopped with auto
    // start off (installed). Null otherwise.
    final localMaintenance = local && ref.watch(localRuntimeProvider.select((s) => s.status.rootMaintenanceEnabled));
    final localIdle = local && !failureCard
        ? ref.watch(
            localRuntimeProvider.select(
              (s) => s.status.runtimeMissing
                  ? RuntimePhase.notInstalled
                  : s.status.phase == RuntimePhase.installed
                  ? RuntimePhase.installed
                  : null,
            ),
          )
        : null;
    final idle = localMaintenance
        ? ChatIdleAction(
            message: l10n.fileSharingBannerTitle,
            label: l10n.fileSharingBannerExitAndStart,
            onTap: () => unawaited(FileSharingActions.disableRootMaintenance(context, restart: true)),
          )
        : switch (localIdle) {
            RuntimePhase.notInstalled => switch (localMissingCopy(
              l10n,
              available: ref.watch(localRuntimeProvider.select((s) => s.available)),
            )) {
              final copy => ChatIdleAction(
                message: copy.title,
                label: copy.action,
                onTap: () => unawaited(openLocalInstall(context)),
              ),
            },
            RuntimePhase.installed => ChatIdleAction(
              message: l10n.shellEngineNotRunning,
              label: l10n.shellStartEngine,
              onTap: () => unawaited(EngineControl.ensureStarted(ProviderScope.containerOf(context, listen: false))),
            ),
            _ => null,
          };
    // A conversation open with nothing loaded while 本机 is down (a cold
    // start back into the last one, auto start off): the empty page with its
    // one fix rather than a blank list.
    final idleBlank =
        idle != null && sessionId != null && ref.watch(chatProvider(sessionId).select((s) => s.items.isEmpty));

    // 只盯顶栏 / 输入条需要的几个字段:流式增量不重建整页。
    final chat = sessionId == null
        ? null
        : ref.watch(
            chatProvider(sessionId).select(
              (s) => (
                title: s.title,
                running: s.running,
                stopping: s.stopping,
                streamLost: s.streamLost,
                syncing: s.syncing,
                resyncing: s.resyncing,
                controlReady: s.controlReady,
                connection: s.connection,
                approval: s.openApproval,
                question: s.questions.firstOrNull,
                singleQuestion: s.singleQuestion != null,
                model: s.model,
                error: s.error,
                errorDetail: s.errorDetail,
                syncError: s.syncError,
                defaultModelSaveFailed: s.defaultModelSaveFailed,
                notice: s.notice,
                autoApprove: s.autoApprove,
              ),
            ),
          );
    final listedTitle = sessionId == null
        ? null
        : ref.watch(
            sessionsProvider.select((async) => async.value?.where((s) => s.sessionId == sessionId).firstOrNull?.title),
          );
    final pendingModel = ref.watch(pendingModelProvider);
    final newFolder = sessionId == null
        ? ref.watch(drawerViewProvider).byId(ref.watch(pendingSessionFolderProvider))
        : null;
    final hasFolders = sessionId == null && ref.watch(drawerViewProvider).folders.isNotEmpty;
    final commands = ref.watch(slashCommandsProvider(sessionId));
    _catalogSkills = {
      ...SkillBadgeLabels.all,
      for (final c in commands)
        if (c.kind == SlashCommandKind.skill) c.name,
    };
    _updateDraftSkills();
    final contextFraction = sessionId == null
        ? null
        : ref.watch(sessionUsageProvider(sessionId).select((u) => u.contextFraction));
    // 「帮我修复」: a fresh chat with the repair prompt in the composer,
    // not sent — the person reads it first.
    ref.listen(repairDraftProvider, (_, next) {
      if (next != null) _takeRepairDraft();
    });
    ref.listen(composerInsertProvider, (_, next) {
      if (next != null) _takeComposerInsert();
    });
    // Heard while providers refresh: switching the conversation right there
    // would rebuild the ones already refreshed this frame.
    ref.listen(readyComposeProvider, (_, next) {
      if (next != null) scheduleMicrotask(_takeCompose);
    });
    if (ref.watch(eduEditionProvider)) {
      ref.listen(eduPendingStarterLessonProvider, (_, next) {
        if (next != null) scheduleMicrotask(_takePendingStarterLesson);
      });
      ref.listen(eduBoardSplitOpenProvider, (prev, next) {
        if (next && prev != true) {
          _markEduOnboardingMilestone(EduFirstDayMilestone.tryInteractiveBoard);
        }
      });
      ref.listen(studyLedgerProvider, (_, next) {
        final ledger = next.value;
        if (ledger != null) _syncEduOnboardingMilestonesFromLedger(ledger);
      });
      ref.listen(eduBookshelfProvider, (_, next) => _syncEduOnboardingMilestonesFromBookshelf(next));
      ref.listen(
        eduOnboardingProvider.select((s) => (s.loaded, s.hasPersistedProfile, s.profile.completed, s.profile.skipped)),
        (_, _) => _syncAllEduOnboardingMilestones(),
      );
    }
    if (sessionId != null) {
      // A finished turn spent money: re-read the balance (throttled).
      ref.listen(chatProvider(sessionId).select((s) => s.running), (previous, running) {
        if (running) {
          _spoken = null;
        } else if (previous == true) {
          _dismissSendToolbar();
          final last = ref.read(chatProvider(sessionId)).turns.lastOrNull;
          final end = turnEndOf(last);
          _spoken = switch (end) {
            AlertKind.stopped => l10n.commonStopped,
            AlertKind.done => l10n.chatTurnCompleted,
            _ => l10n.chatTurnError,
          };
          // 声音与触感, while this conversation is the page in front (under a sheet the alerts
          // say it, notify_state.dart): a failure always; a finish in full only after a turn
          // long enough to have looked away from, else barely; a stop was the person's own, felt
          // and heard at the stop key (composer.dart).
          if (ModalRoute.isCurrentOf(context) ?? true) feelTurnEnd(end, last?.duration);
          ref.read(balanceProvider.notifier).refresh();
          if (ref.read(eduEditionProvider) && sessionId == _boardTrackedSessionId) {
            _tryHandleEduBoardArrival(sessionId);
            final items = ref.read(chatProvider(sessionId)).items;
            // Ending the preceding turn must not retire a queued request.
            final reply = _boardTurn?.reply(items);
            if (reply == null) return;
            final hasUnhandled = _latestUnseenEduBoard(sessionId, reply) != null;
            ref
                .read(eduBoardAutoPromptProvider.notifier)
                .onTurnEnded(sessionId: sessionId, hasUnhandledBoard: hasUnhandled);
          }
        }
      });
      // Something waits on the person in the conversation they are looking at (a call's too):
      // felt here exactly when the alerts don't deliver it (isViewedChat, notify_state.dart).
      bool viewed() => isViewedChat(ref.read(viewedChatProvider), host, sessionId);
      ref.listen(chatProvider(sessionId).select((s) => s.openApproval?.eventId), (previous, next) {
        if (next != null && next != previous && viewed()) AlertKind.approval.feel();
      });
      ref.listen(chatProvider(sessionId).select((s) => s.questions.lastOrNull?.eventId), (previous, next) {
        if (next != null && next != previous && viewed()) AlertKind.question.feel();
      });
      bool inFront() => ModalRoute.isCurrentOf(context) ?? true;
      // The reply coming in, felt while this page is the one in front: its words, its paragraphs
      // and code, its tools starting and coming back.
      ref.listen(chatProvider(sessionId).select((s) => streamingReplyText(s.items)), (previous, next) {
        if (next != null &&
            next.isNotEmpty &&
            ref.read(eduEditionProvider) &&
            ref.read(eduBoardSplitOpenProvider) &&
            ref.read(eduBoardChatRailCollapsedProvider)) {
          ref.read(eduBoardChatRailUnreadProvider.notifier).markUnread();
        }
        if (next == null) return _texture.reset();
        final beat = _texture.next(next);
        if (beat != null && inFront()) Feel.stream(beat);
      });
      ref.listen(
        chatProvider(sessionId).select(
          (s) => (
            loading: s.loading,
            sig: _eduBoardSignature(s.items),
            itemsLen: s.items.length,
            requestId: s.items.reversed.whereType<UserChatItem>().firstOrNull?.requestId,
          ),
        ),
        (prev, next) {
          if (!ref.read(eduEditionProvider) || sessionId != _boardTrackedSessionId) return;
          final state = ref.read(chatProvider(sessionId));
          if (!_boardBaselineReady) {
            if (!next.loading) {
              for (final doc in _allClosedEduBoards(sessionId, state.items)) {
                _seenBoardDocIds.add(doc.id);
              }
              _boardBaselineReady = true;
            }
            return;
          }
          if (prev != null &&
              next.itemsLen > prev.itemsLen &&
              ref.read(eduBoardSplitOpenProvider) &&
              ref.read(eduBoardChatRailCollapsedProvider) &&
              state.items.lastOrNull is AssistantChatItem) {
            ref.read(eduBoardChatRailUnreadProvider.notifier).markUnread();
          }
          if (prev != null && prev.sig == next.sig && prev.requestId == next.requestId) return;
          _tryHandleEduBoardArrival(sessionId);
        },
      );
      ref.listen(eduBoardAutoPromptProvider, (prev, next) {
        if (!ref.read(eduEditionProvider) || sessionId != _boardTrackedSessionId) return;
        if (next == null) {
          _boardTurn = null;
          return;
        }
        if (next.sessionId != sessionId || next.isAsking) return;
        if (prev?.token == next.token && prev?.phase == next.phase) return;
        _tryHandleEduBoardArrival(sessionId);
      });
      ref.listen(chatProvider(sessionId).select((s) => toolBeats(s.items)), (previous, next) {
        if (previous == null || !ref.read(chatProvider(sessionId)).running || !inFront()) return;
        feelToolBeats(previous, next);
      });
    }

    final edu = ref.watch(eduEditionProvider);
    final activeSprint = edu ? ref.watch(eduSprintControllerProvider) : null;
    _syncSprintTimer(activeSprint);

    final title = switch (chat?.title ?? listedTitle) {
      final t? when t.trim().isNotEmpty => chatTitleShown(t.trim()),
      _ => edu && sessionId == null ? '我的书桌' : l10n.commonNewChat,
    };
    final approval = chat?.approval;
    final question = chat?.question;
    final remoteStatus = local ? null : watchHostStatus(ref, host, showRelayPath: true);
    // The link and the conversation recover separately, even on the same client.
    final linkReady = remoteStatus?.tone == StatusTone.ok;
    // The live region reads out what is waiting, or how the turn ended.
    final spoken = approval != null
        ? approvalText(approval)
        : question != null
        ? questionText(question)
        : _spoken;
    final sessionStatus = connected && (local || linkReady)
        ? _sessionStatus(
            remote: !local,
            streamLost: chat?.streamLost ?? false,
            syncing: chat?.syncing ?? false,
            connection: chat?.connection,
            running: chat?.running ?? false,
            stopping: chat?.stopping ?? false,
            waiting: approval != null
                ? l10n.commonWaitingApproval
                : question != null
                ? l10n.commonWaitingAnswer
                : null,
            spoken: spoken,
          )
        : null;
    final status = switch (remoteStatus) {
      final remote? => HeaderStatus(
        remote.tone,
        remote.label,
        spoken: linkReady && sessionStatus == null ? spoken : null,
      ),
      null when sessionStatus != null => sessionStatus,
      null when conn != null => HeaderStatus(StatusTone.ok, edu ? '学伴在线' : conn.label, spoken: spoken),
      _ => _localOfflineStatus(
        starting: starting,
        connecting: connAsync.isLoading,
        idleLabel: localMaintenance
            ? l10n.fileSharingEngineLocked
            : switch (localIdle) {
                RuntimePhase.notInstalled => l10n.phoneEngineNotInstalled,
                RuntimePhase.installed => l10n.commonStopped,
                _ => null,
              },
      ),
    };
    final viewport = ChatViewport.of(context);
    // Match HomeShell's window class so tablet insets at the 840dp edge cannot
    // disagree on whether the split whiteboard is active.
    final shellWindow = edu ? (AdaptiveChrome.maybeOf(context)?.layout.window ?? MediaQuery.sizeOf(context)) : Size.zero;
    final splitHost = edu && widget.back == null;
    final splitCapable = splitHost && WindowClass.ofSize(shellWindow) == WindowClass.expanded;
    _currentSplitCapable = splitCapable;
    final hostScope = ref.watch(eduHostScopeProvider);
    if (sessionId != _boardTrackedSessionId || hostScope != _boardTrackedHost) {
      _boardTrackedHost = hostScope;
      _boardTrackedSessionId = sessionId;
      _seenBoardDocIds.clear();
      _boardBaselineReady = false;
      if (edu && sessionId != null) {
        final snapshot = ref.read(chatProvider(sessionId));
        if (!snapshot.loading) {
          for (final doc in _allClosedEduBoards(sessionId, snapshot.items)) {
            _seenBoardDocIds.add(doc.id);
          }
          _boardBaselineReady = true;
        }
      }
    }
    final splitOpen = splitHost && ref.watch(eduBoardSplitOpenProvider);
    final splitActive = splitCapable && splitOpen;
    final openingFreshSplit = splitActive && !_lastSplitActive;
    _syncSplitAnimation(context, splitActive);
    final railCollapsed = splitActive && ref.watch(eduBoardChatRailCollapsedProvider);
    _syncRailCollapseAnimation(context, railCollapsed, openingFreshSplit: openingFreshSplit);
    // Resizing below 840dp unmounts the bubble and cancels its timer, but keeps
    // the split request alive. Retire the hint even if it loads after resize.
    final railHint = splitOpen && ref.watch(eduBoardChatRailHintProvider);
    if (railHint && !splitCapable) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_currentSplitCapable) ref.read(eduBoardChatRailHintProvider.notifier).dismiss();
      });
    }
    _syncRailPeekAnimation(context, railCollapsed && railHint);
    final splitVisual = splitActive || _splitMounted;
    final baseTheme = Theme.of(context);
    final activeSurface = edu
        ? resolveEduBoardSurface(ref.watch(eduBoardActiveSurfaceProvider), baseTheme.brightness)
        : EduBoardSurface.whiteboard;
    final railTheme = splitVisual ? eduBoardRailTheme(baseTheme, activeSurface) : baseTheme;
    final studio = railTheme.extension<EduStudioPalette>();
    final splitDividerColor = studio?.hairline ?? eduBoardSurfaceHairline(activeSurface);
    final boardSurfaceBg = studio?.boardPaper ?? eduBoardSurfaceCanvasColor(activeSurface);
    final quickExitPrompt = edu && !splitVisual ? ref.watch(eduBoardQuickExitPromptProvider) : null;
    final rawAutoPrompt = edu && !splitVisual && sessionId != null ? ref.watch(eduBoardAutoPromptProvider) : null;
    final autoPrompt =
        rawAutoPrompt != null && rawAutoPrompt.sessionId == sessionId && (rawAutoPrompt.isAsking || rawAutoPrompt.wantsAutoOpen)
            ? rawAutoPrompt
            : null;
    final narrow = viewport.narrow || splitActive;
    final composerOpens = viewport.composerOpens || splitActive;
    // Where a new conversation starts (the drawer's workspace, else the one a
    // remote host falls back to, so the host's start directory is never silent).
    final newChat = sessionId == null;
    final workspace =
        ref.watch(selectedWorkspaceProvider) ?? (newChat ? ref.watch(recentWorkspaceForNewChatProvider) : null);
    final inHostDefault = newChat && workspace == null && ref.watch(newChatInHostDefaultProvider);
    // A one-shot subagent takes no messages: DSH Web shows it read-only.
    final readOnly =
        sessionId != null &&
        ref.watch(subagentParentProvider(sessionId).select((p) => p?.address.mode == SubagentMode.oneShot));
    // A subagent conversation: 「‹ 上级对话」 takes the menu key's place, so
    // the 新对话 key would have nothing to mirror.
    final isChild = sessionId != null && ref.watch(subagentParentProvider(sessionId).select((p) => p != null));
    // A dev server still running after the turn: said under the title, as DSH Web's header does.
    final liveJobs = sessionId == null
        ? 0
        : ref.watch(jobsProvider(sessionId).select((jobs) => jobs.value?.where((job) => job.live).length ?? 0));
    // Commands running on another computer: that computer and its folder
    // take the folder's place, since the folder is the one over there. Only
    // the phone's engine runs on the phone's saved computers, so the header
    // asks only then; elsewhere the side panel row shows it.
    final canRunElsewhere = local && ref.watch(hostsProvider.select((hosts) => hosts.ssh.isNotEmpty));
    final execHost = sessionId == null || !canRunElsewhere ? null : ref.watch(execHostStateProvider(sessionId)).value;
    final headerDetails = edu
        ? const <String>[]
        : [
            if (!local) hostLabel(host.kind, ref.watch(hostNameProvider(host))),
            if (liveJobs > 0) l10n.chatHeaderJobs(liveJobs),
            if (execHost != null && execHost.selection != null)
              execHostLabel(l10n, execHost, phone: local)
            else if (narrow && !isChild)
              ?folderLabel(
                ref.watch(
                  sessionsProvider.select(
                    (s) => s.value?.where((session) => session.sessionId == sessionId).firstOrNull?.cwd,
                  ),
                ),
              ),
          ];
    // 生成模式: this conversation's, and what the host can do.
    final generate = ref.watch(generateModeProvider.select((m) => m.byKey[_draftKey]));
    final mediaReady = ref.watch(mediaPluginProvider) == MediaPluginState.ready;
    // What the catalogue really offers here (§4.3): a picture can go in as a
    // reference, or as a video's first frame, only where a model takes one.
    final mediaEdit =
        mediaReady &&
        ref.watch(
          mediaCatalogProvider.select((c) => c.of(GenerateKind.image).any((e) => e.model.edit || e.model.maxRefs > 0)),
        );
    final mediaVideo =
        mediaReady &&
        ref.watch(
          mediaCatalogProvider.select(
            (c) => c.of(GenerateKind.video).any((e) => e.model.firstFrame || e.model.maxRefs > 0),
          ),
        );
    final generateModel = generate == null
        ? null
        : ref.watch(mediaCatalogProvider.select((c) => c.resolve(generate.model, generate.kind)?.model));
    // 引用追问: the passage waiting above this conversation's composer.
    final quote = ref.watch(composerQuoteProvider.select((quotes) => quotes[_draftKey]));
    // Mirror _send for ordinary text; attachments, quotes and generation
    // stay messages even while a question is waiting.
    final answerInComposer =
        (chat?.singleQuestion ?? false) && approval == null && _drafts.isEmpty && quote == null && generate == null;
    final modelDefaultWarning = sessionId != null && chat?.error == null && (chat?.defaultModelSaveFailed ?? false);
    final error = sessionId == null
        ? _localError?.text
        : chat?.error ?? (modelDefaultWarning ? l10n.engineModelDefaultSaveFailed : null);
    final errorDetail = sessionId == null ? _localError?.detail : chat?.errorDetail;
    // An error wins the slot; a notice shows when there is none.
    final notice = error == null && sessionId != null ? chat?.notice : null;
    final running = chat?.running ?? false;
    final outerFrame = BackdropFrame.maybeOf(context);
    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    Widget backdrop(Widget child) {
      final framed = widget.backdrop ? WallpaperBackdrop(child: child) : child;
      return _toTop == null ? framed : PrimaryScrollController(controller: _toTop, child: framed);
    }

    final showEduDesk = edu && !idleBlank && !failureCard && !splitActive && sessionId == null;
    final deskLedger = showEduDesk
        ? (ref.watch(studyLedgerProvider).value ?? StudyLedger.empty)
        : StudyLedger.empty;
    final deskBookshelf = showEduDesk ? ref.watch(eduBookshelfProvider) : EduBookshelfState.empty;
    final deskOnboarding = showEduDesk ? ref.watch(eduOnboardingProvider) : const EduOnboardingState();
    final deskBoardTutorial = showEduDesk
        ? ref.watch(eduHomeBoardTutorialProvider)
        : const EduHomeBoardTutorialState();
    final showFirstDayChecklist = showEduDesk && eduShouldShowDeskFirstDayChecklist(deskOnboarding);
    final showReplayOnboardingEntry = showEduDesk && eduShouldShowDeskReplayOnboarding(deskOnboarding);

    final railChild = AnimatedTheme(
      data: railTheme,
      duration: reducedMotion ? Duration.zero : const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      child: EduBoardSplitHostScope(
        canSplit: splitCapable,
        onSubmitInkVision: (snapshot, prompt) => _injectInkVision(hostScope, sessionId, snapshot, prompt),
        onFollowUp: edu && !readOnly ? _followUpFor(sessionId) : null,
        child: Builder(
          builder: (railContext) {
            final railEffectiveTheme = Theme.of(railContext);
            // A phone on its side typing: the header and the dock step aside.
            final typing = ChatChrome.typingOf(railContext);
            // 「自动允许中」/「完全权限」 ride on the bar right above the composer, not a
            // row of their own: beside the activity strip while a reply generates, at
            // the start of the capsule row otherwise. Their own row only where neither
            // shows (read only; a phone on its side typing folds both away).
            final pillsBesideStrip = sessionId != null && running && !typing;
            final pillsInCapsules = !readOnly && !running && !typing && !edu;
            final composerPills = _composerPills(
              railContext,
              sessionId,
              autoApprove: chat?.autoApprove ?? false,
              generate: readOnly ? null : generate,
              risk: !pillsBesideStrip,
              edu: edu,
            );
            final headerHeight = ChatChrome.headerHeightOf(railContext, typing: typing);
            final sprintState = activeSprint == null
                ? null
                : EduSprintSessionState(
                    subject: activeSprint.subject,
                    totalMinutes: activeSprint.totalMinutes,
                    remainingSeconds: activeSprint.remainingSeconds,
                    currentIndex: activeSprint.currentIndex,
                    totalQuestions: activeSprint.totalQuestions,
                    independentPassed: activeSprint.passedIds.length,
                    assistedCount: activeSprint.assistedIds.length,
                    paused: activeSprint.paused,
                    nextQuestionPreview: activeSprint.nextQuestionPreview,
                  );
            ChatHeader buildChatHeader({required bool deskHasBoard}) => ChatHeader(
              hideDeskTitle: edu && sessionId == null && connected && !failureCard,
              scrolledUnder: sessionId == null ? null : _edges.scrolledUnder,
              title: title,
              status: status,
              sessionStatus: local ? null : sessionStatus,
              detail: headerDetails.isEmpty ? null : headerDetails.join(' · '),
              onOpenDrawer: widget.onOpenDrawer,
              back: widget.back,
              onNewChat: sessionId == null || isChild || widget.back != null
                  ? null
                  : () {
                      Feel.tick();
                      ref.read(currentSessionProvider.notifier).select(null);
                    },
              onCall: isChild || isDesktop || edu ? null : _callFromHeader,
              onBoard: isChild || !edu || deskHasBoard ? null : () => _openEduBoard(sessionId, toggle: true),
              compactRail: splitActive,
              boardOpen: splitActive,
              hideIdleStatus: edu,
              // The title pill opens the whole session's details (on a
              // wide window it folds and unfolds the panel beside us).
              onTitleTap:
                  edu || sessionId == null ? null : () => SessionDetailPage.open(railContext, sessionId, toggle: true),
              // A phone's conversation has no room for it beside its title: the
              // model is shown and picked at the composer's foot while typing.
              // A new chat's title is only 「新对话」, so the model takes the
              // header's right like on a wide window — picked before typing,
              // once there is an engine to send to.
              trailing: narrow && (sessionId != null || !connected)
                  ? null
                  : ModelChip(
                      selection: sessionId == null ? pendingModel : chat?.model,
                      onSelected: _modelTarget(),
                      grouped: true,
                    ),
            );
            final Widget chatHeader = showEduDesk && connected
                ? LayoutBuilder(
                    builder: (headerContext, constraints) {
                      final paneWidth = constraints.maxWidth.isFinite
                          ? constraints.maxWidth
                          : MediaQuery.sizeOf(headerContext).width;
                      return buildChatHeader(deskHasBoard: EduStudyDesk.hasBoardCard(paneWidth));
                    },
                  )
                : buildChatHeader(deskHasBoard: false);
            // Estimate only to decide when to fold. ChatLayout reserves the actual header height.
            final keyboard = MediaQuery.viewInsetsOf(railContext).bottom;
            final sprintTextScale = MediaQuery.textScalerOf(railContext).scale(1.0);
            final sprintHeightEstimate = sprintState == null
                ? 0.0
                : math.max(
                    ((narrow ? 156.0 : 116.0) * sprintTextScale).clamp(116.0, 210.0),
                    EduSprintBar.estimatedTopInset(
                      state: sprintState,
                      barOuterWidth: splitActive
                          ? 384.0
                          : math.min(
                              math.max(0.0, MediaQuery.sizeOf(railContext).width - 24.0),
                              AppSpace.floatingWidth,
                            ),
                      textScale: sprintTextScale,
                      showEarlySummary: !sprintState.isLastQuestion,
                      showCancel: true,
                    ),
                  );
            final compactSprint = activeSprint != null &&
                keyboard > 0 &&
                MediaQuery.sizeOf(railContext).height - keyboard <
                    ChatHeader.heightOf(railContext) + sprintHeightEstimate + 160;
            final bodyInset = activeSprint != null && !typing ? AppSpace.sm : headerHeight;
            final headerWidget = activeSprint == null || sprintState == null
                ? chatHeader
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      chatHeader,
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: AppSpace.floatingWidth),
                            child: EduSprintBar(
                              timerOnly: compactSprint,
                              state: sprintState,
                              surface: splitVisual ? activeSurface : null,
                              onTogglePause: () => ref.read(eduSprintControllerProvider.notifier).togglePause(),
                              onDefer: () {
                                final prevId = activeSprint.currentQuestion?.id;
                                ref.read(eduSprintControllerProvider.notifier).deferCurrent();
                                final next = ref.read(eduSprintControllerProvider);
                                if (next != null && next.currentQuestion?.id != prevId) {
                                  _loadSprintQuestionPrompt(next, toast: '已暂放本题，载入下一题');
                                } else {
                                  _composerToast('已标记「稍后再看」');
                                }
                              },
                              onNext: () {
                                final prevId = activeSprint.currentQuestion?.id;
                                ref.read(eduSprintControllerProvider.notifier).nextQuestion();
                                final next = ref.read(eduSprintControllerProvider);
                                if (next != null && next.currentQuestion?.id != prevId) {
                                  _loadSprintQuestionPrompt(next);
                                }
                              },
                              onViewSummary: () => unawaited(_showSprintSummary(railContext, activeSprint)),
                              onCancel: _cancelSprint,
                            ),
                          ),
                        ),
                      ),
                    ],
                  );

            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: dshSystemOverlay(railEffectiveTheme.brightness),
              child: backdrop(
                Scaffold(
                  backgroundColor: splitVisual ? railEffectiveTheme.scaffoldBackgroundColor : Colors.transparent,
                  resizeToAvoidBottomInset: true,
                  // The pet stands over the page on the capsules above the
                  // composer (they report themselves with PetPerch).
                  body: NativeComposerScope(
                    host: _nativeHost,
                    ref: ref,
                    child: PetStage(
                      sessionId: sessionId,
                      aside: typing,
                      child: ChatChrome(
                        edges: _edges,
                        veiled: sessionId != null && !idleBlank,
                        aside: typing,
                        reserveHeader: activeSprint != null,
                        body: sessionId == null || idleBlank
                            ? showEduDesk
                                ? Padding(
                                    padding: EdgeInsets.only(
                                      top: bodyInset,
                                      bottom: ChatLayout.overlap,
                                    ),
                                    child: Consumer(
                                      builder: (deskContext, deskRef, _) {
                                        final sidebarOpen = isDesktop
                                            ? !deskRef.watch(desktopLayoutProvider.select((l) => l.folded))
                                            : AdaptiveChrome.maybeOf(deskContext)?.layout.left == LeftPane.sidebar;
                                        return EduStudyDesk(
                                          ledger: deskLedger,
                                          subjects: _buildDeskSubjects(deskBookshelf, deskLedger, DateTime.now()),
                                          compactRail: false,
                                          hideSubjectShelf: sidebarOpen,
                                          hideImportCard: sidebarOpen,
                                          connected: connected,
                                          connectionBanner: _buildEduDeskConnectionBanner(
                                            railContext,
                                            connected: connected,
                                            connecting: connAsync.isLoading,
                                            starting: starting,
                                            tidying: tidying,
                                            onReconnect: connAsync.hasError && !connAsync.isLoading && !failureCard
                                                ? _reconnect
                                                : null,
                                            idle: idle ?? (conn != null && !conn.hasDsh ? _noDshAction(host) : null),
                                          ),
                                          boardSurface: activeSurface,
                                          showBoardTutorial: deskBoardTutorial.showTutorial,
                                          onBoardTutorialDisplayed: connected && deskBoardTutorial.loaded
                                              ? ref.read(eduHomeBoardTutorialProvider.notifier).markFirstVisitDisplayed
                                              : null,
                                          dueRetestCount: deskLedger.dueRetestCount(),
                                          onOpenBoard: () {
                                            ref.read(eduHomeBoardTutorialProvider.notifier).markCompleted();
                                            _openEduBoard(sessionId);
                                          },
                                          onStartBoardLecture: () {
                                            ref.read(eduHomeBoardTutorialProvider.notifier).markCompleted();
                                            _openEduBoard(sessionId, autoStartLecture: true);
                                          },
                                          onDismissBoardTutorial: () =>
                                              ref.read(eduHomeBoardTutorialProvider.notifier).markCompleted(),
                                          onReplayBoardTutorial: () => _openEduBoard(
                                            sessionId,
                                            doc: eduSampleBoard(id: 'edu-sample-board'),
                                          ),
                                          onImportMaterial: () => unawaited(_openMaterialIntake()),
                                          captureDropScope: _captureMaterialDrop,
                                          onDropFile: deskBoardTutorial.loaded
                                              ? (file) => unawaited(_openMaterialIntake(initialFile: file))
                                              : null,
                                          onDropFileError: _composerToast,
                                          onSubmitBoardTopic: _submitHomeBoardTopic,
                                          onStartSprint: () => unawaited(_startQuickSprint()),
                                          onToggleStepHint: _toggleStepHintMode,
                                          stepHintActive: _stepHintOnly,
                                          onSearchSource: () => unawaited(_openSourceSearch()),
                                          onResumeLast: (item) => unawaited(_resumeDeskItem(item)),
                                          onOpenSubject: _openDeskSubject,
                                          onOpenDueRetest: () => unawaited(_openDueRetestPrompt()),
                                          onboardingProfile: showFirstDayChecklist ? deskOnboarding.profile : null,
                                          onTriggerMilestone: showFirstDayChecklist
                                              ? (milestone) => _handleFirstDayMilestone(milestone, deskOnboarding.profile)
                                              : null,
                                          onDismissFirstDayChecklist: showFirstDayChecklist
                                              ? () => unawaited(ref.read(eduOnboardingProvider.notifier).dismissChecklist())
                                              : null,
                                          onReplayOnboarding: showReplayOnboardingEntry
                                              ? () => unawaited(_replayEduOnboarding())
                                              : null,
                                        );
                                      },
                                    ),
                                  )
                                : Padding(
                                    padding: EdgeInsets.only(
                                      top: bodyInset,
                                      bottom: ChatLayout.overlap,
                                    ),
                                    child: Align(
                                      alignment: const Alignment(0, -0.25),
                                      child: SingleChildScrollView(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            // The on-device engine stopped on its
                                            // own (a remote host has its own errors).
                                            if (failureCard)
                                              const EngineFailureCard(padding: EdgeInsets.fromLTRB(16, 0, 16, 20)),
                                            ChatEmptyState(
                                              connected: connected,
                                              subtitle: edu && connected ? '' : null,
                                              suggestions: ref.watch(settingsProvider.select((s) => s.chatSuggestions))
                                                  ? (edu ? eduDefaultSuggestions : defaultSuggestions)
                                                  : const [],
                                              tips: edu
                                                  ? eduDefaultTips()
                                                  : defaultTips(
                                                      hidden: ref.watch(slimModeProvider.select((s) => s.hidden)),
                                                    ),
                                              connecting: connAsync.isLoading,
                                              starting: starting,
                                              tidying: tidying,
                                              idle: idle ?? (conn != null && !conn.hasDsh ? _noDshAction(host) : null),
                                              onReconnect: connAsync.hasError && !connAsync.isLoading && !failureCard
                                                  ? _reconnect
                                                  : null,
                                              onSuggestion: _onSuggestion,
                                              compactRail: splitActive,
                                              onOpenBoard: edu && !splitActive ? () => _openEduBoard(sessionId) : null,
                                              onStartBoardLecture: edu && !splitActive
                                                  ? () => _openEduBoard(sessionId, autoStartLecture: true)
                                                  : null,
                                              onResumeLast: edu ? (item) => unawaited(_resumeDeskItem(item)) : null,
                                              options: edu
                                                  ? null
                                                  : NewChatOptions(
                                                      folderLabel: !hasFolders
                                                          ? null
                                                          : newFolder == null
                                                          ? railContext.l10n.shellFolders
                                                          : railContext.l10n.shellFolderLabel(newFolder.name),
                                                      onFolder: hasFolders ? _pickNewChatFolder : null,
                                                    ),
                                              workspace: edu
                                                  ? null
                                                  : workspace != null
                                                  ? workspaceTitle(workspace)
                                                  : inHostDefault
                                                  ? railContext.l10n.viewEmptyHostDefaultDirectory
                                                  : null,
                                              onWorkspace: edu
                                                  ? null
                                                  : () => showWorkspaceSheet(
                                                    railContext,
                                                    onManage: () {
                                                      dismissEditableFocus();
                                                      Navigator.of(railContext).push(
                                                        MaterialPageRoute<void>(
                                                          builder: (_) => const WorkspacesPage(),
                                                        ),
                                                      );
                                                    },
                                                  ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  )
                            : ChatTextScale(
                                child: MediaCardActions(
                                  regenerate: readOnly ? null : (meta) => unawaited(_regenerateMedia(sessionId, meta)),
                                  revise: readOnly || !mediaReady ? null : _reviseMedia,
                                  edit: readOnly || !mediaEdit
                                      ? null
                                      : (meta, item) => unawaited(_reuseMedia(sessionId, meta, item, video: false)),
                                  makeVideo: readOnly || !mediaVideo
                                      ? null
                                      : (meta, item) => unawaited(_reuseMedia(sessionId, meta, item, video: true)),
                                  // Keyed by conversation: opening another one fades it in.
                                  child: FluidFadeIn(
                                    key: ValueKey(sessionId),
                                    child: NotificationListener<ScrollMetricsNotification>(
                                      onNotification: (n) {
                                        if (n.depth == 0) _edges.reportBottom(n.metrics);
                                        return false;
                                      },
                                      child: NotificationListener<ScrollNotification>(
                                        onNotification: (n) {
                                          if (n.depth == 0) _edges.reportBottom(n.metrics);
                                          return false;
                                        },
                                        child: ChatList(
                                          key: ValueKey((hostScope, sessionId)),
                                          sessionId: sessionId,
                                          toTop: _toTop,
                                          topInset: bodyInset,
                                          bottomInset: ChatLayout.overlap,
                                          scrolledUnder: _edges.scrolledUnder,
                                          onWithdraw: (prompt) => _withdraw(hostScope, sessionId, prompt),
                                          onSendNow: (prompt) => _sendNow(hostScope, sessionId, prompt),
                                          onEditPrompt: (text) {
                                            if (_matchesHostScope(hostScope)) _compose(text);
                                          },
                                          onResend: (id, text, images, {send = true}) =>
                                              _resend(hostScope, id, text, images, send: send),
                                          onQuote: readOnly ? null : (passage) => _quote(hostScope, sessionId, passage),
                                          onEduAskSelection: edu && !readOnly && widget.back == null && !isChild
                                              ? (passage) => _applyEduSelectionPlan(
                                                  hostScope,
                                                  sessionId,
                                                  planEduAskSelection(selected: passage, currentDraft: _input.value),
                                                )
                                              : null,
                                          onEduBoardSelection: edu && !readOnly && widget.back == null && !isChild
                                              ? (passage) => _applyEduSelectionPlan(
                                                  hostScope,
                                                  sessionId,
                                                  planEduBoardSelection(selected: passage, currentDraft: _input.value),
                                                )
                                              : null,
                                          onToast: _composerToast,
                                          onSwitchModel: readOnly ? null : _switchModel,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                        pluginOverlay: _ZeroInsetPluginOverlay(sessionId: sessionId),
                        header: KeyedSubtree(key: _cornerToastHeader, child: headerWidget),
                        palette: ListenableBuilder(
                          listenable: Listenable.merge([_slashDraft, _mentions]),
                          builder: (paletteContext, _) {
                            // The `@` word at the caret wins over a "/" line.
                            final editing = _fullscreenDraft && !readOnly;
                            final live = connected && !readOnly && !editing;
                            final mention = live && _mentions.isOpen;
                            final content = live && !mention ? _slashContent(commands) : null;
                            // The pet steps aside while a panel is up.
                            final sendToolbarOpen =
                                _sendToolbar != null &&
                                !readOnly &&
                                connected &&
                                (chat?.running ?? false) &&
                                AppMotion.dynamicToolbar(paletteContext);
                            return PopScope<Object?>(
                              canPop: !editing && content == null && !sendToolbarOpen,
                              onPopInvokedWithResult: (didPop, _) {
                                if (!didPop) {
                                  if (editing) {
                                    _setDraftEditor(false);
                                  } else if (sendToolbarOpen) {
                                    _dismissSendToolbar();
                                  } else {
                                    _dismissSlashPalette();
                                  }
                                }
                              },
                              child: PaletteSwitcher(
                                active: mention || content != null,
                                child: mention
                                    ? MentionPicker(key: const ValueKey('mention'), controller: _mentions)
                                    : content == null
                                    ? const SizedBox(key: ValueKey('none'), width: double.infinity)
                                    : TextFieldTapRegion(
                                        key: ValueKey(content is PaletteHint),
                                        groupId: _composerGroup,
                                        onTapOutside: (_) => _dismissSlashPalette(),
                                        child: SlashPalette(content: content, onPick: _pick),
                                      ),
                              ),
                            );
                          },
                        ),
                        composer: [
                          // Banners are capsules too: the pet stands on
                          // the topmost one (an empty slot is 0 high).
                          PetPerch(
                            kind: PerchKind.banner,
                            child: SmoothSize(
                              duration: AppMotion.of(railContext, AppMotion.standard),
                              curve: AppMotion.std,
                              alignment: Alignment.bottomCenter,
                              child: connected && sessionId != null && !(chat?.controlReady ?? true)
                                  ? Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: ErrorBanner(
                                        maxLines: null,
                                        info: !(chat?.streamLost ?? false),
                                        message: chat?.streamLost ?? false
                                            ? chat?.syncError ?? l10n.stateChatSyncInterrupted
                                            : l10n.stateChatSynchronizing,
                                        action: chat?.resyncing ?? false
                                            ? null
                                            : (
                                                label: l10n.stateChatSyncRetry,
                                                onPressed: () {
                                                  unawaited(ref.read(chatProvider(sessionId).notifier).resync());
                                                },
                                              ),
                                      ),
                                    )
                                  : error == null && notice == null
                                  ? const SizedBox(width: double.infinity)
                                  : notice != null
                                  ? Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: ErrorBanner(
                                        info: true,
                                        message: notice,
                                        onDismiss: () => ref.read(chatProvider(sessionId!).notifier).dismissNotice(),
                                      ),
                                    )
                                  : Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: ErrorBanner(
                                        message: error!,
                                        details: edu ? null : errorDetail,
                                        onDismiss: () {
                                          if (sessionId == null) {
                                            setState(() => _localError = null);
                                          } else if (modelDefaultWarning) {
                                            ref.read(chatProvider(sessionId).notifier).dismissDefaultModelSaveWarning();
                                          } else {
                                            ref.read(chatProvider(sessionId).notifier).dismissError();
                                          }
                                        },
                                      ),
                                    ),
                            ),
                          ),
                          PetPerch(
                            kind: PerchKind.banner,
                            child: SmoothSize(
                              duration: AppMotion.of(railContext, AppMotion.standard),
                              curve: AppMotion.std,
                              alignment: Alignment.bottomCenter,
                              child: connected ? const _BalanceBannerSlot() : const SizedBox(width: double.infinity),
                            ),
                          ),
                          // Safe mode / trial banner; draws nothing otherwise.
                          const PetPerch(
                            kind: PerchKind.banner,
                            child: SafeModeBanner(padding: EdgeInsets.only(bottom: 8)),
                          ),
                          const PetPerch(
                            kind: PerchKind.banner,
                            child: RootMaintenanceBanner(padding: EdgeInsets.only(bottom: 8)),
                          ),
                          if (!edu)
                            PetPerch(
                              kind: PerchKind.banner,
                              child: SmoothSize(
                                duration: AppMotion.of(railContext, AppMotion.standard),
                                curve: AppMotion.std,
                                alignment: Alignment.bottomCenter,
                                child: connected && sessionId != null
                                    ? UnknownResultsBanner(
                                        sessionId: sessionId,
                                        padding: const EdgeInsets.only(bottom: 8),
                                      )
                                    : const SizedBox(width: double.infinity),
                              ),
                            ),
                          if (!edu)
                            SmoothSize(
                              duration: AppMotion.of(railContext, AppMotion.standard),
                              curve: AppMotion.std,
                              alignment: Alignment.bottomCenter,
                              child: sessionId != null && !readOnly
                                  ? PhoneSkillBanner(sessionId: sessionId, padding: const EdgeInsets.only(bottom: 8))
                                  : const SizedBox(width: double.infinity),
                            ),
                          if (edu)
                            SmoothSize(
                              duration: AppMotion.of(railContext, AppMotion.standard),
                              curve: AppMotion.std,
                              alignment: Alignment.bottomCenter,
                              child: autoPrompt == null
                                  ? const SizedBox(width: double.infinity)
                                  : Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: _EduBoardAutoPromptBanner(
                                        key: ValueKey('edu-board-auto-prompt-${autoPrompt.phase.name}'),
                                        prompt: autoPrompt,
                                        onOpenBoard: () {
                                          Feel.tick();
                                          ref.read(eduBoardAutoPromptProvider.notifier).chooseOpenBoard();
                                        },
                                        onStayInChat: () {
                                          Feel.tick();
                                          ref.read(eduBoardAutoPromptProvider.notifier).chooseStayInChat();
                                        },
                                        onDismiss: () {
                                          Feel.tick();
                                          ref.read(eduBoardAutoPromptProvider.notifier).dismissToDefault();
                                        },
                                      ),
                                    ),
                            ),
                          if (edu)
                            SmoothSize(
                              duration: AppMotion.of(railContext, AppMotion.standard),
                              curve: AppMotion.std,
                              alignment: Alignment.bottomCenter,
                              child: quickExitPrompt == null
                                  ? const SizedBox(width: double.infinity)
                                  : Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: _EduBoardQuickExitBanner(
                                        key: const ValueKey('edu-board-quick-exit-prompt'),
                                        onKeepAuto: () {
                                          Feel.tick();
                                          ref
                                              .read(eduBoardExpandPolicyProvider.notifier)
                                              .setPolicy(EduBoardExpandPolicy.autoConfirmed);
                                          ref.read(eduBoardQuickExitPromptProvider.notifier).dismiss();
                                        },
                                        onSwitchManual: () {
                                          Feel.tick();
                                          ref
                                              .read(eduBoardExpandPolicyProvider.notifier)
                                              .setPolicy(EduBoardExpandPolicy.manualLocked);
                                          ref.read(eduBoardQuickExitPromptProvider.notifier).dismiss();
                                        },
                                        onDismiss: () {
                                          Feel.tick();
                                          ref.read(eduBoardQuickExitPromptProvider.notifier).dismiss();
                                        },
                                      ),
                                    ),
                            ),
                          SmoothSize(
                            duration: AppMotion.of(railContext, AppMotion.standard),
                            curve: AppMotion.std,
                            alignment: Alignment.bottomLeft,
                            child: switch (pillsInCapsules ? null : composerPills) {
                              final pill? => Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: PetPerch(kind: PerchKind.banner, child: pill),
                                ),
                              ),
                              null => const SizedBox(width: double.infinity),
                            },
                          ),
                          // The status bars as one deck: the todo and
                          // goal bars (official input dock), the
                          // activity strip, a plugin's status line;
                          // each zero high when empty. Folded, they take
                          // one row (dock_stack.dart). They fold away
                          // while a phone on its side types.
                          DockAside(
                            aside: typing,
                            child: BackdropGroup(
                              child: DockStack(
                                cards: [
                                  if (sessionId != null) ...[
                                    if (!edu) TimelineDockSlot(sessionId: sessionId),
                                    TodoDockSlot(sessionId: sessionId),
                                    if (!edu) GoalDockSlot(sessionId: sessionId),
                                    ActivityStripSlot(
                                      sessionId: sessionId,
                                      onTap: () => _openRunningTrajectory(sessionId),
                                      // The todo bar shows it, unless it is folded behind the strip.
                                      todoProgress: ref.watch(dockFoldedProvider),
                                    ),
                                  ],
                                  // It gives the activity strip its place while a reply generates.
                                  if (!readOnly && !edu) ComposerStripSlot(sessionId: sessionId, visible: !running),
                                ],
                                accessory: pillsBesideStrip
                                    ? _stripRisk(railContext, sessionId, autoApprove: chat?.autoApprove ?? false, edu: edu)
                                    : null,
                              ),
                            ),
                          ),
                          // The capsules (ui.json's and plugins'), led
                          // by the chat's pills; they step aside while a
                          // reply generates; nothing at all without any.
                          if (!readOnly && !edu)
                            DockAside(
                              aside: typing,
                              child: NativeComposerBar(
                                sessionId: sessionId,
                                visible: !running,
                                leading: pillsInCapsules ? composerPills : null,
                                strip: false,
                              ),
                            ),
                          if (_preparedPhoneSkill case final prepared?)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: GlassSurface(
                                tier: GlassTier.card,
                                borderRadius: AppShape.radiusLg,
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(l10n.phoneSkillReplayReview, style: railEffectiveTheme.textTheme.titleSmall),
                                    const SizedBox(height: 6),
                                    SelectableText(prepared.text, style: railEffectiveTheme.textTheme.bodyMedium),
                                    const SizedBox(height: 10),
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      children: [
                                        TextButton(
                                          onPressed: _phoneSkillSending
                                              ? null
                                              : () => setState(_dropPreparedPhoneSkill),
                                          child: Text(l10n.commonClose),
                                        ),
                                        const SizedBox(width: 8),
                                        FilledButton(
                                          onPressed: _phoneSkillSending || readOnly || !connected
                                              ? null
                                              : _sendPhoneSkill,
                                          child: Text(l10n.phoneSkillReplayQueue),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          if (readOnly)
                            const ReadOnlyBar()
                          else
                            PetCover(
                              active:
                                  _sendToolbar != null &&
                                  connected &&
                                  (chat?.running ?? false) &&
                                  AppMotion.dynamicToolbar(railContext),
                              child: ExpandableToolbar(
                                expanded:
                                    _sendToolbar != null &&
                                    connected &&
                                    (chat?.running ?? false) &&
                                    AppMotion.dynamicToolbar(railContext),
                                expandUpward: true,
                                gap: 8,
                                tapGroupId: _composerGroup,
                                decoratePanel: false,
                                deferEscapeToFocus: _focus,
                                onDismiss: _dismissSendToolbar,
                                panel: SendModeToolbar(onPick: _pickSendToolbarMode, onDictate: _dictateMore),
                                bar: Composer(
                                  // Same-host reconnects must not detach an active hold or its editor.
                                  key: ValueKey((hostScope, sessionId)),
                                  fullscreen: _fullscreenDraft,
                                  onFullscreenChanged: _setDraftEditor,
                                  hardwareEnterSends: ref.watch(settingsProvider.select((s) => s.hardwareEnterSends)),
                                  // The send sound plays from _send, once the message has gone.
                                  sendSound: false,
                                  controller: _input,
                                  groupId: _composerGroup,
                                  // The page's context: Scaffold drops the keyboard inset below.
                                  maxLines: Composer.linesFor(railContext),
                                  focusNode: _focus,
                                  connected: connected,
                                  running: chat?.running ?? false,
                                  stopping: chat?.stopping ?? false,
                                  sessionReady: chat?.controlReady ?? true,
                                  busy: _creating != null || _syncWait != null,
                                  // The header, the tool row and the strip
                                  // already say an approval waits: the hint
                                  // stays the plain one.
                                  waiting: approval != null || question != null,
                                  modeLabel: question == null
                                      ? null
                                      : answerInComposer
                                      ? l10n.chatAnswerMode
                                      : l10n.chatMessageMode,
                                  waitHint: approval != null
                                      ? null
                                      : answerInComposer
                                      ? l10n.chatAnswerHint
                                      : question != null
                                      ? l10n.commonWaitingAnswer
                                      : null,
                                  placeholder: generate != null
                                      ? (_editing && !generate.isVideo
                                            ? l10n.mediaHintEdit
                                            : generate.isVideo
                                            ? l10n.mediaHintVideo
                                            : l10n.mediaHintImage)
                                      : edu
                                      ? (_stepHintOnly
                                            ? '输入卡住的题，只给下一步提示…'
                                            : baseTheme.brightness == Brightness.dark
                                            ? '输入问题…'
                                            : '输入问题，或粘贴题目和讲义…')
                                      : null,
                                  onSend: _send,
                                  onSendOptions: chat?.controlReady ?? true ? _sendOptions : null,
                                  voice: _voice,
                                  onKeyEvent: _composerKey,
                                  onContentInserted: connected ? _pasteContent : null,
                                  onStop: _stop,
                                  hasAttachments: _drafts.isNotEmpty,
                                  leading: TextFieldTapRegion(
                                    groupId: _composerGroup,
                                    child: AttachButton(
                                      onPressed: connected ? _attach : null,
                                      onExpand: _creating == null && _syncWait == null
                                          ? () => _setDraftEditor(true)
                                          : null,
                                      contextFraction: edu ? null : contextFraction,
                                    ),
                                  ),
                                  keyboardInset: MediaQuery.viewInsetsOf(railContext).bottom,
                                  footer: composerOpens && !isChild
                                      ? ComposerModelPill(
                                          selection: sessionId == null ? pendingModel : chat?.model,
                                          onSelected: _modelTarget(),
                                        )
                                      : null,
                                  tray: ComposerTrayStack.maybe(
                                    quote: switch (quote) {
                                      final quote? => QuoteChip(
                                        quote: quote,
                                        onRemove: () {
                                          if (!_ownsComposer(hostScope, sessionId)) return;
                                          _dismissSendToolbar();
                                          ref.read(composerQuoteProvider.notifier).clear(_draftKey);
                                        },
                                      ),
                                      null => null,
                                    },
                                    meta: !edu || generate != null || isEduQuickReferencePrompt(_input.text)
                                        ? null
                                        : (_masteryTier == null && !_stepHintOnly)
                                        ? null
                                        : Wrap(
                                            spacing: 6,
                                            runSpacing: 6,
                                            children: [
                                              if (_stepHintOnly)
                                                EduStepHintDraftChip(
                                                  onRemove: () {
                                                    _dismissSendToolbar();
                                                    setState(() => _stepHintOnly = false);
                                                  },
                                                ),
                                              if (_masteryTier != null)
                                                EduMasteryTierDraftChip(
                                                  tier: _masteryTier!,
                                                  onRemove: () {
                                                    _dismissSendToolbar();
                                                    setState(() => _masteryTier = null);
                                                    _saveDraft();
                                                  },
                                                ),
                                            ],
                                          ),
                                    attachments: _drafts.isEmpty
                                        ? null
                                        : ComposerTray(
                                            items: _drafts,
                                            onRemove: _removeDraft,
                                            onCropDraft: (draft) => unawaited(_cropDraft(draft)),
                                            labels: frameLabels(generate, generateModel, _drafts.length),
                                          ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
    final boardPane = splitVisual
        ? _EduBoardSplitPane(
            key: ValueKey(hostScope),
            sessionId: sessionId,
            onClose: () => ref.read(eduBoardSplitOpenProvider.notifier).close(),
            onQuote: (passage) {
              if (!_ownsComposer(hostScope, sessionId)) return;
              _revealBoardComposer();
              _quote(hostScope, sessionId, passage);
            },
            onFollowUp: _followUpFor(sessionId),
            onSubmitInkVision: (snapshot, prompt) => _injectInkVision(hostScope, sessionId, snapshot, prompt),
            callConversationFactory: _eduBoardCallFactory,
          )
        : null;
    // Keep the chat subtree in a constant 2-child Row slot so opening or
    // closing the split whiteboard never unmounts _ChatScreenState, draft, or scroll.
    return UiTrace(
      scope: 'chat',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final media = MediaQuery.of(context);
          final totalW = constraints.maxWidth.isFinite ? constraints.maxWidth : media.size.width;
          final hasFiniteH = constraints.maxHeight.isFinite;
          final targetChatW = eduBoardChatRailWidth(totalW);
          final targetBoardW = math.max(0.0, totalW - targetChatW);
          final shellBoardW = shellWindow.width > 0
              ? math.max(0.0, shellWindow.width - eduBoardChatRailWidth(shellWindow.width))
              : targetBoardW;
          final baseBoardLayoutW = splitActive
              ? (_stableBoardLayoutW = math.max(targetBoardW, shellBoardW))
              : math.max(_stableBoardLayoutW, math.max(targetBoardW, shellBoardW));
          final outerOrigin = outerFrame?.origin ?? Offset.zero;
          final outerArea = outerFrame?.area ?? media.size;
          return AnimatedBuilder(
            animation: Listenable.merge([_splitAnim, _railCollapseAnim, _railPeekAnim]),
            child: SkillBadgeScope(labels: _catalogSkills, child: railChild),
            builder: (context, child) {
              final t = reducedMotion ? (splitActive ? 1.0 : 0.0) : _splitAnim.value;
              final collapseT = reducedMotion
                  ? (railCollapsed ? 1.0 : 0.0)
                  : Curves.easeOutCubic.transform(_railCollapseAnim.value);
              final peekPx = (splitActive && railCollapsed && !reducedMotion)
                  ? _railPeekWidth(_railPeekAnim.value)
                  : 0.0;
              final effectiveChatW = math.max(targetChatW * (1.0 - collapseT), peekPx);
              final effectiveBoardTargetW = math.max(0.0, totalW - effectiveChatW);
              final reversing = !splitActive && _splitAnim.status == AnimationStatus.reverse;
              final double slotBoardW;
              final double boardT;
              final double railOpacity;
              if (t <= 0.0 || !splitVisual) {
                slotBoardW = 0.0;
                boardT = 0.0;
                railOpacity = 1.0;
              } else if (t >= 1.0) {
                slotBoardW = effectiveBoardTargetW;
                boardT = 1.0;
                railOpacity = 1.0;
              } else if (reversing) {
                final revT = Curves.easeOutCubic.transform(t);
                slotBoardW = effectiveBoardTargetW * revT;
                boardT = revT;
                railOpacity = 1.0;
              } else {
                // Stage 1 (0.0 -> 0.60): Whiteboard expands smoothly to fill the viewport.
                // Stage 2 (0.45 -> 1.0): Right 30% surface-matched chat rail slides in cleanly.
                boardT = const Interval(0.0, 0.60, curve: Curves.easeOutCubic).transform(t);
                final railT = const Interval(0.45, 1.0, curve: Curves.easeOutCubic).transform(t);
                slotBoardW = (boardT * (totalW - effectiveChatW * railT)).clamp(0.0, totalW);
                railOpacity = t < 0.45
                    ? (1.0 - const Interval(0.10, 0.42, curve: Curves.easeOut).transform(t) * 0.42)
                    : (0.58 + 0.42 * railT);
              }
              final effectiveRailOpacity = math.max(
                (railOpacity * (1.0 - collapseT)).clamp(0.0, 1.0),
                (peekPx / 56.0).clamp(0.0, 0.96),
              );
              final railHidden = splitVisual && collapseT > 0.95;
              final slotChatW = math.max(0.0, totalW - slotBoardW);
              final layoutChatW = math.max(slotChatW, math.min(totalW, targetChatW));
              final boardLayoutW = splitActive && t >= 1.0
                  ? math.max(effectiveBoardTargetW, slotBoardW)
                  : math.max(baseBoardLayoutW, math.max(effectiveBoardTargetW, slotBoardW));
              final showBoard = boardPane != null && t > 0.0 && boardLayoutW > 0;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    key: const ValueKey('edu-board-split-slot'),
                    width: slotBoardW,
                    child: showBoard
                        ? ClipRect(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                ColoredBox(color: boardSurfaceBg),
                                OverflowBox(
                                  alignment: Alignment.centerLeft,
                                  minWidth: boardLayoutW,
                                  maxWidth: boardLayoutW,
                                  minHeight: hasFiniteH ? constraints.maxHeight : 0,
                                  maxHeight: hasFiniteH ? constraints.maxHeight : double.infinity,
                                  child: Opacity(
                                    opacity: boardT.clamp(0.0, 1.0),
                                    child: Transform.scale(
                                      scale: 0.94 + 0.06 * boardT,
                                      alignment: Alignment.centerLeft,
                                      child: MediaQuery(
                                        data: columnMedia(
                                          media,
                                          width: boardLayoutW,
                                          leftEdge: true,
                                          rightEdge: collapseT > 0.5,
                                        ),
                                        child: boardPane,
                                      ),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  right: 0,
                                  top: 0,
                                  bottom: 0,
                                  width: 1 / media.devicePixelRatio,
                                  child: IgnorePointer(
                                    child: ColoredBox(
                                      color: splitDividerColor.withValues(
                                        alpha: (boardT * (1.0 - collapseT)).clamp(0.0, 1.0),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  Expanded(
                    key: const ValueKey('edu-chat-split-slot'),
                    child: IgnorePointer(
                      ignoring: railHidden,
                      child: ExcludeSemantics(
                        excluding: railHidden,
                        child: ClipRect(
                          key: _cornerToastChatSlot,
                          child: OverflowBox(
                            alignment: Alignment.centerLeft,
                            minWidth: layoutChatW,
                            maxWidth: layoutChatW,
                            minHeight: hasFiniteH ? constraints.maxHeight : 0,
                            maxHeight: hasFiniteH ? constraints.maxHeight : double.infinity,
                            child: Opacity(
                              opacity: effectiveRailOpacity,
                              child: MediaQuery(
                                data: splitVisual
                                    ? columnMedia(media, width: layoutChatW, leftEdge: false, rightEdge: true)
                                    : media,
                                child: BackdropFrame(
                                  origin: Offset(outerOrigin.dx + slotBoardW, outerOrigin.dy),
                                  area: outerArea,
                                  child: child!,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  /// What sits on the composer's top-left edge: 「自动允许中 ×」 while this
  /// client allows everything, else 「⚠ 完全权限 ›」 for a conversation looser
  /// than 工作区内修改 (unless [risk] is false: they are beside the activity
  /// strip), then the generation mode's capsule; nothing otherwise.
  Widget? _composerPills(
    BuildContext ctx,
    String? sessionId, {
    required bool autoApprove,
    GenerateParams? generate,
    bool risk = true,
    bool edu = false,
  }) {
    final capsule = generate == null
        ? null
        : GenerateCapsule(params: generate, onTap: () => _openGenerateSheet(generate), onExit: _exitGenerate);
    Widget? pill;
    if (!risk) {
      // Beside the activity strip ([_stripRisk]).
    } else if (sessionId != null && autoApprove) {
      pill = AutoApprovePill(onDisable: () => ref.read(chatProvider(sessionId).notifier).setAutoApprove(false));
    } else if (sessionId != null && !edu) {
      final risky = ref.watch(sessionModesProvider(sessionId).select((m) => m.risky ? m.preset : null));
      if (risky != null) {
        // Beside the mode capsule it shrinks to its ⚠ (§4.2).
        pill = PermissionPill(
          preset: risky,
          compact: capsule != null,
          onTap: () => unawaited(showPermissionSheet(ctx, sessionId)),
        );
      }
    }
    if (capsule == null) return pill;
    if (pill == null) return capsule;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        pill,
        const SizedBox(width: GenerateCapsuleMetrics.gap),
        Flexible(child: capsule),
      ],
    );
  }

  /// 「自动允许中」/「完全权限」 beside the activity strip while a reply generates.
  Widget? _stripRisk(BuildContext ctx, String sessionId, {required bool autoApprove, bool edu = false}) {
    if (autoApprove) {
      return StripRiskChip.autoApprove(
        ctx,
        onDisable: () => ref.read(chatProvider(sessionId).notifier).setAutoApprove(false),
      );
    }
    if (edu) return null;
    final risky = ref.watch(sessionModesProvider(sessionId).select((m) => m.risky ? m.preset : null));
    if (risky == null) return null;
    return StripRiskChip.permission(
      ctx,
      preset: risky,
      onTap: () => unawaited(showPermissionSheet(ctx, sessionId)),
    );
  }

  /// A capsule or a plugin's `insert`: into the composer at the caret as a
  /// word of its own, focused. Never sent.
  void _insertText(String text) {
    _input.value = insertComposerToken(_input.value, text);
    _focus.requestFocus();
  }

  /// The activity strip: the running turn's trajectory.
  void _openRunningTrajectory(String sessionId) {
    final turn = ref.read(chatProvider(sessionId)).runningTurn?.turn;
    if (turn == null) return;
    showTrajectorySheet(context, sessionId: sessionId, turn: turn);
  }

  static HeaderStatus _localOfflineStatus({required bool starting, required bool connecting, String? idleLabel}) {
    if (starting) return HeaderStatus(StatusTone.busy, appL10n.chatStarting);
    return connecting
        ? HeaderStatus(StatusTone.busy, appL10n.chatConnecting)
        : HeaderStatus(StatusTone.idle, idleLabel ?? appL10n.commonNotConnected);
  }

  static HeaderStatus? _sessionStatus({
    required bool remote,
    required bool streamLost,
    required bool syncing,
    required DshConnectionState? connection,
    required bool running,
    required bool stopping,
    required String? waiting,
    String? spoken,
  }) {
    final disconnected = remote ? appL10n.stateChatSyncInterrupted : appL10n.chatDisconnected;
    if (streamLost) return HeaderStatus(StatusTone.error, disconnected);
    switch (connection) {
      case DshConnectionState.reconnecting || DshConnectionState.connecting:
        return remote
            ? HeaderStatus(StatusTone.busy, appL10n.stateChatSynchronizing)
            : HeaderStatus(StatusTone.warn, appL10n.chatReconnecting);
      case DshConnectionState.unauthorized || DshConnectionState.closed:
        return HeaderStatus(StatusTone.error, disconnected);
      default:
        break;
    }
    if (syncing) return HeaderStatus(StatusTone.busy, appL10n.stateChatSynchronizing);
    if (stopping) return HeaderStatus(StatusTone.busy, appL10n.commonStopping);
    if (waiting != null) {
      return HeaderStatus(StatusTone.warn, waiting, spoken: spoken);
    }
    if (running) {
      return HeaderStatus(StatusTone.busy, appL10n.chatGenerating, spoken: spoken);
    }
    return null;
  }
}

/// The chat screen's composer, lent to plugin controls and capsules.
class _ChatComposerHost implements NativeComposerHost {
  _ChatComposerHost(this._state);

  final _ChatScreenState _state;

  @override
  String? get sessionId => _state.ref.read(currentSessionProvider);

  @override
  Object get draftOwner => _state._draftScope;

  @override
  String get draft => _state._input.text;

  @override
  void insert(String text) => _state._insertText(text);

  @override
  BuildContext? get context => _state.mounted ? _state.context : null;
}

/// 低余额横幅的位置:没有要说的时候是零高。
class _BalanceBannerSlot extends ConsumerWidget {
  const _BalanceBannerSlot();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final show = ref.watch(balanceProvider.select((b) => b.showBanner));
    if (!show) return const SizedBox(width: double.infinity);
    return const Padding(padding: EdgeInsets.only(bottom: 8), child: LowBalanceBanner());
  }
}

/// Strips outer padding and keyboard viewInsets for [PluginOverlayLayer] inside
/// its own build scope so [ChatScreen.build] does not subscribe to [MediaQuery.of].
class _ZeroInsetPluginOverlay extends StatelessWidget {
  const _ZeroInsetPluginOverlay({required this.sessionId});

  final String? sessionId;

  @override
  Widget build(BuildContext context) => ClipRect(
    child: MediaQuery(
      // The layout already reserves the native chrome and keyboard.
      data: MediaQuery.of(context).copyWith(padding: EdgeInsets.zero, viewInsets: EdgeInsets.zero),
      child: PluginOverlayLayer(sessionId: sessionId),
    ),
  );
}

/// Captures the exact draft & connection ownership when opening the send-mode menu.
class _SendToolbarIntent {
  const _SendToolbarIntent({
    required this.scope,
    required this.sessionId,
    required this.client,
    required this.generation,
    required this.readyNumber,
    required this.text,
    required this.drafts,
    required this.quote,
    required this.stepHintOnly,
    this.masteryTier,
  });

  final Object scope;
  final String sessionId;
  final DshClient? client;
  final MuxGeneration? generation;
  final int? readyNumber;
  final String text;
  final List<DraftAttachment> drafts;
  final String? quote;
  final bool stepHintOnly;
  final EduMasteryTier? masteryTier;
}

Set<String> _archivedEduSubjectNorms(EduBookshelfState bookshelf) => <String>{
  for (final book in bookshelf.archivedBooks) ...[
    book.normalizedName,
    if (book.ledgerSubject != null) normalizeEduSubjectName(book.effectiveLedgerSubject),
  ],
}..removeWhere((n) => n.isEmpty);

@visibleForTesting
List<EduDeskSubjectChip> buildEduDeskSubjectsForTest(
  EduBookshelfState bookshelf,
  StudyLedger ledger,
  DateTime now,
) => _buildDeskSubjects(bookshelf, ledger, now);

List<EduDeskSubjectChip> _buildDeskSubjects(
  EduBookshelfState bookshelf,
  StudyLedger ledger,
  DateTime now,
) {
  final chips = <EduDeskSubjectChip>[];
  final seenSubjects = <String>{};
  final archivedNorms = _archivedEduSubjectNorms(bookshelf);

  for (final book in bookshelf.activeBooks) {
    final matchKeys = <String>{
      book.normalizedName,
      if (book.ledgerSubject != null) normalizeEduSubjectName(book.effectiveLedgerSubject),
    }..removeWhere((n) => n.isEmpty);
    seenSubjects.addAll(matchKeys);
    var pending = 0;
    var due = 0;
    for (final item in ledger.items) {
      final itemNorm = normalizeEduSubjectName(item.subject);
      if (!matchKeys.contains(itemNorm)) continue;
      if (item.pending) pending++;
      if (item.isDueForRetest(now)) due++;
    }
    chips.add(
      EduDeskSubjectChip(
        id: book.id,
        name: book.name,
        pendingCount: pending,
        dueRetestCount: due,
        daysUntilExam: book.daysUntilExam(now),
        materialCount: book.totalMaterials,
      ),
    );
  }

  for (final subj in ledger.subjects) {
    final norm = normalizeEduSubjectName(subj.name);
    if (norm.isEmpty || archivedNorms.contains(norm) || !seenSubjects.add(norm)) continue;
    chips.add(
      EduDeskSubjectChip(
        id: 'ledger-${subj.name}',
        name: subj.name,
        pendingCount: subj.pendingCount,
        dueRetestCount: subj.items.where((i) => i.isDueForRetest(now)).length,
        materialCount: 0,
      ),
    );
  }

  return chips;
}

String? _legacyBoardId(String sessionId, AssistantChatItem item) =>
    item.rowKey == null || item.streaming ? null : '${sessionId}_${item.id}';

EduBoardStreamSnapshot? _messageBoard(
  String sessionId,
  AssistantChatItem item, {
  int? fenceIndex,
}) => parseStreamingEduBoard(
  item.text,
  fenceIndex: fenceIndex,
  fallbackId: '${sessionId}_${item.key}',
  legacyFallbackId: _legacyBoardId(sessionId, item),
);

List<EduBoardDoc> _allClosedEduBoards(String sessionId, List<ChatItem> items) {
  final boards = <EduBoardDoc>[];
  for (final item in items) {
    if (item is AssistantChatItem && item.text.contains('dsh-board')) {
      boards.addAll(
        completedEduBoardFences(
          item.text,
          fallbackId: '${sessionId}_${item.key}',
          legacyFallbackId: _legacyBoardId(sessionId, item),
          acceptStreamDone: true,
        ),
      );
    }
  }
  return boards;
}

class _EduBoardAutoPromptBanner extends StatelessWidget {
  const _EduBoardAutoPromptBanner({
    super.key,
    required this.prompt,
    required this.onOpenBoard,
    required this.onStayInChat,
    required this.onDismiss,
  });

  final EduBoardAutoPromptState prompt;
  final VoidCallback onOpenBoard;
  final VoidCallback onStayInChat;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = DshColors.of(context);

    if (prompt.wantsAutoOpen) {
      return GlassSurface(
        tier: GlassTier.card,
        borderRadius: AppShape.radiusLg,
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        child: Row(
          children: [
            Icon(AppIcons.edit, size: 15, color: scheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                prompt.topic.isNotEmpty
                    ? '后台正在拆解「${prompt.topic}」，板书就绪后自动弹出白板…'
                    : '后台正在拆解思路，板书就绪后自动弹出白板…',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: 6),
            TextButton(
              key: const ValueKey('edu-board-auto-prompt-cancel-pending'),
              onPressed: onStayInChat,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              ),
              child: const Text('改在对话看'),
            ),
          ],
        ),
      );
    }

    final secs = prompt.remainingSecondsCeil;
    final titleText = prompt.topic.isNotEmpty
        ? '要为「${prompt.topic}」自动弹出白板吗？'
        : '要为你自动弹出白板边写边讲吗？';
    final defaultCopy = prompt.defaultWillOpen
        ? '后台正在持续拆解 · ${secs}s 后按习惯自动弹出白板'
        : (prompt.policySnapshot == EduBoardExpandPolicy.learning && prompt.remainingOpensToLearn > 0)
        ? '后台正在持续拆解 · ${secs}s 后默认在对话中讲解（再主动打开 ${prompt.remainingOpensToLearn} 次将默认弹出）'
        : '后台正在持续拆解 · ${secs}s 后默认在对话中讲解';

    return GlassSurface(
      tier: GlassTier.card,
      borderRadius: AppShape.radiusLg,
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(AppIcons.edit, size: 16, color: scheme.primary),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      titleText,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurface,
                        fontWeight: FontWeight.w600,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      defaultCopy,
                      key: const ValueKey('edu-board-auto-prompt-subtitle'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.textTertiary,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Container(
                key: const ValueKey('edu-board-auto-prompt-countdown'),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: ShapeDecoration(
                  color: scheme.primary.withValues(alpha: 0.14),
                  shape: const StadiumBorder(),
                ),
                child: Text(
                  '${secs}s',
                  style: AppType.tabular(
                    theme.textTheme.labelSmall!.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('edu-board-auto-prompt-dismiss'),
                onPressed: onDismiss,
                tooltip: '按默认方案',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(width: 28, height: 28),
                icon: Icon(AppIcons.close, size: 16, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
          const SizedBox(height: 7),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              key: const ValueKey('edu-board-auto-prompt-progress'),
              value: prompt.progress,
              minHeight: 3,
              backgroundColor: scheme.onSurface.withValues(alpha: 0.08),
              valueColor: AlwaysStoppedAnimation<Color>(scheme.primary),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [
              OutlinedButton(
                key: const ValueKey('edu-board-auto-prompt-chat'),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  side: BorderSide(color: scheme.outline),
                  foregroundColor: scheme.onSurface,
                ),
                onPressed: onStayInChat,
                child: const Text('在对话中讲解'),
              ),
              FilledButton(
                key: const ValueKey('edu-board-auto-prompt-open'),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                ),
                onPressed: onOpenBoard,
                child: Text(prompt.defaultWillOpen ? '立即弹出白板' : '自动弹出白板'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EduBoardQuickExitBanner extends StatelessWidget {
  const _EduBoardQuickExitBanner({
    super.key,
    required this.onKeepAuto,
    required this.onSwitchManual,
    required this.onDismiss,
  });

  final VoidCallback onKeepAuto;
  final VoidCallback onSwitchManual;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return GlassSurface(
      tier: GlassTier.card,
      borderRadius: AppShape.radiusLg,
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(AppIcons.edit, size: 16, color: scheme.primary),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '刚刚自动展开了白板，以后遇到讲解白板还要默认自动展开吗？',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurface,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('edu-board-quick-exit-dismiss'),
                onPressed: onDismiss,
                tooltip: '稍后再说',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(width: 28, height: 28),
                icon: Icon(AppIcons.close, size: 16, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [
              OutlinedButton(
                key: const ValueKey('edu-board-quick-exit-manual'),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  side: BorderSide(color: scheme.outline),
                  foregroundColor: scheme.onSurface,
                ),
                onPressed: onSwitchManual,
                child: const Text('改回点磁贴再展开'),
              ),
              FilledButton(
                key: const ValueKey('edu-board-quick-exit-keep'),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                ),
                onPressed: onKeepAuto,
                child: const Text('保持自动展开'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

final class _ResolvedEduBoard {
  const _ResolvedEduBoard({
    required this.doc,
    required this.cues,
    this.branchLinks = const [],
    this.isStreaming = false,
    this.pendingStepTitle,
    this.rawBoardJson,
    this.source,
  });

  final ({String rowKey, int? fenceIndex})? source;
  final EduBoardDoc doc;
  final List<EduBoardCue> cues;
  final List<EduBoardBranchLink> branchLinks;
  final bool isStreaming;
  final String? pendingStepTitle;
  final String? rawBoardJson;
}

_ResolvedEduBoard _resolveEduBoard(
  String? sessionId,
  List<ChatItem> items, {
  int? fenceIndex,
  String? sourceRowKey,
}) {
  EduBoardStreamSnapshot? latestSnap;
  var boardMsgIdx = -1;
  String? rawBoardJson;
  var sameMsgTrailing = '';
  var initialCues = const <EduBoardCue>[];

  if (sessionId != null) {
    final assistantItems = [
      for (final item in items)
        if (item is AssistantChatItem) item,
    ];

    // 1. Locate the latest parseable closed or streaming board (as soon as step 1 closes).
    for (var i = assistantItems.length - 1; i >= 0; i--) {
      final item = assistantItems[i];
      if (sourceRowKey != null && item.key != sourceRowKey) continue;
      if (!item.text.contains('dsh-board')) continue;
      final snap = _messageBoard(sessionId, item, fenceIndex: fenceIndex);
      if (snap != null && snap.completedStepCount > 0) {
        latestSnap = snap;
        boardMsgIdx = i;
        rawBoardJson = snap.fence?.payload;
        sameMsgTrailing = snap.fence?.trailing ?? '';
        break;
      }
    }

    if (latestSnap != null) {
      // Step IDs are local to one board. Ignore even same-message cues preceding its fence.
      for (var i = assistantItems.length - 1; i >= boardMsgIdx; i--) {
        final cues = extractEduBoardCues(i == boardMsgIdx ? sameMsgTrailing : assistantItems[i].text);
        if (cues.isNotEmpty) {
          initialCues = cues;
          break;
        }
      }

      // Fold all closed and still-streaming dsh-board-patch fences emitted after the latest board.
      final patches = <EduBoardPatchOp>[];
      var patchStreaming = false;
      String? patchPendingTitle;
      if (sameMsgTrailing.contains('dsh-board-patch')) {
        final snap = extractStreamingEduBoardPatches(sameMsgTrailing);
        patches.addAll(snap.ops);
        if (snap.isStreaming) {
          patchStreaming = true;
          patchPendingTitle = snap.pendingStepTitle ?? patchPendingTitle;
        }
      }
      for (var i = boardMsgIdx + 1; i < assistantItems.length; i++) {
        final text = assistantItems[i].text;
        if (text.contains('dsh-board-patch')) {
          final snap = extractStreamingEduBoardPatches(text);
          patches.addAll(snap.ops);
          if (snap.isStreaming) {
            patchStreaming = true;
            patchPendingTitle = snap.pendingStepTitle ?? patchPendingTitle;
          }
        }
      }
      final source = (rowKey: assistantItems[boardMsgIdx].key, fenceIndex: latestSnap.fence?.index);
      final baseDoc = latestSnap.doc;
      final isStreaming = !latestSnap.isComplete || patchStreaming;
      final pendingTitle = (!latestSnap.isComplete ? latestSnap.pendingStepTitle : null) ?? patchPendingTitle;
      if (patches.isNotEmpty) {
        final patched = applyEduBoardPatches(
          baseDoc,
          patches,
          existingLinks: baseDoc.branchLinks,
        );
        return _ResolvedEduBoard(
          source: source,
          doc: patched.doc.copyWith(branchLinks: patched.branchLinks),
          cues: initialCues,
          branchLinks: patched.branchLinks,
          isStreaming: isStreaming,
          pendingStepTitle: pendingTitle,
          rawBoardJson: rawBoardJson,
        );
      }
      return _ResolvedEduBoard(
        source: source,
        doc: baseDoc,
        cues: initialCues,
        branchLinks: baseDoc.branchLinks,
        isStreaming: isStreaming,
        pendingStepTitle: pendingTitle,
        rawBoardJson: rawBoardJson,
      );
    }
  }

  final fallback = eduSampleBoard(id: sessionId == null ? 'edu-sample-board' : 'edu-sample-$sessionId');
  return _ResolvedEduBoard(
    doc: fallback,
    cues: initialCues,
    branchLinks: fallback.branchLinks,
  );
}

String _eduBoardSignature(List<ChatItem> items) {
  final buf = StringBuffer();
  for (final item in items) {
    if (item is AssistantChatItem && item.text.contains('dsh-board')) {
      if (buf.isNotEmpty) buf.write('\u0000');
      buf.write(item.text);
    }
  }
  return buf.toString();
}

/// Embedded whiteboard pane in wide split mode. Watches only board/cue/patch text so
/// unrelated streaming tokens in the right-hand chat rail do not rebuild it.
class _EduBoardSplitPane extends ConsumerStatefulWidget {
  const _EduBoardSplitPane({
    super.key,
    required this.sessionId,
    required this.onClose,
    required this.onQuote,
    required this.onFollowUp,
    required this.onSubmitInkVision,
    required this.callConversationFactory,
  });

  final String? sessionId;
  final VoidCallback onClose;
  final ValueChanged<String> onQuote;
  final EduBoardFollowUpHandler onFollowUp;
  final void Function(DraftAttachment snapshot, String prompt) onSubmitInkVision;
  final CallConversation Function({String? sessionId}) callConversationFactory;

  @override
  ConsumerState<_EduBoardSplitPane> createState() => _EduBoardSplitPaneState();
}

class _EduBoardSplitPaneState extends ConsumerState<_EduBoardSplitPane> {
  String? _cachedSessionId;
  String? _cachedSignature;
  late _ResolvedEduBoard _resolved = _ResolvedEduBoard(
    doc: eduSampleBoard(id: 'edu-sample-board'),
    cues: const [],
  );

  @override
  Widget build(BuildContext context) {
    final sessionId = widget.sessionId;
    final request = ref.watch(eduBoardSplitRequestProvider);
    final signature = sessionId == null
        ? ''
        : ref.watch(chatProvider(sessionId).select((s) => _eduBoardSignature(s.items)));
    if (_cachedSessionId != sessionId || _cachedSignature != signature) {
      _cachedSessionId = sessionId;
      _cachedSignature = signature;
      final items = sessionId == null ? const <ChatItem>[] : ref.read(chatProvider(sessionId)).items;
      _resolved = _resolveEduBoard(sessionId, items);
    }

    final matchingRequest =
        request != null && (request.sessionId == null || request.sessionId == sessionId) ? request : null;
    final snapshot = matchingRequest?.archivedSnapshot;
    final ownerSessionId = snapshot == null ? sessionId : snapshot.sessionId;
    final matchesSessionDoc =
        matchingRequest?.doc == null || (snapshot == null && matchingRequest!.doc!.id == _resolved.doc.id);
    final doc = matchesSessionDoc ? _resolved.doc : matchingRequest!.doc!;
    final branchLinks = matchesSessionDoc ? _resolved.branchLinks : doc.branchLinks;
    final isStreaming = matchesSessionDoc ? _resolved.isStreaming : false;
    final pendingStepTitle = matchesSessionDoc ? _resolved.pendingStepTitle : null;
    final rawBoardJson = matchesSessionDoc ? _resolved.rawBoardJson : snapshot?.rawBoardJson;
    final cues = matchingRequest != null && matchingRequest.doc != null && matchingRequest.cues.isNotEmpty
        ? matchingRequest.cues
        : matchesSessionDoc
        ? _resolved.cues
        : const <EduBoardCue>[];
    final autoStartLecture = matchingRequest?.autoStartLecture ?? false;
    final pageKey = snapshot != null
        ? 'edu-split-archive-${matchingRequest!.revision}'
        : autoStartLecture
        ? 'edu-split-lecture-${matchingRequest!.revision}'
        : 'edu-split-board';
    final initialSurface = ref.watch(eduBoardActiveSurfaceProvider);
    final railCollapsed = ref.watch(eduBoardChatRailCollapsedProvider);
    final hasUnreadChat = ref.watch(eduBoardChatRailUnreadProvider);
    final followUpRunning =
        sessionId != null && ref.watch(chatProvider(sessionId).select((s) => s.running));
    final showChatRailHint = ref.watch(eduBoardChatRailHintProvider);

    return EduBoardPage(
      key: ValueKey(pageKey),
      doc: doc,
      initialCues: cues,
      branchLinks: branchLinks,
      isStreaming: isStreaming,
      pendingStepTitle: pendingStepTitle,
      rawBoardJson: rawBoardJson,
      archive: ref.watch(eduBoardArchiveProvider),
      embedded: true,
      onClose: widget.onClose,
      onQuote: widget.onQuote,
      onFollowUp: widget.onFollowUp,
      followUpRunning: followUpRunning,
      study: EduBoardStudy(ProviderScope.containerOf(context, listen: false), ownerSessionId),
      onSubmitInkVision: widget.onSubmitInkVision,
      callConversationFactory: () => widget.callConversationFactory(sessionId: ownerSessionId),
      initialSurface: initialSurface,
      onSurfaceChanged: ref.read(eduBoardActiveSurfaceProvider.notifier).useFallback,
      autoStartLecture: autoStartLecture,
      chatRailCollapsed: railCollapsed,
      hasUnreadChat: hasUnreadChat,
      showChatRailHint: showChatRailHint,
      onDismissChatRailHint: () => ref.read(eduBoardChatRailHintProvider.notifier).dismiss(),
      onToggleChatRail: () => ref.read(eduBoardChatRailCollapsedProvider.notifier).toggle(),
    );
  }
}
