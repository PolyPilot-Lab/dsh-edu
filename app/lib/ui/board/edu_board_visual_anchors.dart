import 'dart:async';
import 'dart:ui';

import 'package:flutter/scheduler.dart';

import '../../board/edu_board_beats.dart';
import '../../board/edu_board_cue.dart';
import '../../board/edu_board_layout.dart';
import '../../board/edu_board_visual_frame.dart';

/// Only sections that have actually started revealing participate in follow.
/// The legacy cue map also contains pre-laid-out, still invisible sections.
typedef EduBoardVisualAnchors = ({Rect? title, Rect? formula, Rect? body, Rect? why, Rect? lab, Rect? embeddedUi});

typedef EduBoardAnchorScope = ({String docId, int contentRevision, String stepId});

/// One instance per active step and content revision. Card callbacks stay
/// bound to their original instance, even when a replacement reuses step IDs.
final class EduBoardVisualFollow {
  EduBoardVisualFollow(this.scope, this._onFollow);

  final EduBoardAnchorScope scope;
  final void Function(EduBoardVisualFollow) _onFollow;
  EduBoardVisualAnchors? _anchors;
  EduBoardBeatSlot? _target;
  EduBoardBeatSlot? _lastBeat;
  bool _targetFromCue = false;
  EduBoardVisualTarget _visual = EduBoardVisualTarget.lab;
  bool _scheduled = false;

  // Nested zones can report the same contact more than once. A gesture can
  // also outlive the handoff between single-step reading and a lecture.
  final _contacts = <EduBoardInteractionContact>[];
  bool standaloneHeld = false;
  bool get hasActiveContact => _contacts.isNotEmpty;
  bool get standaloneInhibited => hasActiveContact || standaloneHeld;

  bool recordContact(EduBoardInteractionContact contact, EduBoardContactPhase phase) {
    if (contact.stepId != scope.stepId) return false;
    if (phase == EduBoardContactPhase.down) {
      _contacts.add(contact);
      return false;
    }
    return _contacts.remove(contact) && phase == EduBoardContactPhase.edited;
  }

  void handOffToLecture(EduBoardContactCallback onContact) {
    standaloneHeld = false;
    // The player needs each matching down to accept the eventual edit or cancel.
    for (final contact in _contacts) {
      onContact(contact, EduBoardContactPhase.down);
    }
  }

  void measure(EduBoardVisualAnchors anchors) {
    if (_anchors == anchors) return;
    final previous = _anchors;
    _anchors = anchors;
    // A cue can precede even the first nonempty measurement. Geometry
    // refines that target until a later cue or beat changes it.
    if (_targetFromCue) {
      request();
      return;
    }
    // The embedded view follows the native lab in reading order. If both
    // mount at once the lower one can still be hidden behind the dock.
    if (anchors.embeddedUi != null && previous?.embeddedUi == null) {
      _visual = EduBoardVisualTarget.embeddedUi;
      _target = EduBoardBeatSlot.lab;
    } else if (anchors.lab != null && previous?.lab == null) {
      _visual = EduBoardVisualTarget.lab;
      _target = EduBoardBeatSlot.lab;
    } else if (anchors.title != null) {
      // A replacement can reuse the step ID but have no visual or cue at
      // all. Its heading may be far above the previous experiment's camera.
      _target ??= EduBoardBeatSlot.title;
    }
    request();
  }

  void cue(EduCueTarget target) {
    if (target != EduCueTarget.card) _targetFromCue = true;
    // Match the legacy overlay, which points to the native lab on mixed cards.
    if (target == EduCueTarget.lab) _visual = EduBoardVisualTarget.lab;
    _target = switch (target) {
      EduCueTarget.title => EduBoardBeatSlot.title,
      EduCueTarget.formula => EduBoardBeatSlot.formula,
      EduCueTarget.body => EduBoardBeatSlot.body,
      EduCueTarget.lab => EduBoardBeatSlot.lab,
      EduCueTarget.card => _target,
    };
    request();
  }

  void beat(EduBoardBeatTimeline? timeline, double? progress) {
    if (timeline == null || progress == null) {
      _lastBeat = null;
      return;
    }
    final slot = timeline.orderedSlots.reversed
        .where((slot) => timeline.windows[slot]!.startRatio < progress)
        .firstOrNull;
    if (slot == null || _lastBeat == slot) return;
    _targetFromCue = false;
    _lastBeat = _target = slot;
    request();
  }

  /// Height, reveal and beat notifications can all land in the same frame.
  /// Resolve against the final placement after every post-layout report.
  void request() {
    if (_scheduled || _target == null) return;
    _scheduled = true;
    void flush() {
      _scheduled = false;
      _onFollow(this);
    }

    final scheduler = SchedulerBinding.instance;
    if (scheduler.schedulerPhase == SchedulerPhase.postFrameCallbacks) {
      scheduleMicrotask(flush);
    } else {
      scheduler.endOfFrame.then((_) => flush());
    }
  }

  Rect? visualWorldRect(EduBoardVisualTarget target, Offset origin) => switch (target) {
    EduBoardVisualTarget.lab => _anchors?.lab?.shift(origin),
    EduBoardVisualTarget.embeddedUi => _anchors?.embeddedUi?.shift(origin),
    EduBoardVisualTarget.image => null,
  };

  EduBoardCamera? resolve({
    required EduBoardCamera current,
    required Size viewport,
    required double topInset,
    required double bottomInset,
    required Offset origin,
    required bool predictionLocked,
  }) {
    final anchors = _anchors;
    if (anchors == null) return null;
    // Until disclosure only the heading is safe, even as a companion.
    final slot = predictionLocked ? EduBoardBeatSlot.title : _target;
    final primary = visualWorldRect(_visual, origin);
    final other = visualWorldRect(
      _visual == EduBoardVisualTarget.lab ? EduBoardVisualTarget.embeddedUi : EduBoardVisualTarget.lab,
      origin,
    );
    final formula = predictionLocked ? null : anchors.formula?.shift(origin);
    final target = switch (slot) {
      EduBoardBeatSlot.title => anchors.title?.shift(origin),
      EduBoardBeatSlot.formula => formula,
      EduBoardBeatSlot.body => anchors.body?.shift(origin),
      EduBoardBeatSlot.why => anchors.why?.shift(origin),
      EduBoardBeatSlot.lab => primary ?? other,
      null => null,
    };
    if (target == null) return null;
    return EduBoardCamera.followSubCardTarget(
      current: current,
      viewport: viewport,
      topInset: topInset,
      bottomInset: bottomInset,
      targetWorldRect: target,
      companionWorldRect: slot == EduBoardBeatSlot.lab && primary != null ? other ?? formula : formula,
    );
  }
}
