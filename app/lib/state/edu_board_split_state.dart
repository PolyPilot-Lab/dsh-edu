// Split-view state for the DSH-EDU tablet whiteboard (left ~70% board, right ~30% live chat,
// collapsible right chat rail, and adaptive auto-expand learning state machine).
// Kept free of lib/ui/ imports to satisfy test/arch/import_direction_test.dart.

import 'dart:async';
import 'dart:ui' show Brightness;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../board/edu_board_archive.dart' show EduBoardSnapshot;
import '../board/edu_board_cue.dart';
import '../board/edu_board_ink.dart';
import '../board/edu_board_model.dart';
import '../board/edu_board_player.dart' show EduLectureAdvanceMode;
import '../board/edu_board_store.dart';
import 'edu_host_scope.dart';

/// Clock source for split whiteboard quick-exit detection; injectable in tests.
@visibleForTesting
DateTime Function() eduBoardSplitClock = DateTime.now;

/// Countdown duration for the learning-intent auto-whiteboard prompt (default 3s).
@visibleForTesting
Duration eduBoardAutoPromptDuration = const Duration(milliseconds: 3000);

/// Tick cadence for updating the 3s countdown indicator; injectable in tests.
@visibleForTesting
Duration eduBoardAutoPromptTick = const Duration(milliseconds: 100);

/// Adaptive auto-expand policy for wide-screen explanation whiteboards.
enum EduBoardExpandPolicy {
  /// Initial state: wait for user tile taps; after 3 consecutive distinct explanation
  /// boards are manually expanded, promote to [autoLearned].
  learning,

  /// Learned state: auto-expand newly finished explanation boards; if closed within
  /// [EduBoardExpandPolicyController.quickExitWindow] (3s), ask once to confirm or lock manual.
  autoLearned,

  /// Explicitly confirmed auto-expand (via quick-exit prompt or Settings).
  autoConfirmed,

  /// Explicitly locked to manual tile-click (via quick-exit prompt or Settings);
  /// never auto-promotes back even after 3 consecutive manual clicks.
  manualLocked;

  bool get autoExpands => this == autoLearned || this == autoConfirmed;

  static EduBoardExpandPolicy parse(String? raw) => switch (raw) {
    'autoLearned' => EduBoardExpandPolicy.autoLearned,
    'autoConfirmed' => EduBoardExpandPolicy.autoConfirmed,
    'manualLocked' => EduBoardExpandPolicy.manualLocked,
    _ => EduBoardExpandPolicy.learning,
  };
}

/// Snapshot of the adaptive whiteboard auto-expand policy and consecutive tap streak.
final class EduBoardExpandPolicyState {
  const EduBoardExpandPolicyState({
    this.policy = EduBoardExpandPolicy.learning,
    this.streak = 0,
    this.loaded = false,
  });

  final EduBoardExpandPolicy policy;
  final int streak;
  final bool loaded;

  bool get autoExpands => policy.autoExpands;

  EduBoardExpandPolicyState copyWith({
    EduBoardExpandPolicy? policy,
    int? streak,
    bool? loaded,
  }) => EduBoardExpandPolicyState(
    policy: policy ?? this.policy,
    streak: streak ?? this.streak,
    loaded: loaded ?? this.loaded,
  );
}

class EduBoardExpandPolicyController extends Notifier<EduBoardExpandPolicyState> {
  static const learnThreshold = 3;
  static const quickExitWindow = Duration(milliseconds: 3000);

  final Set<String> _countedDocIds = {};
  String? _pendingDocId;
  bool _mutatedLocally = false;

  /// Tutorial/starter boards never count toward automatic expand learning.
  static bool isTutorialBoardId(String? docId) =>
      docId == null || docId.trim().isEmpty || docId.startsWith('edu-sample');

  @override
  EduBoardExpandPolicyState build() {
    var disposed = false;
    ref.onDispose(() => disposed = true);
    unawaited(_load(() => !disposed));
    return const EduBoardExpandPolicyState();
  }

  Future<void> _load(bool Function() isAlive) async {
    final savedPolicy = await EduBoardStore.loadExpandPolicy();
    final savedStreak = await EduBoardStore.loadExpandStreak();
    if (!isAlive() || _mutatedLocally) return;
    final policy = EduBoardExpandPolicy.parse(savedPolicy);
    final streak = (savedStreak ?? 0).clamp(0, learnThreshold);
    state = EduBoardExpandPolicyState(policy: policy, streak: streak, loaded: true);
  }

