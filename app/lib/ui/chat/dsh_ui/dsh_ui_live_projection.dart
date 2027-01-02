// Nonpersistent lecture-time value projection for live `dsh-ui` cards (`v: 2`).
//
// Precedence:
//   template data -> validated lecture overlay -> learner drafts -> live eval
//
// Lecture frames never write to `PluginDraftController` drafts, never populate
// `_remembered`, and never invoke `onChange` / form `submit` actions.

import 'package:flutter/foundation.dart';

import 'dsh_ui_model.dart';

/// Validated, quantized lecture overlay values keyed by canonical `data.*` binding.
@immutable
final class DshUiLiveProjection {
  const DshUiLiveProjection._(this.values);

  static const empty = DshUiLiveProjection._(<String, double>{});

  /// Canonical `data.<path>` -> validated finite numeric value.
  final Map<String, double> values;

  bool get isEmpty => values.isEmpty;
  bool get isNotEmpty => values.isNotEmpty;

  double? operator [](String binding) => values[binding];

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is DshUiLiveProjection && mapEquals(values, other.values));

  @override
  int get hashCode => Object.hashAllUnordered(values.entries.map((e) => Object.hash(e.key, e.value)));
}

/// Whether [input] is eligible to receive a nonpersistent numeric lecture frame.
///
/// Only non-form, editable, scalar `slider` and `stepper` controls with finite
/// bounds and a valid `data.*` binding are eligible.
bool isDshUiLectureProjectableInput(DshUiInput input) {
  final bind = input.bind;
  if (bind == null || input.readOnly || input.inForm || input.range) return false;
  if (input.kind != 'slider' && input.kind != 'stepper') return false;
  if (dshUiInputPath(bind) == null) return false;
  if (!input.min.isFinite || !input.max.isFinite || input.min >= input.max) return false;
  return (input.max - input.min).isFinite;
}

/// Resolves [lectureValues] against [declaredInputs] and [learnerOwnedBindings],
/// returning a deduplicatable [DshUiLiveProjection].
///
/// - Accepts either bare keys (`"k"`) or canonical binding keys (`"data.k"`).
/// - Rejects unknown bindings, form fields, read-only or unsupported control
///   kinds, non-numeric / non-finite values, and out-of-bounds values.
/// - Never overrides any binding present in [learnerOwnedBindings].
/// - Preserves [frozenValues] (e.g. while a learner's finger holds a slider)
///   ahead of incoming [lectureValues] without writing a draft.
DshUiLiveProjection resolveDshUiLiveProjection({
  required Iterable<DshUiInput> declaredInputs,
  required Map<String, Object?>? lectureValues,
  required Set<String> learnerOwnedBindings,
  Map<String, double> frozenValues = const {},
}) {
  if ((lectureValues == null || lectureValues.isEmpty) && frozenValues.isEmpty) {
    return DshUiLiveProjection.empty;
  }

  final eligible = <String, DshUiInput>{};
  for (final input in declaredInputs) {
    if (isDshUiLectureProjectableInput(input)) {
      eligible[input.bind!] = input;
    }
  }
  if (eligible.isEmpty) return DshUiLiveProjection.empty;

  final out = <String, double>{};

  for (final entry in frozenValues.entries) {
    final canonical = _canonicalBinding(entry.key);
    if (canonical == null || learnerOwnedBindings.contains(canonical)) continue;
    final input = eligible[canonical];
    if (input == null) continue;
    final quantized = _validateAndQuantize(input, entry.value);
    if (quantized != null) out[canonical] = quantized;
  }

  if (lectureValues != null) {
    for (final entry in lectureValues.entries) {
      final canonical = _canonicalBinding(entry.key);
      if (canonical == null || learnerOwnedBindings.contains(canonical) || out.containsKey(canonical)) {
        continue;
      }
      final input = eligible[canonical];
      if (input == null) continue;
      final raw = entry.value;
      if (raw is! num || !raw.isFinite) continue;
      final quantized = _validateAndQuantize(input, raw.toDouble());
      if (quantized != null) out[canonical] = quantized;
    }
  }

  return out.isEmpty ? DshUiLiveProjection.empty : DshUiLiveProjection._(Map.unmodifiable(out));
}

