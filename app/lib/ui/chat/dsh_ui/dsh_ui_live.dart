// The phone side of a live card (`"v": 2`): the person's edits, the card
// drawn again from them, quiz answers, and a form sent as `[dsh-ui reply]`.
// Edits never reach the model; they are kept in memory per message, so a
// card scrolled away and back (or rebuilt) still shows them.

import 'package:flutter/widgets.dart';

import '../../../l10n/l10n.dart';
import 'dsh_ui_bind.dart';
import 'dsh_ui_live_controls.dart';
import 'dsh_ui_live_projection.dart';
import 'dsh_ui_model.dart';
import 'dsh_ui_plugin.dart';
import 'dsh_ui_plugin_controls.dart';
import 'dsh_ui_plugin_controls_state.dart';
import 'dsh_ui_reply.dart';

/// What a live card remembers: its drafts and its quiz picks.
final class _Remembered {
  Map<String, Object?> drafts = const {};
  Map<String, DshUiQuizPick> quiz = const {};
}

final _remembered = <String, _Remembered>{};
const _rememberedCapacity = 64;

_Remembered? _recall(String? key) {
  if (key == null) return null;
  final hit = _remembered.remove(key);
  if (hit != null) _remembered[key] = hit;
  return hit;
}

_Remembered _keep(String key) {
  final kept = _recall(key) ?? _Remembered();
  _remembered[key] = kept;
  if (_remembered.length > _rememberedCapacity) _remembered.remove(_remembered.keys.first);
  return kept;
}

/// Forgets every live card's edits (tests).
@visibleForTesting
void resetDshUiLiveMemory() => _remembered.clear();

/// One quiz's state: what is picked, and whether it was checked.
@immutable
final class DshUiQuizPick {
  const DshUiQuizPick(this.picked, {this.checked = false});

  static const none = DshUiQuizPick({});

  final Set<int> picked;
  final bool checked;
}

/// The quiz answers of the live card around it.
class DshUiQuizState extends ChangeNotifier {
  DshUiQuizState([Map<String, DshUiQuizPick> picks = const {}]) : _picks = {...picks};

  final Map<String, DshUiQuizPick> _picks;

  Map<String, DshUiQuizPick> get picks => Map.unmodifiable(_picks);

  DshUiQuizPick of(String path) => _picks[path] ?? DshUiQuizPick.none;

  void set(String path, DshUiQuizPick pick) {
    _picks[path] = pick;
    notifyListeners();
  }

  static DshUiQuizState? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_QuizScope>()?.notifier;
}

class _QuizScope extends InheritedNotifier<DshUiQuizState> {
  const _QuizScope({required DshUiQuizState state, required super.child}) : super(notifier: state);
}

/// Hosts a live card: re-draws [view] from its template whenever an input
/// changes and hands the current view to [builder].
class DshUiLiveHost extends StatefulWidget {
  const DshUiLiveHost({
    super.key,
    required this.view,
    required this.builder,
    this.memoryKey,
    this.lectureValues,
    this.onSubmit,
    this.submits = false,
    this.formsOpen = true,
    this.submitNote,
  });

  /// The card as first parsed; [DshUiView.live] must be set.
  final DshUiView view;
  final Widget Function(BuildContext context, DshUiView current) builder;

  /// Where the card's edits are kept (session, message, source); null keeps
  /// them only while this widget lives.
  final String? memoryKey;

  /// Optional nonpersistent lecture demonstration values (e.g. `{"k": 3.0}` or
  /// `{"data.k": 3.0}`). Validated against declared scalar numeric controls,
  /// never persisted to memory, and always superseded by real learner edits.
  final Map<String, Object?>? lectureValues;

  /// Sends a form; false when it did not go (the form stays editable).
  final Future<bool> Function(DshUiReply reply)? onSubmit;
  final bool submits;
  final bool formsOpen;
  final String? submitNote;

  @override
  State<DshUiLiveHost> createState() => _DshUiLiveHostState();
}