  /// Notes that a newly finished explanation board arrived without auto-expanding.
  /// If the user sends another message before opening it, [onUserSentMessage] resets the streak.
  void markBoardArrived(String? docId) {
    if (isTutorialBoardId(docId)) return;
    _pendingDocId = docId;
  }

  /// Records a manual expand of an inline explanation board tile.
  /// Deduplicated by [docId]; tutorial boards and non-learning policies are ignored.
  void recordManualExpand(String? docId) {
    if (isTutorialBoardId(docId)) return;
    if (_pendingDocId == docId) {
      _pendingDocId = null;
    }
    if (state.policy != EduBoardExpandPolicy.learning) return;
    if (!_countedDocIds.add(docId!)) return;

    _mutatedLocally = true;
    final nextStreak = (state.streak + 1).clamp(0, learnThreshold);
    if (nextStreak >= learnThreshold) {
      state = state.copyWith(
        policy: EduBoardExpandPolicy.autoLearned,
        streak: learnThreshold,
        loaded: true,
      );
      unawaited(EduBoardStore.saveExpandPolicy(EduBoardExpandPolicy.autoLearned.name));
      unawaited(EduBoardStore.saveExpandStreak(learnThreshold));
    } else {
      state = state.copyWith(streak: nextStreak, loaded: true);
      unawaited(EduBoardStore.saveExpandStreak(nextStreak));
    }
  }

  /// Resets the learning streak when a pending explanation board was skipped.
  void onPendingBoardSkipped() {
    _pendingDocId = null;
    if (state.policy != EduBoardExpandPolicy.learning || state.streak == 0) return;
    _mutatedLocally = true;
    state = state.copyWith(streak: 0, loaded: true);
    unawaited(EduBoardStore.saveExpandStreak(0));
  }

  /// Called when the user sends a new chat message; if an arrived explanation
  /// board was never manually opened, resets the consecutive learning streak.
  void onUserSentMessage() {
    if (_pendingDocId != null) {
      onPendingBoardSkipped();
    }
  }

  /// Clears any pending unopened-board tracking on session switch.
  void clearPendingBoard() {
    _pendingDocId = null;
  }

  /// Explicitly sets and persists [policy] (from quick-exit confirmation or Settings).
  void setPolicy(EduBoardExpandPolicy policy) {
    _mutatedLocally = true;
    _pendingDocId = null;
    final resetStreak = policy == EduBoardExpandPolicy.manualLocked || policy == EduBoardExpandPolicy.learning;
    final nextStreak = resetStreak ? 0 : state.streak;
    if (resetStreak) {
      _countedDocIds.clear();
    }
    state = EduBoardExpandPolicyState(policy: policy, streak: nextStreak, loaded: true);
    unawaited(EduBoardStore.saveExpandPolicy(policy.name));
    unawaited(EduBoardStore.saveExpandStreak(nextStreak));
  }
}

final eduBoardExpandPolicyProvider =
    NotifierProvider<EduBoardExpandPolicyController, EduBoardExpandPolicyState>(
      EduBoardExpandPolicyController.new,
    );

/// One-shot quick-exit confirmation token emitted when an automatically expanded
/// board in [EduBoardExpandPolicy.autoLearned] is closed within 3 seconds.
final class EduBoardQuickExitPrompt {
  const EduBoardQuickExitPrompt({
    required this.token,
    this.sessionId,
    this.docId,
  });

  final int token;
  final String? sessionId;
  final String? docId;
}

class EduBoardQuickExitPromptController extends Notifier<EduBoardQuickExitPrompt?> {
  int _token = 0;

  @override
  EduBoardQuickExitPrompt? build() => null;

  void trigger({String? sessionId, String? docId}) {
    _token++;
    state = EduBoardQuickExitPrompt(token: _token, sessionId: sessionId, docId: docId);
  }

  void dismiss() {
    if (state != null) state = null;
  }
}

final eduBoardQuickExitPromptProvider =
    NotifierProvider<EduBoardQuickExitPromptController, EduBoardQuickExitPrompt?>(
      EduBoardQuickExitPromptController.new,
    );

