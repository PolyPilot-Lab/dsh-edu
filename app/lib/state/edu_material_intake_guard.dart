// Single-writer coordination guard shared between the bookshelf drawer and
// the home study desk so concurrent material-intake triggers never stack
// overlapping modal sheets or reopen after a newer sheet has closed.

import 'package:flutter_riverpod/flutter_riverpod.dart';

final eduMaterialIntakeGuardProvider = Provider((ref) => EduMaterialIntakeGuard());

final class EduMaterialIntakeGuard {
  bool _busy = false;
  int _epoch = 0;

  bool get busy => _busy;

  /// Captures an idle token invalidated as soon as any intake flow starts.
  bool Function() captureIdle() {
    final epoch = _epoch;
    return () => !_busy && epoch == _epoch;
  }

  Future<void> run(Future<void> Function() open) async {
    if (_busy) return;
    _busy = true;
    _epoch++;
    try {
      await open();
    } finally {
      _busy = false;
    }
  }
}