class _DshUiLiveHostState extends State<DshUiLiveHost> {
  late final DshUiLive _live = widget.view.live!;
  late final PluginDraftController _drafts = PluginDraftController(data: _live.data)
    ..holdFormsWhileSending = true
    ..handler = _act
    ..onInteractionStart = _freezeOverlayOnTouch
    ..onInteractionEnd = _releaseFrozenOverlay
    ..restoreDrafts(_recall(widget.memoryKey)?.drafts ?? const {})
    ..addListener(_edited);
  late final DshUiQuizState _quiz = DshUiQuizState(_recall(widget.memoryKey)?.quiz ?? const {})..addListener(_answered);

  /// The baseline view rendered from template + learner drafts (never overlay).
  DshUiView? _baseView;

  /// Currently active validated lecture projection (deduplicated after quantization).
  DshUiLiveProjection _projection = DshUiLiveProjection.empty;

  /// In-memory freeze for sliders currently held by the learner during an overlay.
  /// Never persisted to `_remembered` unless the learner performs a real edit.
  final Map<String, double> _frozenOverlay = <String, double>{};

  // A slider touched before any frame arrives must keep its exact baseline,
  // even when the template value falls between ticks.
  final Set<String> _heldBaseline = {};

  /// The view for the current drafts + projection; null until the next build.
  DshUiView? _current;

  void _edited() {
    if (!mounted) return;
    final drafts = _drafts.draftValues;
    for (final binding in drafts.keys) {
      _frozenOverlay.remove(binding);
      _heldBaseline.remove(binding);
    }
    if (widget.memoryKey case final key?) _keep(key).drafts = drafts;
    setState(() {
      _baseView = null;
      _current = null;
    });
  }

  void _answered() {
    if (widget.memoryKey case final key?) _keep(key).quiz = _quiz.picks;
  }

  void _freezeOverlayOnTouch(DshUiInput input, Object? displayedValue) {
    final binding = input.bind;
    if (binding == null || _drafts.draftValues.containsKey(binding)) return;
    if (!isDshUiLectureProjectableInput(input)) return;
    if (_projection[binding] == null || identical(_current, _baseView)) {
      _heldBaseline.add(binding);
      return;
    }
    if (displayedValue is! num || !displayedValue.isFinite) return;
    _frozenOverlay[binding] = displayedValue.toDouble();
    final base = _ensureBaseView();
    final next = _computeProjection(base);
    if (next != _projection && mounted) {
      setState(() {
        _projection = next;
        _current = null;
      });
    }
  }

  void _releaseFrozenOverlay(DshUiInput input) {
    final binding = input.bind;
    if (binding == null) return;
    final wasFrozen = _frozenOverlay.remove(binding) != null;
    if (!_heldBaseline.remove(binding) && !wasFrozen) return;
    if (!mounted) return;
    final base = _ensureBaseView();
    final next = _computeProjection(base);
    if (wasFrozen || next != _projection) {
      setState(() {
        _projection = next;
        _current = null;
      });
    }
  }

  Future<bool> _act(PluginAction action) async {
    // Only a form leaves the phone; every other change is already drawn.
    if (action.source != PluginActionSource.submit) return true;
    final send = widget.onSubmit;
    if (send == null) return false;
    // The submit itself notified (the form is busy): draw the latest edits now.
    final view = _ensureBaseView();
    // The form's fields are held still from its checks until now
    // (holdFormsWhileSending): the drafts are what passed them.
    return send(dshUiFormReply(view, action.path, _drafts));
  }

  DshUiView _ensureBaseView() => _baseView ??= switch (parseDshUiLive(_live, _drafts.data)) {
    DshUiParsed(:final view) => view,
    // The template parsed once already; a later failure keeps the first.
    DshUiInvalid() => widget.view,
  };

  DshUiLiveProjection _computeProjection(DshUiView base, {bool frozenOnly = false}) => resolveDshUiLiveProjection(
    declaredInputs: base.nodes.whereType<DshUiInput>(),
    lectureValues: frozenOnly ? null : widget.lectureValues,
    learnerOwnedBindings: {..._drafts.draftValues.keys, ..._heldBaseline},
    frozenValues: _frozenOverlay,
  );