/// Phase of the per-turn 3-second "auto-popup whiteboard?" learning prompt.
enum EduBoardAutoPromptPhase {
  /// Active 3s countdown while the background LLM is already decomposing.
  asking,

  /// Resolved to open the whiteboard as soon as step 1 / board arrives
  /// (either via explicit user tap or 3s timeout under an auto-expanding policy).
  pendingBoard,

  /// Resolved to explain inline in chat for this turn (either via explicit
  /// user tap or 3s timeout under a non-auto-expanding policy).
  stayInChat,
}

/// Immutable per-turn state for the 3-second learning-intent whiteboard prompt.
final class EduBoardAutoPromptState {
  const EduBoardAutoPromptState({
    required this.token,
    required this.sessionId,
    required this.topic,
    required this.phase,
    required this.remainingMs,
    required this.totalMs,
    required this.defaultWillOpen,
    required this.splitCapable,
    required this.policySnapshot,
    required this.streakSnapshot,
    this.explicitUserChoice = false,
  });

  final int token;
  final String sessionId;
  final String topic;
  final EduBoardAutoPromptPhase phase;
  final int remainingMs;
  final int totalMs;

  /// Whether timing out after 3s defaults to auto-opening the whiteboard
  /// according to the 3-open [EduBoardExpandPolicy] scheme.
  final bool defaultWillOpen;

  /// Whether this turn's host viewport supports the wide-screen split pane.
  final bool splitCapable;

  final EduBoardExpandPolicy policySnapshot;
  final int streakSnapshot;

  /// True when the user explicitly tapped a choice button; false when resolved
  /// automatically by the 3-second countdown fallback.
  final bool explicitUserChoice;

  bool get isAsking => phase == EduBoardAutoPromptPhase.asking;
  bool get wantsAutoOpen => phase == EduBoardAutoPromptPhase.pendingBoard;
  bool get staysInChat => phase == EduBoardAutoPromptPhase.stayInChat;

  int get remainingSecondsCeil =>
      remainingMs <= 0 ? 0 : ((remainingMs + 999) ~/ 1000).clamp(1, 99);

  double get progress =>
      totalMs <= 0 ? 0.0 : (remainingMs / totalMs).clamp(0.0, 1.0);

  int get remainingOpensToLearn =>
      (EduBoardExpandPolicyController.learnThreshold - streakSnapshot)
          .clamp(0, EduBoardExpandPolicyController.learnThreshold);

  EduBoardAutoPromptState copyWith({
    EduBoardAutoPromptPhase? phase,
    int? remainingMs,
    bool? defaultWillOpen,
    EduBoardExpandPolicy? policySnapshot,
    int? streakSnapshot,
    bool? explicitUserChoice,
  }) => EduBoardAutoPromptState(
    token: token,
    sessionId: sessionId,
    topic: topic,
    phase: phase ?? this.phase,
    remainingMs: remainingMs ?? this.remainingMs,
    totalMs: totalMs,
    defaultWillOpen: defaultWillOpen ?? this.defaultWillOpen,
    splitCapable: splitCapable,
    policySnapshot: policySnapshot ?? this.policySnapshot,
    streakSnapshot: streakSnapshot ?? this.streakSnapshot,
    explicitUserChoice: explicitUserChoice ?? this.explicitUserChoice,
  );
}

/// Manages the 3-second "auto-popup whiteboard?" prompt when the student asks
/// a learning question while the background LLM continues decomposing.
///
/// If the student does not click within 3s, falls back strictly to the
/// existing 3-open [EduBoardExpandPolicy] scheme:
/// - `autoLearned` / `autoConfirmed` (on wide split) -> auto-open whiteboard
/// - `learning` (< 3 opens) / `manualLocked` -> stay in conversation
class EduBoardAutoPromptController extends Notifier<EduBoardAutoPromptState?> {
  Timer? _timer;
  int _token = 0;

