// Unit tests for pure-Dart visual question clip, ink-box trim, gray-paper
// background whitening, 4-corner projective deskew, and answer-preserving
// visual question binding (app/lib/edu/edu_exam_visual_clip.dart).

import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_app/edu/edu_exam_splitter.dart';
import 'package:dsh_app/edu/edu_exam_visual_clip.dart';
import 'package:flutter_test/flutter_test.dart';

void _fillRect(
  EduRasterImage img,
  int x0,
  int y0,
  int x1,
  int y1, {
  required int r,
  required int g,
  required int b,
  int a = 255,
}) {
  final left = x0.clamp(0, img.width);
  final top = y0.clamp(0, img.height);
  final right = x1.clamp(0, img.width);
  final bottom = y1.clamp(0, img.height);
  for (var y = top; y < bottom; y++) {
    for (var x = left; x < right; x++) {
      final off = (y * img.width + x) * 4;
      img.rgba[off] = r;
      img.rgba[off + 1] = g;
      img.rgba[off + 2] = b;
      img.rgba[off + 3] = a;
    }
  }
}

/// Generates a synthetic phone photo with a horizontal illumination gradient
/// (`leftBg` on left edge -> `rightBg` on right edge).
EduRasterImage _gradientPaper(int w, int h, {int leftBg = 150, int rightBg = 238}) {
  final rgba = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final t = w <= 1 ? 0.0 : x / (w - 1);
      final bg = (leftBg + (rightBg - leftBg) * t).round().clamp(0, 255);
      final off = (y * w + x) * 4;
      rgba[off] = bg;
      rgba[off + 1] = (bg - 2).clamp(0, 255);
      rgba[off + 2] = (bg - 5).clamp(0, 255);
      rgba[off + 3] = 255;
    }
  }
  return EduRasterImage(width: w, height: h, rgba: rgba);
}

