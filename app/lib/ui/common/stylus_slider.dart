import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// A drawing surface can let a slider claim only the pen that landed on it.
/// Outside a drawing surface, keep the original Material control unchanged.
class StylusControlScope extends InheritedWidget {
  const StylusControlScope({super.key, required this.claim, this.penWrites = false, required super.child});

  final bool Function(int pointer) claim;
  final bool penWrites;

  static StylusControlScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<StylusControlScope>();

  @override
  bool updateShouldNotify(StylusControlScope oldWidget) => oldWidget.claim != claim || oldWidget.penWrites != penWrites;

  // Only broad card/plot gestures opt out. Buttons inside them still receive taps.
  static final _nonPenDevices = PointerDeviceKind.values.toSet()
    ..remove(PointerDeviceKind.stylus)
    ..remove(PointerDeviceKind.invertedStylus);

  static Set<PointerDeviceKind>? surfaceDevicesOf(BuildContext context) =>
      maybeOf(context)?.penWrites == true ? _nonPenDevices : null;
}

class StylusSlider extends StatefulWidget {
  const StylusSlider({super.key, required this.child}) : assert(child is Slider || child is RangeSlider);

  final Widget child;

  @override
  State<StylusSlider> createState() => _StylusSliderState();
}

class _StylusSliderState extends State<StylusSlider> {
  int? _buttonPointer;
  bool? _dragStart;
  Object? _lastValue;

  void _down(PointerDownEvent event, StylusControlScope scope) {
    if (event.kind != PointerDeviceKind.stylus) return;
    final slider = widget.child;
    if (slider case Slider(onChanged: null) || RangeSlider(onChanged: null)) return;
    if (!scope.claim(event.pointer)) return;

    // Material accepts exactly kPrimaryButton. Some Android pens report a
    // barrel button mask instead, so only those contacts need manual tracking.
    if (event.buttons == kPrimaryButton) return;
    _buttonPointer = event.pointer;
    if (slider is Slider) {
      _lastValue = slider.value;
      slider.onChangeStart?.call(slider.value);
    }
    if (slider is RangeSlider) {
      _dragStart = null;
      _lastValue = slider.values;
      slider.onChangeStart?.call(slider.values);
    }
    _update(event);
  }

  void _update(PointerEvent event) {
    if (event.pointer != _buttonPointer) return;
    final slider = widget.child;
    final theme = SliderTheme.of(context);
    final direction = Directionality.of(context);
    final overlay = theme.overlayShape ?? const RoundSliderOverlayShape();
    final padding = (slider is Slider ? slider.padding : (slider as RangeSlider).padding) ?? theme.padding;
    final inset =
        padding?.resolve(direction) ?? EdgeInsets.symmetric(horizontal: overlay.getPreferredSize(true, true).width / 2);
    final width = context.size!.width - inset.horizontal;
    if (width <= 0) return;
    final x = (event.localPosition.dx - inset.left) / width;
    final fraction = (direction == TextDirection.rtl ? 1 - x : x).clamp(0.0, 1.0);
    double value(double min, double max, int? steps) {
      final t = steps == null ? fraction : (fraction * steps).round() / steps;
      return t == 1 ? max : min + t * (max - min);
    }

    if (slider is Slider) {
      final next = value(slider.min, slider.max, slider.divisions);
      if (next == _lastValue) return;
      _lastValue = next;
      slider.onChanged?.call(next);
    } else if (slider is RangeSlider) {
      final next = value(slider.min, slider.max, slider.divisions);
      final RangeValues(:start, :end) = slider.values;
      // When the thumbs overlap, the first change in value picks a side.
      // Keep that choice even if this drag brings the thumbs together again.
      if (_dragStart == null && start == end && (next - start).abs() < precisionErrorTolerance) return;
      _dragStart ??= start == end ? next < start : (next - start).abs() < (next - end).abs();
      final range = _dragStart!
          ? RangeValues(next.clamp(slider.min, end), end)
          : RangeValues(start, next.clamp(start, slider.max));
      if (range == _lastValue) return;
      _lastValue = range;
      slider.onChanged?.call(range);
    }
  }

  void _end(PointerEvent event) {
    if (_buttonPointer != event.pointer) return;
    _buttonPointer = null;
    final slider = widget.child;
    if (slider is Slider) slider.onChangeEnd?.call(_lastValue as double);
    if (slider is RangeSlider) slider.onChangeEnd?.call(_lastValue as RangeValues);
  }

  @override
  Widget build(BuildContext context) {
    final scope = StylusControlScope.maybeOf(context);
    if (scope == null) return widget.child;
    return Listener(
      onPointerDown: (event) => _down(event, scope),
      onPointerMove: _update,
      onPointerUp: _end,
      onPointerCancel: _end,
      child: widget.child,
    );
  }
}