  @override
  EduBoardAutoPromptState? build() {
    ref.onDispose(_cancelTimer);
    return null;
  }

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
  }

  /// Begins a new 3-second auto-popup prompt for [sessionId].
  void startPrompt({
    required String sessionId,
    required String topic,
    required bool splitCapable,
  }) {
    _cancelTimer();
    final policyState = ref.read(eduBoardExpandPolicyProvider);
    final totalMs = eduBoardAutoPromptDuration.inMilliseconds.clamp(100, 60000);
    final defaultWillOpen = splitCapable && policyState.autoExpands;
    _token++;
    final activeToken = _token;

    state = EduBoardAutoPromptState(
      token: activeToken,
      sessionId: sessionId,
      topic: topic,
      phase: EduBoardAutoPromptPhase.asking,
      remainingMs: totalMs,
      totalMs: totalMs,
      defaultWillOpen: defaultWillOpen,
      splitCapable: splitCapable,
      policySnapshot: policyState.policy,
      streakSnapshot: policyState.streak,
    );

    final tick = eduBoardAutoPromptTick;
    final tickMs = tick.inMilliseconds.clamp(20, totalMs);
    _timer = Timer.periodic(Duration(milliseconds: tickMs), (_) {
      final current = state;
      if (current == null || current.token != activeToken || !current.isAsking) {
        _cancelTimer();
        return;
      }
      final nextMs = current.remainingMs - tickMs;
      if (nextMs <= 0) {
        _resolveByTimeout();
      } else {
        state = current.copyWith(remainingMs: nextMs);
      }
    });
  }

  /// Student explicitly opted in to auto-pop the whiteboard for this turn.
  void chooseOpenBoard() {
    final current = state;
    if (current == null) return;
    _cancelTimer();
    state = current.copyWith(
      phase: EduBoardAutoPromptPhase.pendingBoard,
      remainingMs: 0,
      explicitUserChoice: true,
    );
  }

  /// Student explicitly chose to stay in the chat conversation for this turn.
  void chooseStayInChat() {
    final current = state;
    if (current == null) return;
    _cancelTimer();
    // Explicitly declining auto-board resets an in-progress 3-open learning streak.
    ref.read(eduBoardExpandPolicyProvider.notifier).onPendingBoardSkipped();
    state = current.copyWith(
      phase: EduBoardAutoPromptPhase.stayInChat,
      remainingMs: 0,
      explicitUserChoice: true,
    );
  }

  /// Dismisses the countdown banner early and applies the 3-open default policy.
  void dismissToDefault() {
    if (state == null) return;
    _resolveByTimeout();
  }

  void _resolveByTimeout() {
    final current = state;
    _cancelTimer();
    if (current == null || !current.isAsking) return;
    final policyState = ref.read(eduBoardExpandPolicyProvider);
    final shouldOpen = current.splitCapable && policyState.autoExpands;
    state = current.copyWith(
      phase: shouldOpen
          ? EduBoardAutoPromptPhase.pendingBoard
          : EduBoardAutoPromptPhase.stayInChat,
      remainingMs: 0,
      defaultWillOpen: shouldOpen,
      policySnapshot: policyState.policy,
      streakSnapshot: policyState.streak,
      explicitUserChoice: false,
    );
  }

  /// Marks that the target whiteboard for this turn has been opened/handled.
  void consumeBoardHandled() {
    _cancelTimer();
    if (state != null) state = null;
  }

  /// Cleans up turn-scoped prompt state once the background LLM turn ends.
  /// If a board arrived during the 3s asking window, keeps the prompt alive
  /// until the countdown finishes or the student taps a button.
  void onTurnEnded({required String sessionId, required bool hasUnhandledBoard}) {
    final current = state;
    if (current == null || current.sessionId != sessionId) return;
    if (current.isAsking && hasUnhandledBoard) return;
    _cancelTimer();
    state = null;
  }

  /// Clears any active prompt (e.g. on session switch or when opening board manually).
  void clear() {
    _cancelTimer();
    if (state != null) state = null;
  }
}

final eduBoardAutoPromptProvider =
    NotifierProvider<EduBoardAutoPromptController, EduBoardAutoPromptState?>(
      EduBoardAutoPromptController.new,
    );

/// Explicit open request for the embedded split whiteboard (e.g. from the home
/// hero tile, a 「开始讲解」 CTA, auto-expand, or an inline `EduBoardBlock` inside chat).
final class EduBoardSplitRequest {
  const EduBoardSplitRequest({
    this.doc,
    this.archivedSnapshot,
    this.cues = const [],
    this.autoStartLecture = false,
    this.sessionId,
    this.revision = 0,
    this.triggeredAutomatically = false,
    this.openedAt,
  });

