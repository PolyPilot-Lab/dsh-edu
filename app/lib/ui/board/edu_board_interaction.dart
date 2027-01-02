// Shared by the board canvas, embedded cards and native labs. The canvas
// arbitrates contacts, while each control reports its own accepted edits.
import 'package:flutter/material.dart';

import '../../board/edu_board_visual_frame.dart';

typedef EduVisualUsabilityCallback = void Function(String stepId, EduBoardVisualTarget target, bool usable);

/// Inherited hook provided by [EduBoardCanvas] so embedded movable widgets
/// (sliders, vector handles, dsh-ui controls) temporarily pause canvas panning.
class EduBoardGestureLock extends InheritedWidget {
  const EduBoardGestureLock({
    super.key,
    required this.onLockChanged,
    this.stepId,
    this.acceptsPointer,
    this.onContact,
    this.onVisualUsable,
    this.onEdit,
    required super.child,
  });

  final ValueChanged<bool> onLockChanged;
  final String? stepId;
  final bool Function(PointerDownEvent)? acceptsPointer;
  final EduBoardContactCallback? onContact;
  final EduVisualUsabilityCallback? onVisualUsable;
  final void Function(String stepId, String componentId, int? pointerId)? onEdit;

  static void edited(BuildContext context, {String componentId = 'lab', int? pointerId}) {
    final lock = context.getInheritedWidgetOfExactType<EduBoardGestureLock>();
    if (lock?.stepId case final id?) lock?.onEdit?.call(id, componentId, pointerId);
  }

  static ValueChanged<bool>? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<EduBoardGestureLock>()?.onLockChanged;

  @override
  bool updateShouldNotify(EduBoardGestureLock old) =>
      old.stepId != stepId ||
      old.onLockChanged != onLockChanged ||
      old.onContact != onContact ||
      old.onVisualUsable != onVisualUsable ||
      old.acceptsPointer != acceptsPointer ||
      old.onEdit != onEdit;
}

/// Wraps an interactive widget so touching it pauses single-finger canvas pan.
class EduBoardInteractiveZone extends StatefulWidget {
  const EduBoardInteractiveZone({super.key, this.componentId = 'lab', required this.child});

  final String componentId;

  final Widget child;

  @override
  State<EduBoardInteractiveZone> createState() => _EduBoardInteractiveZoneState();
}

class _EduBoardInteractiveZoneState extends State<EduBoardInteractiveZone> {
  final _pointers = <int, EduBoardInteractionContact>{};
  EduBoardGestureLock? _lock;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = context.dependOnInheritedWidgetOfExactType<EduBoardGestureLock>();
    if (_lock?.stepId != next?.stepId) _cancelAll();
    _lock = next;
  }

  void _down(PointerDownEvent event) {
    final lock = _lock;
    if (lock == null || lock.acceptsPointer?.call(event) == false) return;
    final contact = EduBoardInteractionContact(
      stepId: lock.stepId ?? '',
      componentId: widget.componentId,
      pointerId: event.pointer,
    );
    _pointers[event.pointer] = contact;
    if (_pointers.length == 1) lock.onLockChanged(true);
    lock.onContact?.call(contact, EduBoardContactPhase.down);
  }

  void _end(int pointer, EduBoardContactPhase phase) {
    final contact = _pointers.remove(pointer);
    if (contact == null) return;
    _lock?.onContact?.call(contact, phase);
    if (_pointers.isEmpty) _lock?.onLockChanged(false);
  }

  void _cancelAll() {
    for (final pointer in _pointers.keys.toList()) {
      _end(pointer, EduBoardContactPhase.cancel);
    }
  }

  @override
  void dispose() {
    _cancelAll();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: _down,
    onPointerUp: (e) => _end(e.pointer, EduBoardContactPhase.up),
    onPointerCancel: (e) => _end(e.pointer, EduBoardContactPhase.cancel),
    // Blank space in an experiment must not select the surrounding card
    // (which stops the lecture). Descendant controls still win their taps.
    child: GestureDetector(excludeFromSemantics: true, onTap: () {}, child: widget.child),
  );
}

/// The wrappers stay mounted from the first frame through completion. A
/// prediction gate goes outside this stage so only its public prompt exists.
class EduBoardVisualStage extends StatefulWidget {
  const EduBoardVisualStage({
    super.key,
    required this.target,
    required this.progress,
    required this.child,
    this.emphasis = 0,
  });

  final EduBoardVisualTarget target;

  final double progress;
  final double emphasis;
  final Widget child;

  @override
  State<EduBoardVisualStage> createState() => _EduBoardVisualStageState();
}

class _EduBoardVisualStageState extends State<EduBoardVisualStage> {
  bool get _usable => widget.progress >= 1;

  EduBoardGestureLock? _lock;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = context.dependOnInheritedWidgetOfExactType<EduBoardGestureLock>();
    if (_lock?.stepId != next?.stepId || _lock?.onVisualUsable != next?.onVisualUsable) {
      if (_usable) _report(false);
      _lock = next;
      if (_usable) _report(true);
    }
  }

  void _report(bool usable) {
    final lock = _lock;
    if (lock?.stepId case final id?) lock?.onVisualUsable?.call(id, widget.target, usable);
  }

  @override
  void didUpdateWidget(EduBoardVisualStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.progress >= 1) != _usable) _report(_usable);
  }

  @override
  void dispose() {
    if (_usable) _report(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    // A tap on a visible, still staging control must not select its card.
    behavior: HitTestBehavior.opaque,
    excludeFromSemantics: true,
    // Keep the recognizer alive if the stage finishes between down and up.
    onTap: () {},
    child: IgnorePointer(
      ignoring: !_usable,
      child: ExcludeSemantics(
        excluding: !_usable,
        child: Opacity(
          opacity: (widget.progress * 4).clamp(0.0, 1.0),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.55 * widget.emphasis),
                width: 2,
              ),
            ),
            child: widget.child,
          ),
        ),
      ),
    ),
  );
}
