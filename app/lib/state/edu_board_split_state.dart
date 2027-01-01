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
import '../board/edu_board_store.dart';
import 'hosts_state.dart' show activeHostProvider;

/// Clock source for split whiteboard quick-exit detection; injectable in tests.
@visibleForTesting
DateTime Function() eduBoardSplitClock = DateTime.now;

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
    ref.watch(activeHostProvider);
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
  @override
  EduBoardSurface? build() => null;

  void set(EduBoardSurface? surface) {
    if (state != surface) state = surface;
  }

  void clear() {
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
    }
  }

  void toggle() => set(!state);
}

final eduBoardChatRailCollapsedProvider =
    NotifierProvider<EduBoardRailCollapsedController, bool>(
      EduBoardRailCollapsedController.new,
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
    ref.watch(activeHostProvider);
    return false;
  }

  void open() {
    ref.read(eduBoardQuickExitPromptProvider.notifier).dismiss();
    state = true;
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
    ref.read(eduBoardQuickExitPromptProvider.notifier).dismiss();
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

/// Right-hand live chat & explanation rail width in split mode (~30% of width,
/// clamped to 320..420dp so formulas, cards and composer breathe cleanly).
double eduBoardChatRailWidth(double totalWidth) => (totalWidth * 0.30).clamp(320.0, 420.0);