  /// Specific board document to display; null resolves the active session's
  /// latest `dsh-board` or the built-in starter board.
  final EduBoardDoc? doc;

  /// A shelf selection belongs to its original session even when [sessionId]
  /// (the chat hosting the split) has a live document with the same board ID.
  final EduBoardSnapshot? archivedSnapshot;

  /// Optional cues paired with [doc].
  final List<EduBoardCue> cues;

  /// Whether opening this request should start the choreographed teacher lecture.
  final bool autoStartLecture;

  /// Session that originated this request; cleared on session switch or close.
  final String? sessionId;

  /// Monotonic token so repeated lecture launches are distinguished cleanly.
  final int revision;

  /// True when opened by adaptive auto-expand rather than an explicit user tap.
  final bool triggeredAutomatically;

  /// Timestamp captured when this request opened (used for <= 3s quick-exit detection).
  final DateTime? openedAt;
}

class EduBoardSplitRequestController extends Notifier<EduBoardSplitRequest?> {
  int _revision = 0;

  @override
  EduBoardSplitRequest? build() {
    // A pinned snapshot must not be restored into a different host's archive.
    ref.watch(eduHostScopeProvider);
    return null;
  }

  void set({
    EduBoardDoc? doc,
    EduBoardSnapshot? archivedSnapshot,
    List<EduBoardCue> cues = const [],
    bool autoStartLecture = false,
    String? sessionId,
    bool triggeredAutomatically = false,
    DateTime? openedAt,
  }) {
    _revision++;
    state = EduBoardSplitRequest(
      doc: doc,
      archivedSnapshot: archivedSnapshot,
      cues: List.unmodifiable(cues),
      autoStartLecture: autoStartLecture,
      sessionId: sessionId,
      revision: _revision,
      triggeredAutomatically: triggeredAutomatically,
      openedAt: openedAt,
    );
  }

  void clear() {
    if (state != null) state = null;
  }
}

final eduBoardSplitRequestProvider =
    NotifierProvider<EduBoardSplitRequestController, EduBoardSplitRequest?>(
      EduBoardSplitRequestController.new,
    );

/// Active whiteboard surface (whiteboard / gridPaper / chalkboard).
/// Null means "follow app brightness" (dark -> chalkboard, light -> whiteboard).
class EduBoardActiveSurfaceNotifier extends Notifier<EduBoardSurface?> {
  bool _mutatedLocally = false;

  static EduBoardSurface? _parseSaved(String? raw) => switch (raw) {
    'whiteboard' => EduBoardSurface.whiteboard,
    'gridPaper' => EduBoardSurface.gridPaper,
    'chalkboard' => EduBoardSurface.chalkboard,
    _ => null,
  };

  @override
  EduBoardSurface? build() {
    _mutatedLocally = false;
    var disposed = false;
    ref.onDispose(() => disposed = true);
    unawaited(_hydrate(() => !disposed));
    return null;
  }

  Future<void> _hydrate(bool Function() isAlive) async {
    final parsed = _parseSaved(await EduBoardStore.loadSurface());
    if (!isAlive() || _mutatedLocally || parsed == null) return;
    if (state != parsed) state = parsed;
  }

  // A first-frame brightness fallback must not suppress a pending disk read
  // or replace a newer choice from settings or another board.
  void useFallback(EduBoardSurface surface) {
    if (!_mutatedLocally && state == null) state = surface;
  }

  void select(EduBoardSurface surface) {
    set(surface);
    unawaited(EduBoardStore.saveSurface(surface.name));
  }

  void set(EduBoardSurface? surface) {
    _mutatedLocally = true;
    if (state != surface) state = surface;
  }

  void clear() {
    _mutatedLocally = true;
    if (state != null) state = null;
  }
}

final eduBoardActiveSurfaceProvider =
    NotifierProvider<EduBoardActiveSurfaceNotifier, EduBoardSurface?>(
      EduBoardActiveSurfaceNotifier.new,
    );

/// Resolves the effective whiteboard surface from [active] and app [brightness].
EduBoardSurface resolveEduBoardSurface(EduBoardSurface? active, Brightness brightness) =>
    active ?? (brightness == Brightness.dark ? EduBoardSurface.chalkboard : EduBoardSurface.whiteboard);

