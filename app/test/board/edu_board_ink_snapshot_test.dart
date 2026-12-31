import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Rect;

import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_vision_payload.dart';
import 'package:dsh_app/ui/board/edu_board_ink_snapshot.dart';
import 'package:flutter_test/flutter_test.dart';

EduBoardDoc _sampleDoc() {
  const s1 = EduBoardStep(
    id: 'c1_s1',
    columnIndex: 0,
    order: 0,
    kind: EduStepKind.problem,
    title: '求一元二次方程的解',
    body: '解方程 x^2 - 5x + 6 = 0，注意移项与因式分解符号。',
    formula: r'x^2 - 5x + 6 = 0',
  );
  const s2 = EduBoardStep(
    id: 'c1_s2',
    columnIndex: 0,
    order: 1,
    kind: EduStepKind.derivation,
    title: '因式分解并求解',
    body: '将常数项拆成两数乘积，检查一次项系数符号。',
    formula: r'(x - 2)(x - 3) = 0',
  );
  return const EduBoardDoc(
    id: 'board_quad',
    title: '一元二次方程因式分解',
    subject: '初中数学',
    columns: [
      EduBoardColumn(id: 'c1', title: '求解步骤', steps: [s1, s2]),
    ],
    steps: [s1, s2],
  );
}

EduInkStroke _lineStroke(
  Offset a,
  Offset b, {
  EduInkKind kind = EduInkKind.blue,
  double width = 4.0,
  List<List<Offset>> extras = const [],
}) {
  final mid = Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2);
  return EduInkStroke(
    kind: kind,
    width: width,
    points: [a, mid, b],
    pressures: const [0.85, 1.05, 0.9],
    extras: extras,
  );
}

