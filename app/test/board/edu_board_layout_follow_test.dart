import 'dart:ui' show Offset, Rect, Size;

import 'package:dsh_app/board/edu_board_layout.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:flutter_test/flutter_test.dart';

EduBoardDoc _twoColumnDoc() {
  const s1 = EduBoardStep(
    id: 's1',
    columnIndex: 0,
    order: 0,
    kind: EduStepKind.problem,
    title: '第一列步骤 1',
    body: '先列出条件',
  );
  const s2 = EduBoardStep(
    id: 's2',
    columnIndex: 0,
    order: 1,
    kind: EduStepKind.derivation,
    title: '第一列步骤 2',
    body: '展开中间推导',
  );
  const s3 = EduBoardStep(
    id: 's3',
    columnIndex: 1,
    order: 2,
    kind: EduStepKind.result,
    title: '第二列结论',
    body: '得出最终结果',
  );
  return const EduBoardDoc(
    id: 'follow-test-doc',
    title: '两列白板',
    columns: [
      EduBoardColumn(id: 'c1', title: '一、准备', steps: [s1, s2]),
      EduBoardColumn(id: 'c2', title: '二、结论', steps: [s3]),
    ],
    steps: [s1, s2, s3],
  );
}

void main() {
  group('EduBoardLayout world coordinates', () {
    test('measuring tall cards adjusts the vertical spacing without moving the following column', () {
      final doc = _twoColumnDoc();
      final initial = EduBoardLayout.compute(doc);
      final measured = EduBoardLayout.compute(doc, measuredHeights: const {'s1': 720, 's2': 720});
      expect(measured.steps['s2']!.rect.top, measured.steps['s1']!.rect.bottom + EduBoardMetrics.cardGap);
      expect(measured.steps['s3']!.rect, initial.steps['s3']!.rect);
      expect(measured.columns.map((c) => c.left), [32, 460]);
      expect(measured.bounds.bottom, measured.steps['s2']!.rect.bottom);
    });
  });

  group('EduBoardCamera.followRect & columnVisible', () {
    const prevCol = Rect.fromLTWH(32, 58, 380, 420);
    const wideTarget = Rect.fromLTWH(448, 58, 380, 260);
    const narrowTarget = Rect.fromLTWH(460, 58, 380, 260);

    test('frames both previousColumn and target when union fits at candidate zoom', () {
      const viewport = Size(1280, 800);
      final current = EduBoardCamera.focusRect(prevCol, viewport);
      expect(EduBoardCamera.columnVisible(current, viewport, prevCol), isTrue);

      final followed = EduBoardCamera.followRect(
        wideTarget,
        viewport,
        current: current,
        previousColumn: prevCol,
      );
      final candidate = EduBoardCamera.focusRect(wideTarget, viewport);
      expect(followed.y, closeTo(candidate.y, 1e-6));
      expect(followed.zoom, closeTo(candidate.zoom, 1e-6));

      final visible = followed.visibleWorldRect(viewport);
      expect(visible.left, lessThanOrEqualTo(prevCol.left));
      expect(visible.right, greaterThanOrEqualTo(wideTarget.right));
      expect(EduBoardCamera.columnVisible(followed, viewport, prevCol), isTrue);
      expect(EduBoardCamera.columnVisible(followed, viewport, wideTarget), isTrue);
    });

    test('left-aligns target while keeping previousColumn right edge visible when union overflows', () {
      const viewport = Size(700, 800);
      final current = EduBoardCamera.focusRect(prevCol, viewport);
      expect(EduBoardCamera.columnVisible(current, viewport, prevCol), isTrue);

      final followed = EduBoardCamera.followRect(
        narrowTarget,
        viewport,
        current: current,
        previousColumn: prevCol,
      );
      final candidate = EduBoardCamera.focusRect(narrowTarget, viewport);
      expect(followed.y, closeTo(candidate.y, 1e-6));
      expect(followed.zoom, closeTo(candidate.zoom, 1e-6));

      // Target stays left of center and fully inside the viewport.
      final targetScreenLeft = followed.worldToScreen(narrowTarget.topLeft).dx;
      final targetScreenRight = followed.worldToScreen(narrowTarget.topRight).dx;
      final centeredLeft = candidate.worldToScreen(narrowTarget.topLeft).dx;
      expect(targetScreenLeft, greaterThanOrEqualTo(36.0));
      expect(targetScreenLeft, lessThan(centeredLeft));
      expect(targetScreenRight, lessThanOrEqualTo(viewport.width));

      // Previous column's right edge stays visibly inside the left edge of the viewport.
      final prevRightScreen = followed.worldToScreen(prevCol.topRight).dx;
      expect(prevRightScreen, greaterThan(0.0));
      expect(prevRightScreen, lessThan(targetScreenLeft));
      expect(EduBoardCamera.columnVisible(followed, viewport, prevCol), isTrue);
    });

    test('falls back to focusRect when previousColumn is outside current viewport', () {
      const viewport = Size(1280, 800);
      const farAway = EduBoardCamera(x: -2400, y: 0, zoom: 1.0);
      expect(EduBoardCamera.columnVisible(farAway, viewport, prevCol), isFalse);

      final followed = EduBoardCamera.followRect(
        wideTarget,
        viewport,
        current: farAway,
        previousColumn: prevCol,
      );
      final candidate = EduBoardCamera.focusRect(wideTarget, viewport);
      expect(followed.x, closeTo(candidate.x, 1e-6));
      expect(followed.y, closeTo(candidate.y, 1e-6));
      expect(followed.zoom, closeTo(candidate.zoom, 1e-6));
    });

    test('equals focusRect when previousColumn is null', () {
      const viewport = Size(1024, 768);
      const current = EduBoardCamera(x: 10, y: 20, zoom: 1.0);

      final followed = EduBoardCamera.followRect(wideTarget, viewport, current: current);
      final candidate = EduBoardCamera.focusRect(wideTarget, viewport);
      expect(followed.x, closeTo(candidate.x, 1e-6));
      expect(followed.y, closeTo(candidate.y, 1e-6));
      expect(followed.zoom, closeTo(candidate.zoom, 1e-6));
    });

    test('stays finite and within zoom bounds for degenerate, non-finite, and ultra-wide targets', () {
      const viewport = Size(700, 800);
      final current = EduBoardCamera.focusRect(prevCol, viewport);

      final weirdTargets = [
        const Rect.fromLTWH(double.nan, 0, 380, 200),
        const Rect.fromLTWH(0, double.infinity, 380, 200),
        const Rect.fromLTWH(460, 58, 5000, 220),
        const Rect.fromLTRB(900, 300, 460, 58),
        Rect.zero,
      ];

      for (final t in weirdTargets) {
        final cam = EduBoardCamera.followRect(
          t,
          viewport,
          current: current,
          previousColumn: prevCol,
        );
        expect(cam.x.isFinite, isTrue);
        expect(cam.y.isFinite, isTrue);
        expect(cam.zoom.isFinite, isTrue);
        expect(cam.zoom, inInclusiveRange(EduBoardMetrics.minZoom, EduBoardMetrics.maxZoom));
      }

      // Invalid viewport or invalid current camera still returns safe finite values.
      final badViewport = EduBoardCamera.followRect(
        wideTarget,
        Size.zero,
        current: const EduBoardCamera(x: double.nan, y: double.infinity, zoom: -2),
        previousColumn: prevCol,
      );
      expect(badViewport.x.isFinite, isTrue);
      expect(badViewport.y.isFinite, isTrue);
      expect(badViewport.zoom, inInclusiveRange(EduBoardMetrics.minZoom, EduBoardMetrics.maxZoom));
    });

    test('preserves focusRect, fitBounds, and zoomAround invariants', () {
      const viewport = Size(1280, 800);
      final focused = EduBoardCamera.focusRect(wideTarget, viewport);
      expect(focused.worldToScreen(wideTarget.center).dx, closeTo(viewport.width / 2, 1e-6));

      const bounds = Rect.fromLTWH(32, 24, 1600, 900);
      final fitted = EduBoardCamera.fitBounds(bounds, viewport);
      final vis = fitted.visibleWorldRect(viewport);
      expect(vis.left, lessThanOrEqualTo(bounds.left));
      expect(vis.right, greaterThanOrEqualTo(bounds.right));
      expect(fitted.zoom, inInclusiveRange(EduBoardMetrics.minZoom, EduBoardMetrics.maxZoom));

      const focal = Offset(320, 240);
      final before = fitted.screenToWorld(focal);
      final zoomed = fitted.zoomAround(focal, 1.8);
      final after = zoomed.screenToWorld(focal);
      expect(after.dx, closeTo(before.dx, 1e-6));
      expect(after.dy, closeTo(before.dy, 1e-6));
      expect(zoomed.zoom, inInclusiveRange(EduBoardMetrics.minZoom, EduBoardMetrics.maxZoom));
    });
  });
}