/// Whether the right-hand 30% chat/explanation rail is temporarily collapsed so
/// the embedded split whiteboard fills 100% of the screen.
class EduBoardRailCollapsedController extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool collapsed) {
    if (state == collapsed) return;
    state = collapsed;
    if (!collapsed) {
      ref.read(eduBoardChatRailUnreadProvider.notifier).clear();
      ref.read(eduBoardChatRailHintProvider.notifier).dismiss();
    }
  }

  void toggle() => set(!state);
}

final eduBoardChatRailCollapsedProvider =
    NotifierProvider<EduBoardRailCollapsedController, bool>(
      EduBoardRailCollapsedController.new,
    );

/// Tracks whether the one-time first-entry elastic peek & "对话在这里" hint
/// is currently displayed after the right chat rail auto-hides on board open.
class EduBoardRailHintController extends Notifier<bool> {
  bool _seen = false;
  bool _hydrated = false;
  Future<void>? _hydrateFuture;

  @override
  bool build() {
    _seen = false;
    _hydrated = false;
    var disposed = false;
    ref.onDispose(() => disposed = true);
    _hydrateFuture = _hydrate(() => !disposed);
    return false;
  }

  Future<void> _hydrate(bool Function() isAlive) async {
    try {
      final saved = await EduBoardStore.loadChatRailHintSeen();
      if (!isAlive() || _seen) return;
      _seen = saved;
    } finally {
      if (isAlive()) _hydrated = true;
    }
  }

  Future<void> triggerIfFirstTime() async {
    if (_seen) return;
    if (!_hydrated) {
      await _hydrateFuture;
    }
    if (_seen) return;
    // Abort if the user already expanded the rail or closed the board before hydration finished.
    if (!ref.read(eduBoardSplitOpenProvider) || !ref.read(eduBoardChatRailCollapsedProvider)) return;
    _seen = true;
    unawaited(EduBoardStore.saveChatRailHintSeen());
    state = true;
  }

  void dismiss() {
    if (state) state = false;
  }
}

final eduBoardChatRailHintProvider =
    NotifierProvider<EduBoardRailHintController, bool>(
      EduBoardRailHintController.new,
    );

/// Tracks whether a new AI reply arrived while the right-hand chat rail was collapsed.
class EduBoardRailUnreadController extends Notifier<bool> {
  @override
  bool build() => false;

  void markUnread() {
    if (!state) state = true;
  }

  void clear() {
    if (state) state = false;
  }
}

final eduBoardChatRailUnreadProvider =
    NotifierProvider<EduBoardRailUnreadController, bool>(
      EduBoardRailUnreadController.new,
    );

/// Whether the embedded split whiteboard is open on wide screens (>= 840dp).
class EduBoardSplitOpenController extends Notifier<bool> {
  @override
  bool build() {
    ref.watch(eduHostScopeProvider);
    return false;
  }

  void _autoHideRailOnFreshOpen(bool wasOpen) {
    if (wasOpen) return;
    ref.read(eduBoardChatRailCollapsedProvider.notifier).set(true);
    unawaited(ref.read(eduBoardChatRailHintProvider.notifier).triggerIfFirstTime());
  }

  void open() {
    final wasOpen = state;
    ref.read(eduBoardQuickExitPromptProvider.notifier).dismiss();
    ref.read(eduBoardAutoPromptProvider.notifier).clear();
    state = true;
    _autoHideRailOnFreshOpen(wasOpen);
  }

  /// Opens the split whiteboard for an optional explicit [doc] and/or [autoStartLecture].
  void openWith({
    EduBoardDoc? doc,
    EduBoardSnapshot? archivedSnapshot,
    List<EduBoardCue> cues = const [],
    bool autoStartLecture = false,
    String? sessionId,
    bool triggeredAutomatically = false,
  }) {
    final wasOpen = state;
    ref.read(eduBoardQuickExitPromptProvider.notifier).dismiss();
    ref.read(eduBoardAutoPromptProvider.notifier).clear();
    ref.read(eduBoardSplitRequestProvider.notifier).set(
          doc: doc,
          archivedSnapshot: archivedSnapshot,
          cues: cues,
          autoStartLecture: autoStartLecture,
          sessionId: sessionId,
          triggeredAutomatically: triggeredAutomatically,
          openedAt: eduBoardSplitClock(),
        );
    state = true;
    _autoHideRailOnFreshOpen(wasOpen);
  }