Future<({int width, int height, Uint8List rgba})> _decodePngRgba(Uint8List pngBytes) async {
  final codec = await ui.instantiateImageCodec(pngBytes);
  final frame = await codec.getNextFrame();
  final image = frame.image;
  try {
    final raw = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    expect(raw, isNotNull);
    return (
      width: image.width,
      height: image.height,
      rgba: raw!.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes),
    );
  } finally {
    image.dispose();
    codec.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('selectStrokesNearSteps & computeCaptureWorldRect', () {
    final stepRects = <String, Rect>{
      'c1_s1': const Rect.fromLTWH(32, 58, 380, 160),
      'c1_s2': const Rect.fromLTWH(32, 238, 380, 160),
    };

    test('selects overlapping and adjacent strokes within margin and ignores distant ones', () {
      final onStep1 = _lineStroke(const Offset(80, 110), const Offset(220, 115));
      final adjacentStep1 = _lineStroke(const Offset(430, 120), const Offset(460, 145), kind: EduInkKind.red);
      final farAway = _lineStroke(const Offset(950, 900), const Offset(1020, 930));

      final selected = selectStrokesNearSteps(
        allStrokes: [onStep1, adjacentStep1, farAway],
        stepRects: stepRects,
        targetStepIds: const {'c1_s1'},
        margin: 64.0,
      );

      expect(selected, [onStep1, adjacentStep1]);
    });

    test('falls back to latest connected ink cluster when writing in open space', () {
      final oldClusterA = _lineStroke(const Offset(50, 900), const Offset(120, 905));
      final oldClusterB = _lineStroke(const Offset(60, 925), const Offset(130, 930));
      final latestCluster1 = _lineStroke(const Offset(820, 620), const Offset(910, 624));
      final latestCluster2 = _lineStroke(const Offset(830, 652), const Offset(925, 656), kind: EduInkKind.red);
      final latestCluster3 = _lineStroke(const Offset(835, 688), const Offset(915, 692));

      // Even when a step card is targeted, none of the strokes are near c1_s1 ->
      // should fall back to the latest connected cluster only (preserving order).
      final selectedWithTarget = selectStrokesNearSteps(
        allStrokes: [oldClusterA, oldClusterB, latestCluster1, latestCluster2, latestCluster3],
        stepRects: stepRects,
        targetStepIds: const {'c1_s1'},
        margin: 64.0,
      );
      expect(selectedWithTarget, [latestCluster1, latestCluster2, latestCluster3]);

      // Empty targetStepIds also falls back to latest cluster.
      final selectedOpenCanvas = selectStrokesNearSteps(
        allStrokes: [oldClusterA, latestCluster1, latestCluster2],
        stepRects: stepRects,
        targetStepIds: const {},
        margin: 64.0,
      );
      expect(selectedOpenCanvas, [latestCluster1, latestCluster2]);
    });

    test('returns empty list when there are no strokes', () {
      expect(
        selectStrokesNearSteps(allStrokes: const [], stepRects: stepRects, targetStepIds: const {'c1_s1'}),
        isEmpty,
      );
    });

    test('computeCaptureWorldRect returns tight union inflated by padding', () {
      final stroke = _lineStroke(const Offset(100, 200), const Offset(200, 240), width: 4.0);
      final stepRect = const Rect.fromLTWH(50, 150, 120, 60);

      final rect = computeCaptureWorldRect(
        strokes: [stroke],
        stepRects: [stepRect],
        padding: 28.0,
      );

      expect(rect.left, closeTo(50 - 28, 1e-6));
      expect(rect.top, closeTo(150 - 28, 1e-6));
      expect(rect.right, closeTo(stroke.bounds.right + 28, 1e-6));
      expect(rect.bottom, closeTo(stroke.bounds.bottom + 28, 1e-6));

      expect(computeCaptureWorldRect(strokes: const [], stepRects: const []), Rect.zero);
    });

    test('captureEduInkRegion builds tight open-space capture without stretching to distant card', () {
      final doc = _sampleDoc();
      final openStroke = _lineStroke(const Offset(900, 700), const Offset(1040, 740));
      final capture = captureEduInkRegion(
        doc: doc,
        allStrokes: [openStroke],
        stepRects: stepRects,
        targetStepIds: const {'c1_s1'},
        studentIntent: '请批改我写的因式分解',
      );

      expect(capture.strokes, [openStroke]);
      expect(capture.studentIntent, '请批改我写的因式分解');
      expect(capture.worldBounds.left, greaterThan(800));
      expect(capture.worldBounds.width, lessThan(260));
    });
  });

  group('buildInkVisionPrompt', () {
    test('includes vision, preserve-correct, mistake-first, no-spoilers, and cue/patch rules', () {
      final doc = _sampleDoc();
      final prompt = buildInkVisionPrompt(
        doc: doc,
        steps: [doc.steps.first, doc.steps.last],
        strokeCount: 7,
        surface: EduBoardSurface.chalkboard,
        customQuestion: '我这一步移项符号对吗？',
      );

      expect(prompt, contains('白板手写截图'));
      expect(prompt, contains('保留写对的部分'));
      expect(prompt, contains('第一处'));
      expect(prompt, contains('不直接甩整套标准答案'));
      expect(prompt, contains('dsh-board-cue'));
      expect(prompt, contains('dsh-board-patch'));
      expect(prompt, contains('#1 (stepId: "c1_s1"'));
      expect(prompt, contains('#2 (stepId: "c1_s2"'));
      expect(prompt, contains(r'x^2 - 5x + 6 = 0'));
      expect(prompt, contains('共 7 笔'));
      expect(prompt, contains('黑板'));
      expect(prompt, contains('高对比浅色纸面'));
      expect(prompt, contains('我这一步移项符号对吗？'));
    });

    test('handles open-canvas capture with empty steps list cleanly', () {
      final doc = _sampleDoc();
      final prompt = buildInkVisionPrompt(
        doc: doc,
        steps: const [],
        strokeCount: 3,
      );

      expect(prompt, contains('白板手写截图'));
      expect(prompt, contains('空白区'));
      expect(prompt, contains('c1_s1'));
      expect(prompt, contains('dsh-board-cue'));
    });
  });

  group('renderEduInkSnapshotPng & buildInkDraftAttachment', () {
    test('renders valid high-contrast PNG with bounded dimensions and visible ink pixels', () async {
      final doc = _sampleDoc();
      final stepRect = const Rect.fromLTWH(20, 20, 380, 180);
      final blueStroke = _lineStroke(
        const Offset(50, 125),
        const Offset(260, 130),
        kind: EduInkKind.blue,
        width: 5.0,
      );
      final redArrow = _lineStroke(
        const Offset(80, 165),
        const Offset(220, 165),
        kind: EduInkKind.red,
        width: 4.5,
        extras: const [
          [Offset(204, 154), Offset(212, 160), Offset(220, 165)],
          [Offset(204, 176), Offset(212, 170), Offset(220, 165)],
        ],
      );
      final highlightStroke = _lineStroke(
        const Offset(60, 145),
        const Offset(240, 145),
        kind: EduInkKind.highlighter,
        width: 16.0,
      );

      final worldRect = computeCaptureWorldRect(
        strokes: [blueStroke, redArrow, highlightStroke],
        stepRects: [stepRect],
      );

      // Even when surface is chalkboard, snapshot must render on high-contrast ivory paper!
      final pngBytes = await renderEduInkSnapshotPng(
        worldRect: worldRect,
        strokes: [blueStroke, redArrow, highlightStroke],
        stepHeaders: [(step: doc.steps.first, rect: stepRect)],
        surface: EduBoardSurface.chalkboard,
      );

      // Verify PNG signature magic bytes (89 50 4E 47 0D 0A 1A 0A).
      expect(pngBytes.length, greaterThan(128));
      expect(pngBytes.sublist(0, 8), const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);

      final decoded = await _decodePngRgba(pngBytes);
      expect(decoded.width, greaterThan(100));
      expect(decoded.height, greaterThan(80));
      expect(decoded.width, lessThanOrEqualTo(1024));
      expect(decoded.height, lessThanOrEqualTo(1024));

      // Verify high-contrast ivory paper background AND visible blue, red, and amber ink pixels.
      var ivoryPixels = 0;
      var blueInkPixels = 0;
      var redInkPixels = 0;
      var amberHighlightPixels = 0;

      final rgba = decoded.rgba;
      for (var i = 0; i < rgba.length; i += 4) {
        final r = rgba[i];
        final g = rgba[i + 1];
        final b = rgba[i + 2];
        final a = rgba[i + 3];
        if (a < 200) continue;
        if (r >= 245 && g >= 243 && b >= 235) {
          ivoryPixels++;
        } else if (b > 110 && r < 40 && b - r > 80) {
          blueInkPixels++;
        } else if (r > 165 && g < 60 && b < 60) {
          redInkPixels++;
        } else if (r > 210 && g > 155 && b < 130 && r - b > 80) {
          amberHighlightPixels++;
        }
      }

      expect(ivoryPixels, greaterThan(1000), reason: 'Expected bright ivory paper background even for chalkboard');
      expect(blueInkPixels, greaterThan(100), reason: 'Expected crisp deep-blue pen ink pixels');
      expect(redInkPixels, greaterThan(80), reason: 'Expected crisp deep-red pen/arrow ink pixels');
      expect(amberHighlightPixels, greaterThan(100), reason: 'Expected translucent amber highlighter pixels');
    });

    test('downscales oversized world rects strictly within maxDimension', () async {
      final wideStroke = _lineStroke(const Offset(0, 0), const Offset(3200, 1600), width: 6.0);
      final pngBytes = await renderEduInkSnapshotPng(
        worldRect: const Rect.fromLTWH(0, 0, 3200, 1600),
        strokes: [wideStroke],
        surface: EduBoardSurface.gridPaper,
        maxDimension: 512.0,
      );

      expect(pngBytes.sublist(0, 4), const [0x89, 0x50, 0x4E, 0x47]);
      final decoded = await _decodePngRgba(pngBytes);
      expect(decoded.width, lessThanOrEqualTo(512));
      expect(decoded.height, lessThanOrEqualTo(512));
      expect(decoded.width, 512);
      expect(decoded.height, closeTo(256, 2));
    });

    test('buildInkDraftAttachment returns inline image DraftAttachment ready for ChatScreen', () async {
      final doc = _sampleDoc();
      final stepRect = const Rect.fromLTWH(0, 0, 360, 160);
      final stroke = _lineStroke(const Offset(40, 100), const Offset(200, 120));

      final attachment = await buildInkDraftAttachment(
        worldRect: computeCaptureWorldRect(strokes: [stroke], stepRects: [stepRect]),
        strokes: [stroke],
        stepHeaders: [(step: doc.steps.first, rect: stepRect)],
      );

      expect(attachment.isImage, isTrue);
      expect(attachment.mediaType, 'image/png');
      expect(attachment.name, 'whiteboard-ink-c1_s1.png');
      expect(attachment.bytes.sublist(0, 4), const [0x89, 0x50, 0x4E, 0x47]);
      expect(attachment.size, greaterThan(128));

      // Open-canvas fallback without step headers or explicit stepId.
      final openAttachment = await buildInkDraftAttachment(
        worldRect: computeCaptureWorldRect(strokes: [stroke], stepRects: const []),
        strokes: [stroke],
      );
      expect(openAttachment.isImage, isTrue);
      expect(openAttachment.name, 'whiteboard-ink-canvas.png');

      // Explicit stepId gets filename-sanitized cleanly.
      final customAttachment = await buildInkDraftAttachment(
        worldRect: Rect.zero,
        strokes: [EduInkStroke(kind: EduInkKind.blue, width: 4.0, points: const [Offset(40, 40)])],
        stepId: 'step 2/part a',
      );
      expect(customAttachment.isImage, isTrue);
      expect(customAttachment.name, 'whiteboard-ink-step-2-part-a.png');
      expect(customAttachment.bytes.sublist(0, 4), const [0x89, 0x50, 0x4E, 0x47]);
    });

    test('renders partially cropped step header and single-dot highlighter safely', () async {
      final doc = _sampleDoc();
      final tallStepRect = const Rect.fromLTWH(20, 0, 380, 260);
      final dotHighlight = EduInkStroke(
        kind: EduInkKind.highlighter,
        width: 16.0,
        points: const [Offset(160, 180)],
      );
      final pngBytes = await renderEduInkSnapshotPng(
        worldRect: const Rect.fromLTWH(0, 120, 420, 160),
        strokes: [dotHighlight],
        stepHeaders: [(step: doc.steps.last, rect: tallStepRect)],
      );

      expect(pngBytes.sublist(0, 8), const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
      final decoded = await _decodePngRgba(pngBytes);
      expect(decoded.width, lessThanOrEqualTo(1024));
      expect(decoded.height, lessThanOrEqualTo(1024));
    });
  });
}