void main() {
  group('EduRasterImage & EduNormalizedRect', () {
    test('validates RGBA dimensions and computes deterministic SHA-256 digests', () {
      final a = EduRasterImage.filled(width: 16, height: 12, r: 240, g: 240, b: 240);
      final b = EduRasterImage.filled(width: 16, height: 12, r: 240, g: 240, b: 240);
      expect(a.sha256Hex(), b.sha256Hex());
      expect(a.sha256Hex(), hasLength(64));

      _fillRect(b, 4, 4, 6, 6, r: 20, g: 20, b: 20);
      expect(a.sha256Hex(), isNot(b.sha256Hex()));

      expect(
        () => EduRasterImage(width: 4, height: 4, rgba: Uint8List(10)),
        throwsArgumentError,
      );
      expect(
        () => EduRasterImage.filled(width: 0, height: 10),
        throwsArgumentError,
      );
    });

    test('clamps, repairs inverted edges, computes IoU, and round-trips JSON', () {
      final repaired = EduNormalizedRect.fromLTRB(0.8, 0.9, 0.2, 0.3);
      expect(repaired.left, closeTo(0.2, 1e-6));
      expect(repaired.top, closeTo(0.3, 1e-6));
      expect(repaired.width, closeTo(0.6, 1e-6));
      expect(repaired.height, closeTo(0.6, 1e-6));

      final other = EduNormalizedRect.fromLTRB(0.5, 0.3, 0.8, 0.9);
      expect(repaired.intersects(other), isTrue);
      expect(repaired.iou(other), closeTo(0.5, 1e-6));

      final parsed = EduNormalizedRect.tryFromJson(repaired.toJson());
      expect(parsed, repaired);
    });
  });

  group('ink-box detection & margin trimming', () {
    test('trims white margins tightly with configurable padding and normalized rect', () {
      final img = EduRasterImage.filled(width: 200, height: 160, r: 250, g: 250, b: 250);
      // Draw simulated text lines inside [50..140) x [40..100).
      _fillRect(img, 50, 40, 140, 46, r: 25, g: 25, b: 25);
      _fillRect(img, 50, 62, 130, 68, r: 30, g: 30, b: 30);
      _fillRect(img, 50, 94, 115, 100, r: 20, g: 20, b: 20);

      final bounds = detectInkBounds(img);
      expect(bounds.hasInk, isTrue);
      expect(bounds.pixelLeft, 50);
      expect(bounds.pixelTop, 40);
      expect(bounds.pixelRight, 140);
      expect(bounds.pixelBottom, 100);

      final trimmed = trimQuestionMargins(img, padRatio: 0.05, minPadPixels: 5);
      expect(trimmed.trimmed, isTrue);
      // padX = max(5, round(90*0.05)=5) = 5 -> [45..145) = 100px
      // padY = max(5, round(60*0.05)=3) = 5 -> [35..105) = 70px
      expect(trimmed.image.width, 100);
      expect(trimmed.image.height, 70);
      expect(trimmed.normalizedRect.left, closeTo(45 / 200, 1e-6));
      expect(trimmed.normalizedRect.top, closeTo(35 / 160, 1e-6));
      expect(trimmed.normalizedRect.width, closeTo(100 / 200, 1e-6));
      expect(trimmed.normalizedRect.height, closeTo(70 / 160, 1e-6));
    });

    test('ignores uneven gray paper shadow and thin black scan borders', () {
      final img = _gradientPaper(200, 160, leftBg: 145, rightBg: 240);
      // Thin 2px black scanner border around perimeter.
      _fillRect(img, 0, 0, 200, 2, r: 10, g: 10, b: 10);
      _fillRect(img, 0, 158, 200, 160, r: 10, g: 10, b: 10);
      _fillRect(img, 0, 0, 2, 160, r: 10, g: 10, b: 10);
      _fillRect(img, 198, 0, 200, 160, r: 10, g: 10, b: 10);

      // Actual question ink placed across both shadowed left and bright right halves.
      _fillRect(img, 36, 48, 160, 56, r: 28, g: 28, b: 28);
      _fillRect(img, 36, 78, 150, 86, r: 32, g: 32, b: 32);

      final bounds = detectInkBounds(img, borderIgnoreRatio: 0.02);
      expect(bounds.hasInk, isTrue);
      expect(bounds.pixelLeft, inInclusiveRange(34, 38));
      expect(bounds.pixelTop, inInclusiveRange(46, 50));
      expect(bounds.pixelRight, inInclusiveRange(158, 162));
      expect(bounds.pixelBottom, inInclusiveRange(84, 88));
    });

    test('returns hasInk=false and trimmed=false on blank white or uniform gray paper', () {
      final blankWhite = EduRasterImage.filled(width: 120, height: 100, r: 252, g: 252, b: 252);
      final blankGray = _gradientPaper(120, 100, leftBg: 165, rightBg: 185);

      for (final page in [blankWhite, blankGray]) {
        final trim = trimQuestionMargins(page);
        expect(trim.inkBounds.hasInk, isFalse);
        expect(trim.trimmed, isFalse);
        expect(trim.normalizedRect, EduNormalizedRect.full);
        expect(trim.image.width, page.width);
      }
    });
  });

  group('gray-paper background whitening', () {
    test('lifts shadowed gray paper to crisp white while keeping dark ink, faint pencil, and red notes readable', () {
      final photo = _gradientPaper(180, 120, leftBg: 150, rightBg: 235);
      // Dark printed ink inside the shadowed left half.
      _fillRect(photo, 24, 30, 60, 42, r: 30, g: 30, b: 30);
      // Faint pencil stroke inside the mid-gray region (local bg ~190).
      _fillRect(photo, 80, 50, 115, 58, r: 118, g: 118, b: 118);
      // Red teacher mark on the right half.
      _fillRect(photo, 130, 70, 155, 82, r: 205, g: 45, b: 45);

      final whitened = whitenPaperBackground(photo);
      // Both left shadowed paper and right bright paper are pulled to crisp printable white.
      expect(whitened.lumaAt(8, 10), greaterThanOrEqualTo(246));
      expect(whitened.lumaAt(170, 10), greaterThanOrEqualTo(248));
      // Dark printed ink stays crisp & dark.
      expect(whitened.lumaAt(40, 36), lessThan(80));
      // Faint pencil diagram is preserved (clearly darker than paper, not blown out to white).
      expect(whitened.lumaAt(95, 54), lessThan(215));
      expect(whitened.lumaAt(95, 54), greaterThan(80));
      // Colored red annotation preserves strong red contrast.
      final redOff = (76 * whitened.width + 142) * 4;
      expect(whitened.rgba[redOff] - whitened.rgba[redOff + 1], greaterThan(110));

      // Monochrome mode produces neutral grayscale while preserving crisp ink/paper contrast.
      final mono = whitenPaperBackground(photo, monochrome: true);
      final monoOff = (76 * mono.width + 142) * 4;
      expect(mono.rgba[monoOff], mono.rgba[monoOff + 1]);
      expect(mono.rgba[monoOff + 1], mono.rgba[monoOff + 2]);
      expect(mono.lumaAt(8, 10), greaterThanOrEqualTo(246));
      expect(mono.lumaAt(40, 36), lessThan(80));
    });
  });

  group('4-corner projective perspective deskew', () {
    test('solves exact 3x3 homography and rectifies perspective-warped exam landmarks', () {
      // Define a tilted perspective trapezoid inside a 220x180 photo.
      const quad = EduPaperQuad(
        topLeft: EduPoint2D(40, 20),
        topRight: EduPoint2D(170, 30),
        bottomRight: EduPoint2D(200, 150),
        bottomLeft: EduPoint2D(15, 145),
      );
      expect(quad.isValid, isTrue);

      const targetW = 140;
      const targetH = 120;
      final dstRect = <EduPoint2D>[
        const EduPoint2D(0, 0),
        const EduPoint2D(targetW - 1, 0),
        const EduPoint2D(targetW - 1, targetH - 1),
        const EduPoint2D(0, targetH - 1),
      ];

      // Verify exact corner mapping both forward and inverse.
      final fwd = solveHomography3x3(quad.corners, dstRect);
      final inv = solveHomography3x3(dstRect, quad.corners);
      expect(fwd, isNotNull);
      expect(inv, isNotNull);
      for (var i = 0; i < 4; i++) {
        expect(fwd!.transform(quad.corners[i])!.distanceTo(dstRect[i]), lessThan(1e-6));
        expect(inv!.transform(dstRect[i])!.distanceTo(quad.corners[i]), lessThan(1e-6));
      }

      // Render a synthetic perspective-projected photo containing a clean paper sheet
      // with a dark landmark square centered at normalized (0.5, 0.5) in rectified space.
      final photo = EduRasterImage.filled(width: 220, height: 180, r: 40, g: 40, b: 40);
      for (var py = 0; py < photo.height; py++) {
        for (var px = 0; px < photo.width; px++) {
          final mapped = fwd!.transform(EduPoint2D(px.toDouble(), py.toDouble()));
          if (mapped == null) continue;
          if (mapped.x >= -0.5 && mapped.x <= targetW - 0.5 && mapped.y >= -0.5 && mapped.y <= targetH - 0.5) {
            final inCenterBox =
                (mapped.x - targetW * 0.5).abs() <= 12 && (mapped.y - targetH * 0.5).abs() <= 12;
            final v = inCenterBox ? 20 : 245;
            final off = (py * photo.width + px) * 4;
            photo.rgba[off] = v;
            photo.rgba[off + 1] = v;
            photo.rgba[off + 2] = v;
          }
        }
      }

      // Explicit output dimensions test.
      final rectified = deskewPaperQuad(photo, quad, outputWidth: targetW, outputHeight: targetH);
      expect(rectified, isNotNull);
      expect(rectified!.outputWidth, targetW);
      expect(rectified.outputHeight, targetH);
      // Rectified paper corners are white, center landmark lands back at exact center!
      expect(rectified.image.lumaAt(8, 8), greaterThan(230));
      expect(rectified.image.lumaAt(targetW - 9, targetH - 9), greaterThan(230));
      expect(rectified.image.lumaAt(targetW ~/ 2, targetH ~/ 2), lessThan(40));

      // Auto-estimated output dimensions test.
      final autoRect = deskewPaperQuad(photo, quad);
      expect(autoRect, isNotNull);
      // Bottom edge is ~185px wide, left edge is ~127px tall -> aspect > 1.3.
      expect(autoRect!.outputWidth, greaterThan(autoRect.outputHeight));
      expect(autoRect.image.lumaAt(autoRect.outputWidth ~/ 2, autoRect.outputHeight ~/ 2), lessThan(45));
    });

    test('cleanly rejects collinear, duplicate, concave, bowtie, and non-finite quads', () {
      final img = EduRasterImage.filled(width: 100, height: 100);
      const invalidQuads = <EduPaperQuad>[
        // Collinear top 3 points
        EduPaperQuad(
          topLeft: EduPoint2D(10, 10),
          topRight: EduPoint2D(50, 10),
          bottomRight: EduPoint2D(90, 10),
          bottomLeft: EduPoint2D(10, 90),
        ),
        // Duplicate vertices
        EduPaperQuad(
          topLeft: EduPoint2D(10, 10),
          topRight: EduPoint2D(10, 10),
          bottomRight: EduPoint2D(90, 90),
          bottomLeft: EduPoint2D(10, 90),
        ),
        // Concave dart quad
        EduPaperQuad(
          topLeft: EduPoint2D(10, 10),
          topRight: EduPoint2D(90, 10),
          bottomRight: EduPoint2D(30, 30),
          bottomLeft: EduPoint2D(10, 90),
        ),
        // Self-intersecting bowtie quad
        EduPaperQuad(
          topLeft: EduPoint2D(10, 10),
          topRight: EduPoint2D(90, 90),
          bottomRight: EduPoint2D(90, 10),
          bottomLeft: EduPoint2D(10, 90),
        ),
        // Non-finite coordinate
        EduPaperQuad(
          topLeft: EduPoint2D(double.nan, 10),
          topRight: EduPoint2D(90, 10),
          bottomRight: EduPoint2D(90, 90),
          bottomLeft: EduPoint2D(10, 90),
        ),
      ];

      for (final quad in invalidQuads) {
        expect(quad.isValid, isFalse);
        expect(deskewPaperQuad(img, quad), isNull);
        expect(
          solveHomography3x3(quad.corners, const [
            EduPoint2D(0, 0),
            EduPoint2D(50, 0),
            EduPoint2D(50, 50),
            EduPoint2D(0, 50),
          ]),
          isNull,
        );
      }
    });
  });

  group('answer-preserving visual question clips & binding', () {
    test('a large source mask does not turn deskewed gray paper into ink', () {
      final page = EduRasterImage.filled(width: 41, height: 41, r: 160, g: 160, b: 160);
      final answer = EduNormalizedRect.fromLTRB(0.25, 0.25, 0.75, 0.75);
      EduProcessedQuestionClipResult process() => processQuestionVisualClip(
        pageImage: page,
        questionId: 'q1',
        pageNumber: 1,
        deskewQuad: const EduPaperQuad(
          topLeft: EduPoint2D(0, 0),
          topRight: EduPoint2D(40, 0),
          bottomRight: EduPoint2D(40, 40),
          bottomLeft: EduPoint2D(0, 40),
        ),
        excludedAnswerRects: [answer],
        whiten: false,
      );

      final blank = process();
      expect(blank.deskewApplied, isTrue);
      expect(blank.inkBounds!.hasInk, isFalse);
      expect(blank.trimmed, isFalse);
      for (final value in [0, 255]) {
        _fillRect(page, 10, 10, 31, 31, r: value, g: value, b: value);
        expect(process().image.rgba, blank.image.rgba);
      }
    });

    test('scrubs source pixels before deskew without masking unrelated rectified ink', () {
      final page = EduRasterImage.filled(width: 200, height: 200);
      _fillRect(page, 60, 60, 70, 70, r: 0, g: 0, b: 0);
      final answer = EduNormalizedRect.fromLTRB(0.30, 0.30, 0.35, 0.35);
      EduProcessedQuestionClipResult process({required bool whiten, required bool trim}) =>
          processQuestionVisualClip(
            pageImage: page,
            questionId: 'q1',
            pageNumber: 1,
            deskewQuad: const EduPaperQuad(
              topLeft: EduPoint2D(50, 50),
              topRight: EduPoint2D(150, 50),
              bottomRight: EduPoint2D(150, 150),
              bottomLeft: EduPoint2D(50, 150),
            ),
            excludedAnswerRects: [answer],
            whiten: whiten,
            trimMargins: trim,
          );

      for (final whiten in [false, true]) {
        final result = process(whiten: whiten, trim: false);
        expect(result.deskewApplied, isTrue);
        expect(result.image.lumaAt(15, 15), 255);
        expect(result.image.rgba.every((v) => v == 255), isTrue);
        expect(result.clip.excludedAnswerRects, [answer]);
        expect(page.lumaAt(65, 65), 0);
      }

      // The same normalized box on the rectified image now contains question ink.
      _fillRect(page, 81, 81, 85, 85, r: 0, g: 0, b: 0);
      final stem = process(whiten: true, trim: true);
      expect(stem.trimmed, isTrue);
      expect(stem.inkBounds!.pixelLeft, inInclusiveRange(30, 31));
      expect(stem.image.toGrayscaleLuma(), contains(0));
    });

    test('scrubs excluded answer boxes, whitens & trims, round-trips JSON, and preserves maskedAnswer without leaking', () {
      // Synthetic gray scanned page: question ink at top [30..150, 20..50],
      // inline answer box at bottom [30..150, 110..140] which MUST be scrubbed!
      final page = _gradientPaper(180, 160, leftBg: 160, rightBg: 230);
      _fillRect(page, 30, 20, 150, 50, r: 25, g: 25, b: 25); // Question stem ink
      _fillRect(page, 30, 110, 150, 140, r: 20, g: 20, b: 20); // Inline answer ink

      final answerBox = EduNormalizedRect.fromPixelBounds(
        left: 25,
        top: 105,
        right: 155,
        bottom: 145,
        imageWidth: 180,
        imageHeight: 160,
      );

      final processed = processQuestionVisualClip(
        pageImage: page,
        questionId: 'q_calc_1',
        pageNumber: 2,
        whiten: true,
        trimMargins: true,
        padRatio: 0.05,
        minPadPixels: 4,
        excludedAnswerRects: [answerBox],
        pageLabel: '第 2 页',
      );

      expect(processed.trimmed, isTrue);
      expect(processed.clip.whitened, isTrue);
      expect(processed.clip.answerRegionExcluded, isTrue);
      expect(processed.clip.cropAssetSha256, processed.image.sha256Hex());
      // Because the bottom answer block was scrubbed before trimming, the trimmed
      // crop ends right below the top question stem (height << 100px)!
      expect(processed.image.height, lessThan(60));
      expect(processed.clip.cropRect.bottom, lessThan(0.5));
      expect(processed.clip.cropRect.intersects(answerBox), isFalse);

      // Verify unwhitened mode also scrubs answer boxes without gray-halo trim drift.
      final rawProcessed = processQuestionVisualClip(
        pageImage: page,
        questionId: 'q_calc_1',
        pageNumber: 2,
        whiten: false,
        trimMargins: true,
        padRatio: 0.05,
        minPadPixels: 4,
        excludedAnswerRects: [answerBox],
      );
      expect(rawProcessed.trimmed, isTrue);
      expect(rawProcessed.image.height, lessThan(60));
      expect(rawProcessed.clip.cropRect.intersects(answerBox), isFalse);

      // JSON round-trip of clip metadata.
      final roundTrip = EduVisualQuestionClip.tryFromJsonString(processed.clip.toJsonString());
      expect(roundTrip, processed.clip);
      expect(EduVisualQuestionClip.tryFromJson({'questionId': 'q', 'pageNumber': 0}), isNull);

      // Bind visual clip alongside EduParsedQuestion preserving maskedAnswer & maskedExplanation!
      const questions = [
        EduParsedQuestion(
          id: 'q_calc_1',
          numberLabel: '1',
          stem: '如图，求阴影部分面积。',
          maskedAnswer: '3/8',
          maskedExplanation: '秘密积分详解：利用对称性化简得 3/8。',
          sourceFile: '高数2025扫描卷.pdf',
          pageLabel: '第 2 页',
          topic: '定积分几何应用',
          difficulty: 2,
          answerStatus: EduAnswerStatus.verified,
          missingFigure: true,
          points: 15,
        ),
        EduParsedQuestion(
          id: 'q_calc_2',
          numberLabel: '2',
          stem: '计算极限 lim(x->0) sin(x)/x。',
          maskedAnswer: '1',
          sourceFile: '高数2025扫描卷.pdf',
          pageLabel: '第 2 页',
          topic: '极限',
          difficulty: 1,
          answerStatus: EduAnswerStatus.verified,
          points: 10,
        ),
      ];

      final bindings = bindVisualClipsToQuestions(questions: questions, clips: [processed.clip]);
      expect(bindings, hasLength(2));
      expect(bindings[0].hasVisualClip, isTrue);
      expect(bindings[0].preservesVerifiedAnswer, isTrue);
      expect(bindings[0].isAnswerSafeForStudent, isTrue);
      expect(bindings[0].question.maskedAnswer, '3/8');
      expect(bindings[0].question.maskedExplanation, contains('秘密积分详解'));
      expect(bindings[1].hasVisualClip, isFalse);

      // Student-safe JSON NEVER leaks maskedAnswer or maskedExplanation.
      final studentPayload = jsonEncode(bindings[0].toStudentSafeJson());
      expect(studentPayload, contains('q_calc_1'));
      expect(studentPayload, contains(processed.clip.cropAssetSha256!));
      expect(studentPayload, isNot(contains('3/8')));
      expect(studentPayload, isNot(contains('秘密积分详解')));

      // End-to-end deskew + whiten + trim preserves quad metadata and rejects tiny/invalid inputs cleanly.
      const validQuad = EduPaperQuad(
        topLeft: EduPoint2D(10, 8),
        topRight: EduPoint2D(170, 12),
        bottomRight: EduPoint2D(174, 152),
        bottomLeft: EduPoint2D(6, 148),
      );
      final deskewedClip = processQuestionVisualClip(
        pageImage: page,
        questionId: 'q_calc_1',
        pageNumber: 2,
        deskewQuad: validQuad,
        excludedAnswerRects: [answerBox],
      );
      expect(deskewedClip.deskewApplied, isTrue);
      expect(deskewedClip.clip.sourceDeskewQuad, validQuad);
      expect(EduVisualQuestionClip.tryFromJsonString(deskewedClip.clip.toJsonString()), deskewedClip.clip);

      // Tiny 4x4 raster handles detection/whitening safely without crashing, and invalid pageNumber throws.
      final tiny = EduRasterImage.filled(width: 4, height: 4, r: 240, g: 240, b: 240);
      expect(detectInkBounds(tiny).hasInk, isFalse);
      expect(whitenPaperBackground(tiny).width, 4);
      expect(
        () => EduVisualQuestionClip(questionId: 'q', pageNumber: 0, cropRect: EduNormalizedRect.full),
        throwsArgumentError,
      );
    });
  });
}