  void close() {
    final currentRequest = ref.read(eduBoardSplitRequestProvider);
    if (state &&
        currentRequest != null &&
        currentRequest.triggeredAutomatically &&
        currentRequest.openedAt != null) {
      final elapsed = eduBoardSplitClock().difference(currentRequest.openedAt!);
      final policy = ref.read(eduBoardExpandPolicyProvider).policy;
      if (!elapsed.isNegative &&
          elapsed <= EduBoardExpandPolicyController.quickExitWindow &&
          policy == EduBoardExpandPolicy.autoLearned) {
        ref.read(eduBoardQuickExitPromptProvider.notifier).trigger(
              sessionId: currentRequest.sessionId,
              docId: currentRequest.doc?.id,
            );
      }
    }
    ref.read(eduBoardSplitRequestProvider.notifier).clear();
    ref.read(eduBoardChatRailHintProvider.notifier).dismiss();
    ref.read(eduBoardChatRailCollapsedProvider.notifier).set(false);
    ref.read(eduBoardChatRailUnreadProvider.notifier).clear();
    state = false;
  }

  void toggle() {
    if (state) {
      close();
    } else {
      open();
    }
  }

  void set(bool value) {
    if (!value) {
      close();
      return;
    }
    if (!state) open();
  }
}

final eduBoardSplitOpenProvider = NotifierProvider<EduBoardSplitOpenController, bool>(
  EduBoardSplitOpenController.new,
);

/// Persisted whiteboard handwriting stroke speed preference (default: [EduBoardWritePace.normal]).
class EduBoardWritePaceController extends Notifier<EduBoardWritePace> {
  bool _mutatedLocally = false;
  bool _loaded = false;
  Future<void>? _hydrateFuture;

  /// Whether the persisted write pace has finished hydrating (or was explicitly set).
  bool get isLoaded => _loaded;

  @override
  EduBoardWritePace build() {
    _mutatedLocally = false;
    _loaded = false;
    var disposed = false;
    ref.onDispose(() => disposed = true);
    _hydrateFuture = _hydrate(() => !disposed);
    return EduBoardWritePace.normal;
  }

  Future<void> _hydrate(bool Function() isAlive) async {
    try {
      final saved = await EduBoardStore.loadWritePace();
      if (!isAlive() || _mutatedLocally || saved == null || saved.isEmpty) return;
      final parsed = EduBoardWritePace.parse(saved);
      if (state != parsed) state = parsed;
    } finally {
      if (isAlive()) _loaded = true;
    }
  }

  /// Awaits initial storage hydration when still in flight and returns the resolved pace.
  Future<EduBoardWritePace> ensureLoaded() async {
    if (!_loaded) {
      await _hydrateFuture;
    }
    return state;
  }

  void select(EduBoardWritePace pace) {
    _mutatedLocally = true;
    _loaded = true;
    if (state != pace) state = pace;
    unawaited(EduBoardStore.saveWritePace(pace.name));
  }
}

final eduBoardWritePaceProvider = NotifierProvider<EduBoardWritePaceController, EduBoardWritePace>(
  EduBoardWritePaceController.new,
);

/// Persisted whiteboard step-advance mode preference (default: [EduLectureAdvanceMode.continuous]).
class EduBoardAdvanceModeController extends Notifier<EduLectureAdvanceMode> {
  bool _mutatedLocally = false;
  bool _loaded = false;
  Future<void>? _hydrateFuture;

  /// Whether the persisted advance mode has finished hydrating (or was explicitly set).
  bool get isLoaded => _loaded;

  @override
  EduLectureAdvanceMode build() {
    _mutatedLocally = false;
    _loaded = false;
    var disposed = false;
    ref.onDispose(() => disposed = true);
    _hydrateFuture = _hydrate(() => !disposed);
    return EduLectureAdvanceMode.continuous;
  }

  Future<void> _hydrate(bool Function() isAlive) async {
    try {
      final saved = await EduBoardStore.loadAdvanceMode();
      if (!isAlive() || _mutatedLocally || saved == null || saved.isEmpty) return;
      final parsed = EduLectureAdvanceMode.fromName(saved);
      if (state != parsed) state = parsed;
    } finally {
      if (isAlive()) _loaded = true;
    }
  }

