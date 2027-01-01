import 'dart:ui' show Offset, PointerDeviceKind;

import 'package:dsh_app/board/edu_board_gestures.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('EduBoardGestureTracker — multi-finger tap shortcuts', () {
    test('2-finger tap fires undo once only on last finger up', () {
      final tracker = EduBoardGestureTracker();

      tracker.down(1, const Offset(100, 100), timeMs: 1000);
      expect(tracker.isMultiTouchActive, isFalse);
      expect(tracker.isPinching, isFalse);

      tracker.down(2, const Offset(160, 110), timeMs: 1030);
      expect(tracker.isMultiTouchActive, isTrue);
      expect(tracker.isPinching, isFalse);

      // Small jitter within tapSlop (12.0) keeps the tap valid.
      tracker.move(1, const Offset(108, 106), timeMs: 1050); // dist == 10.0
      tracker.move(2, const Offset(172, 110), timeMs: 1060); // dist == 12.0 (boundary)
      expect(tracker.isPinching, isFalse);

      expect(tracker.up(2, timeMs: 1090), isNull);
      expect(tracker.isMultiTouchActive, isFalse);

      expect(tracker.up(1, timeMs: 1120), EduBoardEditShortcut.undo);
      expect(tracker.isMultiTouchActive, isFalse);
      expect(tracker.isPinching, isFalse);
    });

    test('3-finger tap fires redo once only on last finger up', () {
      final tracker = EduBoardGestureTracker();

      tracker.down(1, const Offset(40, 40), timeMs: 100);
      tracker.down(2, const Offset(80, 40), timeMs: 130);
      tracker.down(3, const Offset(120, 40), timeMs: 160);
      expect(tracker.isMultiTouchActive, isTrue);

      expect(tracker.up(1, timeMs: 200), isNull);
      expect(tracker.isMultiTouchActive, isTrue);
      expect(tracker.up(3, timeMs: 220), isNull);
      expect(tracker.isMultiTouchActive, isFalse);
      expect(tracker.up(2, timeMs: 240), EduBoardEditShortcut.redo);
    });

    test('back-to-back 2-finger and 3-finger taps resolve cleanly', () {
      final tracker = EduBoardGestureTracker();

      tracker.down(1, const Offset(10, 10), timeMs: 10);
      tracker.down(2, const Offset(50, 10), timeMs: 20);
      expect(tracker.up(1, timeMs: 60), isNull);
      expect(tracker.up(2, timeMs: 70), EduBoardEditShortcut.undo);

      tracker.down(3, const Offset(10, 10), timeMs: 200);
      tracker.down(4, const Offset(50, 10), timeMs: 220);
      tracker.down(5, const Offset(90, 10), timeMs: 240);
      expect(tracker.up(3, timeMs: 280), isNull);
      expect(tracker.up(4, timeMs: 290), isNull);
      expect(tracker.up(5, timeMs: 300), EduBoardEditShortcut.redo);
    });

    test('1-finger tap and 4-finger tap never trigger', () {
      final tracker = EduBoardGestureTracker();

      // 1-finger tap
      tracker.down(1, const Offset(50, 50), timeMs: 10);
      expect(tracker.isMultiTouchActive, isFalse);
      expect(tracker.up(1, timeMs: 60), isNull);

      // 4-finger tap
      tracker.down(10, const Offset(10, 10), timeMs: 200);
      tracker.down(11, const Offset(40, 10), timeMs: 210);
      tracker.down(12, const Offset(70, 10), timeMs: 220);
      tracker.down(13, const Offset(100, 10), timeMs: 230);
      expect(tracker.isMultiTouchActive, isTrue);
      expect(tracker.up(10, timeMs: 250), isNull);
      expect(tracker.up(11, timeMs: 260), isNull);
      expect(tracker.up(12, timeMs: 270), isNull);
      expect(tracker.up(13, timeMs: 280), isNull);

      // Clean state afterwards: subsequent 2-finger tap works.
      tracker.down(20, const Offset(10, 10), timeMs: 500);
      tracker.down(21, const Offset(40, 10), timeMs: 510);
      expect(tracker.up(20, timeMs: 550), isNull);
      expect(tracker.up(21, timeMs: 560), EduBoardEditShortcut.undo);
    });

    test('rolling 3-finger sequence with peak 2 never triggers', () {
      final tracker = EduBoardGestureTracker();

      tracker.down(1, const Offset(10, 10), timeMs: 0);
      tracker.down(2, const Offset(50, 10), timeMs: 20);
      expect(tracker.up(1, timeMs: 40), isNull);
      tracker.down(3, const Offset(90, 10), timeMs: 60);
      expect(tracker.up(2, timeMs: 80), isNull);
      expect(tracker.up(3, timeMs: 100), isNull);
    });
  });

  group('EduBoardGestureTracker — pinch/drag exclusion', () {
    test('2-finger drag exceeding tapSlop sets isPinching until all fingers lift', () {
      final tracker = EduBoardGestureTracker();

      tracker.down(1, const Offset(100, 100), timeMs: 0);
      tracker.down(2, const Offset(200, 100), timeMs: 20);
      expect(tracker.isPinching, isFalse);

      // Move beyond default tapSlop (12.0).
      tracker.move(2, const Offset(220, 100), timeMs: 50);
      expect(tracker.isPinching, isTrue);

      // Even returning to the start point keeps pinch active and tap invalidated.
      tracker.move(2, const Offset(200, 100), timeMs: 70);
      expect(tracker.isPinching, isTrue);

      // First finger lifts: still pinching until all active touches lift.
      expect(tracker.up(1, timeMs: 90), isNull);
      expect(tracker.isPinching, isTrue);

      // Last finger lifts: returns null and resets isPinching.
      expect(tracker.up(2, timeMs: 110), isNull);
      expect(tracker.isPinching, isFalse);
      expect(tracker.isMultiTouchActive, isFalse);
    });

    test('1-finger drag is not pinching unless a second touch joins', () {
      final tracker = EduBoardGestureTracker();

      tracker.down(1, const Offset(0, 0), timeMs: 0);
      tracker.move(1, const Offset(30, 0), timeMs: 20);
      expect(tracker.isPinching, isFalse);

      tracker.down(2, const Offset(80, 0), timeMs: 40);
      expect(tracker.isPinching, isTrue);

      expect(tracker.up(1, timeMs: 60), isNull);
      expect(tracker.isPinching, isTrue);
      expect(tracker.up(2, timeMs: 80), isNull);
      expect(tracker.isPinching, isFalse);
    });

    test('pinch state clears only after all active touches cancel', () {
      final tracker = EduBoardGestureTracker();

      tracker.down(1, const Offset(0, 0), timeMs: 0);
      tracker.down(2, const Offset(50, 0), timeMs: 10);
      tracker.move(1, const Offset(25, 0), timeMs: 30);
      expect(tracker.isPinching, isTrue);

      tracker.cancel(1);
      expect(tracker.isPinching, isTrue);

      tracker.cancel(2);
      expect(tracker.isPinching, isFalse);
      expect(tracker.isMultiTouchActive, isFalse);
    });
  });

  group('EduBoardGestureTracker — timing boundaries', () {
    test('spread exceeding multiFingerSpreadMs returns null; exact boundary succeeds', () {
      final tracker = EduBoardGestureTracker(multiFingerSpreadMs: 140);

      // Exact boundary: 140ms -> succeeds
      tracker.down(1, const Offset(0, 0), timeMs: 100);
      tracker.down(2, const Offset(50, 0), timeMs: 240);
      expect(tracker.up(1, timeMs: 280), isNull);
      expect(tracker.up(2, timeMs: 300), EduBoardEditShortcut.undo);

      // Exceeds boundary: 141ms -> null
      tracker.down(3, const Offset(0, 0), timeMs: 1000);
      tracker.down(4, const Offset(50, 0), timeMs: 1141);
      expect(tracker.up(3, timeMs: 1180), isNull);
      expect(tracker.up(4, timeMs: 1200), isNull);

      // 3-finger spread exceeding boundary -> null
      tracker.down(5, const Offset(0, 0), timeMs: 2000);
      tracker.down(6, const Offset(40, 0), timeMs: 2080);
      tracker.down(7, const Offset(80, 0), timeMs: 2141);
      expect(tracker.up(5, timeMs: 2180), isNull);
      expect(tracker.up(6, timeMs: 2190), isNull);
      expect(tracker.up(7, timeMs: 2200), isNull);
    });

    test('duration exceeding maxTapMs returns null; exact boundary succeeds', () {
      final tracker = EduBoardGestureTracker(maxTapMs: 320);

      // Exact boundary: 320ms -> succeeds
      tracker.down(1, const Offset(0, 0), timeMs: 100);
      tracker.down(2, const Offset(50, 0), timeMs: 150);
      expect(tracker.up(1, timeMs: 400), isNull);
      expect(tracker.up(2, timeMs: 420), EduBoardEditShortcut.undo);

      // Exceeds boundary: 321ms -> null
      tracker.down(3, const Offset(0, 0), timeMs: 1000);
      tracker.down(4, const Offset(50, 0), timeMs: 1050);
      expect(tracker.up(3, timeMs: 1300), isNull);
      expect(tracker.up(4, timeMs: 1321), isNull);
    });

    test('equal zero timestamps work cleanly without throwing', () {
      final tracker = EduBoardGestureTracker();

      tracker.down(1, const Offset(0, 0));
      tracker.down(2, const Offset(50, 0));
      expect(tracker.up(1), isNull);
      expect(tracker.up(2), EduBoardEditShortcut.undo);
    });
  });

  group('EduBoardGestureTracker — stylus double-tap', () {
    test('stylus double-tap fires toggleEraser and triple-tap fires once only', () {
      final tracker = EduBoardGestureTracker();

      // First tap
      tracker.down(1, const Offset(100, 100), kind: PointerDeviceKind.stylus, timeMs: 0);
      expect(tracker.stylusActive, isTrue);
      tracker.move(1, const Offset(105, 104), timeMs: 20);
      expect(tracker.up(1, timeMs: 50), isNull);
      expect(tracker.stylusActive, isFalse);

      // Second tap within doubleTapWindowMs (340) and doubleTapSlop (24.0)
      tracker.down(2, const Offset(112, 109), kind: PointerDeviceKind.stylus, timeMs: 180);
      expect(tracker.stylusActive, isTrue);
      expect(tracker.up(2, timeMs: 230), EduBoardEditShortcut.toggleEraser);
      expect(tracker.stylusActive, isFalse);

      // Third tap immediately after must NOT fire again (pending cleared).
      tracker.down(3, const Offset(112, 109), kind: PointerDeviceKind.stylus, timeMs: 280);
      expect(tracker.up(3, timeMs: 320), isNull);

      // Fourth tap pairs with the third tap and fires again.
      tracker.down(4, const Offset(112, 109), kind: PointerDeviceKind.stylus, timeMs: 400);
      expect(tracker.up(4, timeMs: 440), EduBoardEditShortcut.toggleEraser);
    });

    test('interval > doubleTapWindowMs returns null and promotes second tap to pending', () {
      final tracker = EduBoardGestureTracker(doubleTapWindowMs: 340);

      // Exact boundary: second down - first up == 340ms -> triggers
      tracker.down(1, const Offset(50, 50), kind: PointerDeviceKind.stylus, timeMs: 0);
      expect(tracker.up(1, timeMs: 50), isNull);
      tracker.down(2, const Offset(50, 50), kind: PointerDeviceKind.stylus, timeMs: 390);
      expect(tracker.up(2, timeMs: 430), EduBoardEditShortcut.toggleEraser);

      // Exceeds window: 341ms -> null
      tracker.down(3, const Offset(50, 50), kind: PointerDeviceKind.stylus, timeMs: 1000);
      expect(tracker.up(3, timeMs: 1050), isNull);
      tracker.down(4, const Offset(50, 50), kind: PointerDeviceKind.stylus, timeMs: 1391);
      expect(tracker.up(4, timeMs: 1430), isNull);

      // Next tap within window of tap 4 triggers toggleEraser.
      tracker.down(5, const Offset(50, 50), kind: PointerDeviceKind.stylus, timeMs: 1530);
      expect(tracker.up(5, timeMs: 1570), EduBoardEditShortcut.toggleEraser);
    });

    test('distance > doubleTapSlop returns null; exact boundary succeeds', () {
      final tracker = EduBoardGestureTracker(doubleTapSlop: 24.0);

      // Exact boundary: 24.0 -> triggers
      tracker.down(1, const Offset(100, 100), kind: PointerDeviceKind.stylus, timeMs: 0);
      expect(tracker.up(1, timeMs: 40), isNull);
      tracker.down(2, const Offset(124, 100), kind: PointerDeviceKind.stylus, timeMs: 120);
      expect(tracker.up(2, timeMs: 160), EduBoardEditShortcut.toggleEraser);

      // Exceeds doubleTapSlop: 25.0 -> null
      tracker.down(3, const Offset(100, 100), kind: PointerDeviceKind.stylus, timeMs: 500);
      expect(tracker.up(3, timeMs: 540), isNull);
      tracker.down(4, const Offset(125, 100), kind: PointerDeviceKind.stylus, timeMs: 620);
      expect(tracker.up(4, timeMs: 660), isNull);
    });

    test('stylus stroke exceeding tapSlop or maxTapMs never triggers and clears pending tap', () {
      final tracker = EduBoardGestureTracker(tapSlop: 12.0, maxTapMs: 320);

      // Valid first tap followed by a drag stroke (> tapSlop)
      tracker.down(1, const Offset(50, 50), kind: PointerDeviceKind.stylus, timeMs: 0);
      expect(tracker.up(1, timeMs: 40), isNull);
      tracker.down(2, const Offset(50, 50), kind: PointerDeviceKind.stylus, timeMs: 100);
      tracker.move(2, const Offset(70, 50), timeMs: 120);
      expect(tracker.up(2, timeMs: 140), isNull);
      // Subsequent tap cannot pair with tap 1 because the stroke cleared pending state.
      tracker.down(3, const Offset(50, 50), kind: PointerDeviceKind.stylus, timeMs: 180);
      expect(tracker.up(3, timeMs: 210), isNull);

      // Long press (> maxTapMs) clears pending tap 3 and returns null.
      tracker.down(4, const Offset(50, 50), kind: PointerDeviceKind.stylus, timeMs: 250);
      expect(tracker.up(4, timeMs: 600), isNull);
      tracker.down(5, const Offset(50, 50), kind: PointerDeviceKind.stylus, timeMs: 650);
      expect(tracker.up(5, timeMs: 690), isNull);
    });

    test('invertedStylus is ignored completely', () {
      final tracker = EduBoardGestureTracker();

      tracker.down(1, const Offset(50, 50), kind: PointerDeviceKind.invertedStylus, timeMs: 0);
      expect(tracker.stylusActive, isFalse);
      expect(tracker.up(1, timeMs: 40), isNull);

      tracker.down(2, const Offset(50, 50), kind: PointerDeviceKind.invertedStylus, timeMs: 100);
      expect(tracker.stylusActive, isFalse);
      expect(tracker.up(2, timeMs: 140), isNull);

      // Two simultaneous invertedStylus pointers do not trigger touch undo either.
      tracker.down(3, const Offset(10, 10), kind: PointerDeviceKind.invertedStylus, timeMs: 300);
      tracker.down(4, const Offset(50, 10), kind: PointerDeviceKind.invertedStylus, timeMs: 310);
      expect(tracker.isMultiTouchActive, isFalse);
      expect(tracker.up(3, timeMs: 340), isNull);
      expect(tracker.up(4, timeMs: 350), isNull);
    });
  });

  group('EduBoardGestureTracker — palm rejection & mixed gestures', () {
    test('touch pointers during stylusActive are ignored completely', () {
      final tracker = EduBoardGestureTracker();

      tracker.down(1, const Offset(200, 200), kind: PointerDeviceKind.stylus, timeMs: 0);
      expect(tracker.stylusActive, isTrue);

      // 2-finger touch while stylus is down: ignored.
      tracker.down(10, const Offset(20, 20), kind: PointerDeviceKind.touch, timeMs: 10);
      tracker.down(11, const Offset(80, 20), kind: PointerDeviceKind.touch, timeMs: 20);
      expect(tracker.isMultiTouchActive, isFalse);
      expect(tracker.isPinching, isFalse);

      tracker.move(10, const Offset(60, 20), timeMs: 30);
      expect(tracker.isPinching, isFalse);

      expect(tracker.up(10, timeMs: 40), isNull);
      expect(tracker.up(11, timeMs: 50), isNull);

      // 3-finger touch while stylus is down: ignored.
      tracker.down(12, const Offset(10, 10), kind: PointerDeviceKind.touch, timeMs: 60);
      tracker.down(13, const Offset(40, 10), kind: PointerDeviceKind.touch, timeMs: 70);
      tracker.down(14, const Offset(70, 10), kind: PointerDeviceKind.touch, timeMs: 80);
      expect(tracker.isMultiTouchActive, isFalse);
      expect(tracker.up(12, timeMs: 90), isNull);
      expect(tracker.up(13, timeMs: 100), isNull);
      // Leave touch 14 down until after stylus lifts.

      expect(tracker.up(1, timeMs: 110), isNull);
      expect(tracker.stylusActive, isFalse);

      // Touch 14 lifting after stylus was rejected on down and must return null.
      expect(tracker.up(14, timeMs: 120), isNull);
      expect(tracker.isMultiTouchActive, isFalse);
    });

    test('stylus landing preempts resting touches so mixed gestures never fire undo/redo', () {
      final tracker = EduBoardGestureTracker();

      tracker.down(1, const Offset(10, 10), kind: PointerDeviceKind.touch, timeMs: 0);
      tracker.down(2, const Offset(60, 10), kind: PointerDeviceKind.touch, timeMs: 10);
      expect(tracker.isMultiTouchActive, isTrue);

      tracker.down(9, const Offset(200, 200), kind: PointerDeviceKind.stylus, timeMs: 20);
      expect(tracker.stylusActive, isTrue);
      expect(tracker.isMultiTouchActive, isFalse);
      expect(tracker.isPinching, isFalse);

      expect(tracker.up(9, timeMs: 60), isNull);
      expect(tracker.stylusActive, isFalse);

      // Resting touches lifting afterwards must not fire undo.
      expect(tracker.up(1, timeMs: 80), isNull);
      expect(tracker.up(2, timeMs: 90), isNull);
    });
  });

  group('EduBoardGestureTracker — defensive safety & cleanup', () {
    test('unknown pointer, duplicate up, duplicate down, and cancel never throw', () {
      final tracker = EduBoardGestureTracker();

      // Unknown pointer operations
      tracker.move(999, const Offset(10, 10), timeMs: 10);
      tracker.cancel(999);
      expect(tracker.up(999, timeMs: 20), isNull);

      // Duplicate down & duplicate up
      tracker.down(1, const Offset(0, 0), timeMs: 100);
      tracker.down(1, const Offset(500, 500), timeMs: 105); // ignored duplicate
      tracker.down(2, const Offset(50, 0), timeMs: 110);
      expect(tracker.up(1, timeMs: 140), isNull);
      expect(tracker.up(2, timeMs: 150), EduBoardEditShortcut.undo);
      expect(tracker.up(2, timeMs: 160), isNull); // duplicate up
      expect(tracker.up(1, timeMs: 170), isNull); // duplicate up

      // Cancel mid-tap invalidates 2-finger tap and cleans up state
      tracker.down(3, const Offset(0, 0), timeMs: 300);
      tracker.down(4, const Offset(50, 0), timeMs: 310);
      tracker.cancel(3);
      expect(tracker.isMultiTouchActive, isFalse);
      expect(tracker.up(4, timeMs: 350), isNull);

      // Cancel stylus mid-double-tap clears stylusActive and pending tap
      tracker.down(5, const Offset(10, 10), kind: PointerDeviceKind.stylus, timeMs: 500);
      expect(tracker.up(5, timeMs: 530), isNull);
      tracker.down(6, const Offset(10, 10), kind: PointerDeviceKind.stylus, timeMs: 600);
      expect(tracker.stylusActive, isTrue);
      tracker.cancel(6);
      expect(tracker.stylusActive, isFalse);
      tracker.down(7, const Offset(10, 10), kind: PointerDeviceKind.stylus, timeMs: 650);
      expect(tracker.up(7, timeMs: 680), isNull);
    });

    test('non-finite coordinates invalidate safely without throwing', () {
      final tracker = EduBoardGestureTracker();

      tracker.down(1, const Offset(0, 0), timeMs: 0);
      tracker.down(2, const Offset(50, 0), timeMs: 10);
      tracker.move(1, const Offset(double.nan, 0), timeMs: 20);
      expect(tracker.isPinching, isTrue);
      expect(tracker.up(1, timeMs: 40), isNull);
      expect(tracker.up(2, timeMs: 50), isNull);
      expect(tracker.isPinching, isFalse);
    });

    test('reset clears all active touch, pinch, stylus, and pending tap state', () {
      final tracker = EduBoardGestureTracker();

      tracker.down(1, const Offset(10, 10), kind: PointerDeviceKind.stylus, timeMs: 0);
      expect(tracker.up(1, timeMs: 30), isNull); // pending stylus tap

      tracker.down(2, const Offset(0, 0), timeMs: 100);
      tracker.down(3, const Offset(40, 0), timeMs: 110);
      tracker.move(2, const Offset(30, 0), timeMs: 120);
      expect(tracker.isMultiTouchActive, isTrue);
      expect(tracker.isPinching, isTrue);

      tracker.reset();
      expect(tracker.isMultiTouchActive, isFalse);
      expect(tracker.isPinching, isFalse);
      expect(tracker.stylusActive, isFalse);

      // Pending stylus tap was also cleared by reset().
      tracker.down(4, const Offset(10, 10), kind: PointerDeviceKind.stylus, timeMs: 150);
      expect(tracker.up(4, timeMs: 180), isNull);
    });
  });
}