  DshUiView _draw(DshUiView base) {
    if (_projection.isEmpty) return base;
    final view = _tryDraw(base, _projection);
    if (view != null) return view;
    // A sibling may change a timer or form constraint. Reject that frame
    // without dropping a safe value still held under the learner's finger.
    if (_frozenOverlay.isEmpty) return base;
    final held = _computeProjection(base, frozenOnly: true);
    if (held.isEmpty || held == _projection) return base;
    return _tryDraw(base, held) ?? base;
  }

  DshUiView? _tryDraw(DshUiView base, DshUiLiveProjection projection) {
    final projectedData = projectDshUiLiveData(
      templateData: _live.data,
      projection: projection,
      learnerDrafts: _drafts.draftValues,
    );
    return switch (parseDshUiLive(_live, projectedData)) {
      DshUiParsed(:final view) when preservesDshUiInteractions(base, view) => view,
      _ => null,
    };
  }

  @override
  void didUpdateWidget(covariant DshUiLiveHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.lectureValues, widget.lectureValues)) {
      final base = _ensureBaseView();
      final next = _computeProjection(base);
      if (next != _projection) {
        _projection = next;
        _current = null;
      }
    }
  }

  @override
  void dispose() {
    _drafts
      ..onInteractionStart = null
      ..onInteractionEnd = null
      ..removeListener(_edited)
      ..dispose();
    _quiz
      ..removeListener(_answered)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Read on every build, set without notifying: they follow the message's
    // state, which rebuilds this anyway.
    _drafts
      ..submits = widget.submits
      ..formsOpen = widget.formsOpen
      ..submitNote = widget.submitNote;
    final base = _ensureBaseView();
    // Always sync controls against the true template+drafts topology so a
    // transient lecture frame can never prune learner drafts or pending queues.
    _drafts.syncInputs(base.nodes.whereType<DshUiInput>());
    final nextProjection = _computeProjection(base);
    if (nextProjection != _projection) {
      _projection = nextProjection;
      _current = null;
    }
    final current = _current ??= _draw(base);
    return DshUiLiveMarker(
      child: PluginControlsScope(
        controller: _drafts,
        child: _QuizScope(state: _quiz, child: widget.builder(context, current)),
      ),
    );
  }
}

/// The `[dsh-ui reply]` for the form at [formPath] in [view]: each field's
/// label and the value as the card shows it. No binding names, no hidden values.
DshUiReply dshUiFormReply(DshUiView view, String formPath, PluginDraftController drafts) {
  final form = view.nodes.whereType<DshUiControlContainer>().firstWhere((n) => n.path == formPath);
  return DshUiReply.form([
    for (final input in form.inputs)
      if (!input.readOnly) (input.label, dshUiShownValue(input, drafts.value(input))),
  ], title: view.title);
}

/// [value] of [input] in words: option labels, yes / no, numbers with their
/// prefix and unit.
String dshUiShownValue(DshUiInput input, Object? value) {
  String label(Object? v) => input.options.where((o) => o.value == v).firstOrNull?.label ?? '$v';
  return switch (value) {
    null || DshUiMissing() => dshUiMissingText,
    final String s when s.trim().isEmpty => dshUiMissingText,
    final bool b => b ? appL10n.viewUiYes : appL10n.viewUiNo,
    final num n when input.kind == 'rating' => '${n.round()}/${input.max.round()}',
    // A slider or stepper says what it shows; a typed number keeps its digits.
    final num n when input.kind == 'slider' || input.kind == 'stepper' => dshUiLiveNumber(input, n.toDouble()),
    final num n => dshUiInputShown(input, formatDshUiValue(n.toDouble())),
    final List<Object?> list when input.range && list.length == 2 => dshUiInputShown(
      input,
      list.map((v) => v is num ? formatDshUiNumber(v.toDouble()) : '$v').join(' – '),
    ),
    final List<Object?> list => list.map(label).join('、'), // l10n:keep reply selection protocol delimiter
    final String s when input.options.isNotEmpty => label(s),
    final String s => s,
    _ => '$value',
  };
}