  /// Awaits initial storage hydration when still in flight and returns the resolved mode.
  Future<EduLectureAdvanceMode> ensureLoaded() async {
    if (!_loaded) {
      await _hydrateFuture;
    }
    return state;
  }

  void select(EduLectureAdvanceMode mode) {
    _mutatedLocally = true;
    _loaded = true;
    if (state != mode) state = mode;
    unawaited(EduBoardStore.saveAdvanceMode(mode.name));
  }

  void toggle() => select(
    state == EduLectureAdvanceMode.stepByStep
        ? EduLectureAdvanceMode.continuous
        : EduLectureAdvanceMode.stepByStep,
  );
}

final eduBoardAdvanceModeProvider =
    NotifierProvider<EduBoardAdvanceModeController, EduLectureAdvanceMode>(
      EduBoardAdvanceModeController.new,
    );

/// Home Study Desk whiteboard centerpiece mode:
/// - First visit ([showTutorial] = true): interactive whiteboard tutorial.
/// - Subsequent visits ([showTutorial] = false): blank whiteboard with
///   "今天想学点什么？" and the drop/click upload & topic input widget.
final class EduHomeBoardTutorialState {
  const EduHomeBoardTutorialState({
    this.showTutorial = true,
    this.loaded = false,
  });

  final bool showTutorial;
  final bool loaded;

  EduHomeBoardTutorialState copyWith({
    bool? showTutorial,
    bool? loaded,
  }) => EduHomeBoardTutorialState(
    showTutorial: showTutorial ?? this.showTutorial,
    loaded: loaded ?? this.loaded,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduHomeBoardTutorialState &&
          other.showTutorial == showTutorial &&
          other.loaded == loaded;

  @override
  int get hashCode => Object.hash(showTutorial, loaded);
}

/// Manages the persisted first-time tutorial -> subsequent blank whiteboard
/// transition for the DSH-EDU home desk.
class EduHomeBoardTutorialController extends Notifier<EduHomeBoardTutorialState> {
  bool _mutatedLocally = false;
  bool _persistedFirstVisit = false;
  Future<void>? _hydrateFuture;

  @override
  EduHomeBoardTutorialState build() {
    _mutatedLocally = false;
    _persistedFirstVisit = false;
    var disposed = false;
    ref.onDispose(() => disposed = true);
    _hydrateFuture = _hydrate(() => !disposed);
    return const EduHomeBoardTutorialState();
  }

  /// Awaits initial storage hydration (for deterministic tests).
  Future<void> get ready => _hydrateFuture ?? Future<void>.value();

  Future<void> _hydrate(bool Function() isAlive) async {
    final seen = await EduBoardStore.loadHomeTutorialSeen();
    if (!isAlive() || _mutatedLocally) return;
    _persistedFirstVisit = seen;
    state = EduHomeBoardTutorialState(showTutorial: !seen, loaded: true);
  }

  /// Records on disk that the first-visit tutorial has been presented on home,
  /// keeping the tutorial visible for this initial visit while ensuring the
  /// next app launch enters the blank whiteboard.
  void markFirstVisitDisplayed() {
    if (!state.loaded || !state.showTutorial || _persistedFirstVisit) return;
    _persistedFirstVisit = true;
    unawaited(EduBoardStore.saveHomeTutorialSeen());
  }

  /// Immediately transitions home from the first-time interactive tutorial to
  /// the blank whiteboard and persists the completion flag.
  void markCompleted() {
    _mutatedLocally = true;
    _persistedFirstVisit = true;
    if (state.showTutorial || !state.loaded) {
      state = const EduHomeBoardTutorialState(showTutorial: false, loaded: true);
    }
    unawaited(EduBoardStore.saveHomeTutorialSeen());
  }
}

final eduHomeBoardTutorialProvider =
    NotifierProvider<EduHomeBoardTutorialController, EduHomeBoardTutorialState>(
      EduHomeBoardTutorialController.new,
    );

/// Right-hand live chat & explanation rail width in split mode (~30% of width,
/// clamped to 320..420dp so formulas, cards and composer breathe cleanly).
double eduBoardChatRailWidth(double totalWidth) => (totalWidth * 0.30).clamp(320.0, 420.0);