/// Pure copy-on-write data projection:
/// `templateData -> validated projection -> learnerDrafts`.
///
/// Never mutates [templateData] or any nested maps inside it.
Object? projectDshUiLiveData({
  required Object? templateData,
  required DshUiLiveProjection projection,
  required Map<String, Object?> learnerDrafts,
}) {
  var out = templateData;
  for (final entry in projection.values.entries) {
    if (learnerDrafts.containsKey(entry.key)) continue;
    final path = dshUiInputPath(entry.key);
    if (path != null) out = _writeImmutable(out, path, 0, entry.value);
  }
  for (final entry in learnerDrafts.entries) {
    final path = dshUiInputPath(entry.key);
    if (path != null) out = _writeImmutable(out, path, 0, entry.value);
  }
  return out;
}

/// A temporary frame must not reconfigure an interactive control, relax form
/// validation or reset a timer. Ordinary metrics and plots can still change.
bool preservesDshUiInteractions(DshUiView base, DshUiView projected) {
  final inputs = base.nodes.whereType<DshUiInput>().toList();
  final next = projected.nodes.whereType<DshUiInput>().toList();
  if (inputs.length != next.length) return false;
  for (final (i, input) in inputs.indexed) {
    final other = next[i];
    if (input.path != other.path ||
        input.bind != other.bind ||
        input.kind != other.kind ||
        input.inForm != other.inForm ||
        input.readOnly != other.readOnly ||
        input.range != other.range ||
        input.min != other.min ||
        input.max != other.max ||
        input.step != other.step) {
      return false;
    }
    if (!input.inForm) continue;
    if (input.required != other.required ||
        input.minLength != other.minLength ||
        input.maxLength != other.maxLength ||
        input.pattern != other.pattern ||
        input.multi != other.multi ||
        input.minDate != other.minDate ||
        input.maxDate != other.maxDate ||
        input.label != other.label ||
        input.prefix != other.prefix ||
        input.unit != other.unit ||
        !listEquals(
          [for (final o in input.options) (o.value, o.label)],
          [for (final o in other.options) (o.value, o.label)],
        )) {
      return false;
    }
    final sameValue = switch ((input.value, other.value)) {
      (final List a, final List b) => listEquals(a, b),
      (final a, final b) => a == b,
    };
    if (!sameValue) return false;
  }

  List<Object> timers(DshUiView view) => [
    for (final timer in view.nodes.whereType<DshUiTimer>())
      (timer.path, timer.mode, timer.seconds, timer.until, timer.label),
  ];
  return listEquals(timers(base), timers(projected));
}

String? _canonicalBinding(String rawKey) {
  final trimmed = rawKey.trim();
  if (trimmed.isEmpty) return null;
  final canonical = trimmed.startsWith('data.') ? trimmed : 'data.$trimmed';
  return dshUiInputPath(canonical) == null ? null : canonical;
}

double? _validateAndQuantize(DshUiInput input, double raw) {
  if (!raw.isFinite || raw < input.min || raw > input.max) return null;
  final span = input.max - input.min;

  double quantized;
  if (input.kind == 'slider') {
    final step = input.step.isFinite && input.step > 0 ? input.step : span / 100.0;
    final count = span / step;
    if (!count.isFinite) return null;
    final divisions = count.round().clamp(1, 1000);
    final idx = (((raw - input.min) / span) * divisions).round().clamp(0, divisions);
    quantized = input.min + (idx / divisions) * span;
  } else {
    final step = input.step.isFinite && input.step > 0 ? input.step : 1.0;
    // Step from the value the learner actually sees, even for an extreme
    // template default or a number represented as a string.
    final initial = switch (input.value) {
      final num n when n.isFinite => n.toDouble(),
      final String s => double.tryParse(s) ?? input.min,
      _ => input.min,
    };
    final anchor = initial.clamp(input.min, input.max);
    final steps = (raw - anchor) / step;
    if (!steps.isFinite) return null;
    quantized = anchor + steps.roundToDouble() * step;
  }
  final cleaned = _cleanDouble(quantized);
  if (!cleaned.isFinite) return null;
  return cleaned.clamp(input.min, input.max).toDouble();
}

double _cleanDouble(double n) => n.isFinite ? double.parse(n.toStringAsPrecision(15)) : n;

Object? _writeImmutable(Object? value, List<String> parts, int index, Object? leaf) {
  if (index == parts.length) return leaf;
  final map = value is Map
      ? <String, Object?>{for (final e in value.entries) '${e.key}': e.value}
      : <String, Object?>{};
  map[parts[index]] = _writeImmutable(map[parts[index]], parts, index + 1, leaf);
  return map;
}
