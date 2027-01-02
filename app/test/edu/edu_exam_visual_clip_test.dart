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
      expect(a.pixelCount, 192);

      // Dimension-swapped images with identical RGBA bytes must not collide.
      final rect4x3 = EduRasterImage.filled(width: 4, height: 3, r: 200, g: 200, b: 200);
      final rect3x4 = EduRasterImage.filled(width: 3, height: 4, r: 200, g: 200, b: 200);
      expect(rect4x3.sha256Hex(), isNot(rect3x4.sha256Hex()));

      // fromGrayscale expands luminance bytes into opaque RGBA channels.
      final gray = EduRasterImage.fromGrayscale(
        width: 2,
        height: 2,
        luma: Uint8List.fromList([10, 80, 160, 240]),
      );
      expect(gray.lumaAt(0, 0), 10);
      expect(gray.lumaAt(1, 1), 240);
      expect(gray.rgba[3], 255);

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
      // 64-bit integer overflow (1<<32)*(1<<32) == 0 must not bypass kEduVisualClipMaxPixels.
      expect(
        () => EduRasterImage(width: 1 << 32, height: 1 << 32, rgba: Uint8List(0)),
        throwsArgumentError,
      );
      expect(
        () => EduRasterImage.filled(width: 1 << 32, height: 1 << 32),
        throwsArgumentError,
      );
      expect(
        () => EduRasterImage.filled(width: (1 << 60) + 1000, height: 16),
        throwsArgumentError,
      );
      expect(
        () => EduRasterImage.fromGrayscale(width: 1 << 32, height: 1 << 32, luma: Uint8List(0)),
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

      // Empty normalized rect must map to an empty pixel rect.
      final empty = EduNormalizedRect(left: 0.5, top: 0.5, width: 0, height: 0);
      expect(empty.toPixelRect(100, 100), (left: 0, top: 0, width: 0, height: 0));

      // Equality and hashCode stay consistent across 1e-6 rounding boundaries.
      const pA = EduPoint2D(0.0000004999, 0.0);
      const pB = EduPoint2D(0.0000005001, 0.0);
      expect(pA == pB, isFalse);
      expect(const EduPoint2D(-0.0, 1.0) == const EduPoint2D(0.0, 1.0), isTrue);
      expect(const EduPoint2D(-0.0, 1.0).hashCode, const EduPoint2D(0.0, 1.0).hashCode);

      final rA = EduNormalizedRect(left: 0.0000004, top: 0, width: 0.5, height: 0.5);
      final rB = EduNormalizedRect(left: 0.0000006, top: 0, width: 0.5, height: 0.5);
      expect(rA == rB, isFalse);
      final rC = EduNormalizedRect(left: 0.00000049, top: 0, width: 0.5, height: 0.5);
      expect(rA == rC, isTrue);
      expect(rA.hashCode, rC.hashCode);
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
      // Steep gradient with large border ignore verifies ROI-aligned background grid.
      final steepBlank = _gradientPaper(200, 100, leftBg: 70, rightBg: 250);

      for (final page in [blankWhite, blankGray]) {
        final trim = trimQuestionMargins(page);
        expect(trim.inkBounds.hasInk, isFalse);
        expect(trim.trimmed, isFalse);
        expect(trim.normalizedRect, EduNormalizedRect.full);
        expect(trim.image.width, page.width);
      }
      expect(detectInkBounds(steepBlank, borderIgnoreRatio: 0.2).hasInk, isFalse);
    });

    test('ignores faint bleed-through stain in flat Otsu valley and bounds only dark ink', () {
      // 98% clean paper (240), 1% faint stain (200, delta=40), 1% dark ink (40, delta=200).
      final page = EduRasterImage.filled(width: 100, height: 100, r: 240, g: 240, b: 240);
      _fillRect(page, 10, 10, 20, 20, r: 200, g: 200, b: 200); // 100px faint stain
      _fillRect(page, 60, 50, 70, 60, r: 40, g: 40, b: 40); // 100px dark ink

      final bounds = detectInkBounds(
        page,
        minRowInkFraction: double.nan,
        minColInkFraction: double.infinity,
      );
      expect(bounds.hasInk, isTrue);
      expect(bounds.pixelLeft, 60);
      expect(bounds.pixelTop, 50);
      expect(bounds.pixelRight, 70);
      expect(bounds.pixelBottom, 60);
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
    test('solves exact 3x3 homography and rectifies perspective-warped asymmetric landmarks', () {
      // Independently synthesize a perspective photo via 3D pinhole camera ray-plane
      // projection (zero reliance on solveHomography3x3 for ground-truth rendering).
      const focal = 260.0;
      const cx = 110.0;
      const cy = 90.0;
      const p0 = (-0.48, -0.42, 2.45);
      const uVec = (0.95, 0.06, -0.15);
      const vVec = (-0.08, 0.78, -0.45);

      EduPoint2D projectSheet(double u, double v) {
        final x = p0.$1 + u * uVec.$1 + v * vVec.$1;
        final y = p0.$2 + u * uVec.$2 + v * vVec.$2;
        final z = p0.$3 + u * uVec.$3 + v * vVec.$3;
        return EduPoint2D(cx + focal * x / z, cy + focal * y / z);
      }

      // Plane normal N = U x V and 2x2 Gram matrix for exact ray-plane inversion.
      final nx = uVec.$2 * vVec.$3 - uVec.$3 * vVec.$2;
      final ny = uVec.$3 * vVec.$1 - uVec.$1 * vVec.$3;
      final nz = uVec.$1 * vVec.$2 - uVec.$2 * vVec.$1;
      final p0DotN = p0.$1 * nx + p0.$2 * ny + p0.$3 * nz;
      final uu = uVec.$1 * uVec.$1 + uVec.$2 * uVec.$2 + uVec.$3 * uVec.$3;
      final uv = uVec.$1 * vVec.$1 + uVec.$2 * vVec.$2 + uVec.$3 * vVec.$3;
      final vv = vVec.$1 * vVec.$1 + vVec.$2 * vVec.$2 + vVec.$3 * vVec.$3;
      final gramDet = uu * vv - uv * uv;

      final quad = EduPaperQuad(
        topLeft: projectSheet(0.0, 0.0),
        topRight: projectSheet(1.0, 0.0),
        bottomRight: projectSheet(1.0, 1.0),
        bottomLeft: projectSheet(0.0, 1.0),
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

      // Render 4 distinct color-coded asymmetric quadrant landmarks + off-center stem mark
      // so any horizontal flip, vertical flip, 90/180/270-degree rotation, or transpose fails!
      final photo = EduRasterImage.filled(width: 220, height: 180, r: 40, g: 40, b: 40);
      for (var py = 0; py < photo.height; py++) {
        for (var px = 0; px < photo.width; px++) {
          final dx = (px - cx) / focal;
          final dy = (py - cy) / focal;
          final denom = dx * nx + dy * ny + nz;
          if (denom.abs() < 1e-9) continue;
          final t = p0DotN / denom;
          if (t <= 0) continue;
          final hx = t * dx - p0.$1;
          final hy = t * dy - p0.$2;
          final hz = t - p0.$3;
          final r0 = hx * uVec.$1 + hy * uVec.$2 + hz * uVec.$3;
          final r1 = hx * vVec.$1 + hy * vVec.$2 + hz * vVec.$3;
          final u = (vv * r0 - uv * r1) / gramDet;
          final v = (-uv * r0 + uu * r1) / gramDet;
          if (u < -0.005 || u > 1.005 || v < -0.005 || v > 1.005) continue;

          var r = 245, g = 245, b = 245;
          if (u >= 0.12 && u <= 0.24 && v >= 0.12 && v <= 0.24) {
            r = 225;
            g = 25;
            b = 25; // Top-left RED
          } else if (u >= 0.76 && u <= 0.88 && v >= 0.12 && v <= 0.24) {
            r = 25;
            g = 215;
            b = 25; // Top-right GREEN
          } else if (u >= 0.76 && u <= 0.88 && v >= 0.76 && v <= 0.88) {
            r = 25;
            g = 40;
            b = 225; // Bottom-right BLUE
          } else if (u >= 0.12 && u <= 0.24 && v >= 0.76 && v <= 0.88) {
            r = 20;
            g = 20;
            b = 20; // Bottom-left BLACK
          } else if (u >= 0.28 && u <= 0.42 && v >= 0.28 && v <= 0.42) {
            r = 18;
            g = 18;
            b = 18; // Off-center asymmetric landmark (mirror at 0.65, 0.65 is white)
          }

          final off = (py * photo.width + px) * 4;
          photo.rgba[off] = r;
          photo.rgba[off + 1] = g;
          photo.rgba[off + 2] = b;
        }
      }

      (int, int, int) rgbAt(EduRasterImage img, double u, double v) {
        final x = (u * (img.width - 1)).round();
        final y = (v * (img.height - 1)).round();
        final off = (y * img.width + x) * 4;
        return (img.rgba[off], img.rgba[off + 1], img.rgba[off + 2]);
      }

      final rectified = deskewPaperQuad(photo, quad, outputWidth: targetW, outputHeight: targetH);
      expect(rectified, isNotNull);
      expect(rectified!.outputWidth, targetW);
      expect(rectified.outputHeight, targetH);

      final tl = rgbAt(rectified.image, 0.18, 0.18);
      final tr = rgbAt(rectified.image, 0.82, 0.18);
      final br = rgbAt(rectified.image, 0.82, 0.82);
      final bl = rgbAt(rectified.image, 0.18, 0.82);
      // Verify exact corner colors (fails on H-flip, V-flip, 180-deg rotation, or transpose).
      expect(tl.$1, greaterThan(180));
      expect(tl.$2, lessThan(60));
      expect(tl.$3, lessThan(60));
      expect(tr.$2, greaterThan(170));
      expect(tr.$1, lessThan(60));
      expect(tr.$3, lessThan(60));
      expect(br.$3, greaterThan(180));
      expect(br.$1, lessThan(60));
      expect(br.$2, lessThan(70));
      expect(bl.$1, lessThan(50));
      expect(bl.$2, lessThan(50));
      expect(bl.$3, lessThan(50));
      // Asymmetric off-center mark lands at (0.35, 0.35), while its 180-deg mirror is blank paper.
      expect(rectified.image.lumaAt((0.35 * (targetW - 1)).round(), (0.35 * (targetH - 1)).round()), lessThan(45));
      expect(rectified.image.lumaAt((0.65 * (targetW - 1)).round(), (0.65 * (targetH - 1)).round()), greaterThan(230));

      // Auto-estimated output dimensions also preserve asymmetric landmark orientation.
      final autoRect = deskewPaperQuad(photo, quad);
      expect(autoRect, isNotNull);
      final autoTl = rgbAt(autoRect!.image, 0.18, 0.18);
      expect(autoTl.$1, greaterThan(180));
      expect(autoTl.$2, lessThan(60));
      expect(autoRect.image.lumaAt((0.35 * (autoRect.outputWidth - 1)).round(), (0.35 * (autoRect.outputHeight - 1)).round()), lessThan(45));
      expect(autoRect.image.lumaAt((0.65 * (autoRect.outputWidth - 1)).round(), (0.65 * (autoRect.outputHeight - 1)).round()), greaterThan(230));
    });

    test('solves homographies with vanishing line through origin via Hartley normalization', () {
      // Exact vanishing line y = 0 passes through (0, 0), making unnormalized h22 == 0 singular.
      const src = [
        EduPoint2D(75, 50),
        EduPoint2D(125, 50),
        EduPoint2D(175, 150),
        EduPoint2D(25, 150),
      ];
      const dst = [
        EduPoint2D(0, 0),
        EduPoint2D(100, 0),
        EduPoint2D(100, 100),
        EduPoint2D(0, 100),
      ];
      final h = solveHomography3x3(src, dst);
      expect(h, isNotNull);
      for (var i = 0; i < 4; i++) {
        expect(h!.transform(src[i])!.distanceTo(dst[i]), lessThan(1e-6));
      }
      // Midpoint of top edge (100, 50) must project cleanly to (50, 0).
      expect(h!.transform(const EduPoint2D(100, 50))!.distanceTo(const EduPoint2D(50, 0)), lessThan(1e-6));

      // Overflowing deskew output dimensions must fail closed with null.
      final tiny = EduRasterImage.filled(width: 20, height: 20);
      const validQuad = EduPaperQuad(
        topLeft: EduPoint2D(2, 2),
        topRight: EduPoint2D(18, 2),
        bottomRight: EduPoint2D(18, 18),
        bottomLeft: EduPoint2D(2, 18),
      );
      expect(
        deskewPaperQuad(
          tiny,
          validQuad,
          outputWidth: 1 << 32,
          outputHeight: 1 << 32,
          maxOutputDimension: 1 << 32,
        ),
        isNull,
      );
    });

    test('cleanly rejects collinear, duplicate, concave, bowtie, CCW, and non-finite quads', () {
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

      // Counter-clockwise quad must be rejected by EduPaperQuad.isValid and deskewPaperQuad
      // so rectified exam pages are never silently mirror-flipped.
      const ccwQuad = EduPaperQuad(
        topLeft: EduPoint2D(10, 10),
        topRight: EduPoint2D(10, 90),
        bottomRight: EduPoint2D(90, 90),
        bottomLeft: EduPoint2D(90, 10),
      );
      expect(ccwQuad.signedArea, lessThan(0));
      expect(ccwQuad.isValid, isFalse);
      expect(deskewPaperQuad(img, ccwQuad), isNull);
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

      // End-to-end tilted-quad deskew + whiten + trim must erase inline answer pixels
      // before perspective warping so the trimmed crop excludes the bottom answer band.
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
      expect(deskewedClip.trimmed, isTrue);
      expect(deskewedClip.clip.sourceDeskewQuad, validQuad);
      expect(deskewedClip.image.height, lessThan(60));
      expect(deskewedClip.clip.cropRect.bottom, lessThan(0.5));
      expect(EduVisualQuestionClip.tryFromJsonString(deskewedClip.clip.toJsonString()), deskewedClip.clip);

      // Untrimmed tilted-quad output must have clean white paper across the entire bottom
      // answer region while preserving dark question stem ink in the top half.
      final untrimmedDeskew = processQuestionVisualClip(
        pageImage: page,
        questionId: 'q_calc_1',
        pageNumber: 2,
        deskewQuad: validQuad,
        excludedAnswerRects: [answerBox],
        trimMargins: false,
      );
      expect(untrimmedDeskew.deskewApplied, isTrue);
      final bottomStartY = (untrimmedDeskew.image.height * 0.65).round();
      for (var y = bottomStartY; y < untrimmedDeskew.image.height - 2; y++) {
        for (var x = 10; x < untrimmedDeskew.image.width - 10; x++) {
          expect(untrimmedDeskew.image.lumaAt(x, y), greaterThanOrEqualTo(240));
        }
      }
      expect(untrimmedDeskew.image.lumaAt(untrimmedDeskew.image.width ~/ 2, 24), lessThan(80));

      // Tiny 4x4 raster handles detection/whitening safely without crashing, and invalid pageNumber throws.
      final tiny = EduRasterImage.filled(width: 4, height: 4, r: 240, g: 240, b: 240);
      expect(detectInkBounds(tiny).hasInk, isFalse);
      expect(whitenPaperBackground(tiny).width, 4);
      expect(
        () => EduVisualQuestionClip(questionId: 'q', pageNumber: 0, cropRect: EduNormalizedRect.full),
        throwsArgumentError,
      );
    });

    test('fails closed on answerRegionExcluded in constructor, tryFromJson, and toStudentSafeJson', () {
      // Constructor defaults answerRegionExcluded to false (fail-closed).
      final defaultClip = EduVisualQuestionClip(
        questionId: 'q1',
        pageNumber: 1,
        cropRect: EduNormalizedRect.full,
      );
      expect(defaultClip.answerRegionExcluded, isFalse);

      // Missing, null, string "false", or integer 0 must deserialize as false.
      final basePayload = <String, Object?>{
        'v': eduVisualClipSchemaVersion,
        'questionId': 'q1',
        'pageNumber': 1,
        'cropRect': EduNormalizedRect.full.toJson(),
      };
      expect(EduVisualQuestionClip.tryFromJson(basePayload)!.answerRegionExcluded, isFalse);
      for (final unsafeVal in [null, false, 'false', 'true', 0, 1]) {
        final parsed = EduVisualQuestionClip.tryFromJson({
          ...basePayload,
          'answerRegionExcluded': unsafeVal,
        });
        expect(parsed, isNotNull);
        expect(parsed!.answerRegionExcluded, isFalse);
      }
      final safeParsed = EduVisualQuestionClip.tryFromJson({
        ...basePayload,
        'answerRegionExcluded': true,
      });
      expect(safeParsed!.answerRegionExcluded, isTrue);

      // Rejects incompatible schema versions, path-traversal SHA-256, and malformed quads.
      expect(EduVisualQuestionClip.tryFromJson({...basePayload, 'v': 2}), isNull);
      expect(EduVisualQuestionClip.tryFromJson({...basePayload, 'v': '1'}), isNull);
      expect(
        EduVisualQuestionClip.tryFromJson({
          ...basePayload,
          'cropAssetSha256': '../../etc/passwd',
        }),
        isNull,
      );
      expect(
        EduVisualQuestionClip.tryFromJson({
          ...basePayload,
          'sourceDeskewQuad': {'topLeft': {'x': 0, 'y': 0}},
        }),
        isNull,
      );
      expect(
        () => EduVisualQuestionClip(
          questionId: 'q1',
          pageNumber: 1,
          cropRect: EduNormalizedRect(left: 0, top: 0, width: 0, height: 0),
        ),
        throwsArgumentError,
      );

      // toStudentSafeJson MUST omit 'visualClip' whenever clip.answerRegionExcluded == false.
      const q = EduParsedQuestion(
        id: 'q1',
        numberLabel: '1',
        stem: '求 f(x) 的导数。',
        maskedAnswer: '2x',
        sourceFile: 'exam.pdf',
        pageLabel: '第 1 页',
        topic: '导数',
        difficulty: 1,
        answerStatus: EduAnswerStatus.verified,
      );
      final unsafeBinding = EduVisualQuestionBinding(question: q, clip: defaultClip);
      expect(unsafeBinding.isAnswerSafeForStudent, isFalse);
      expect(unsafeBinding.toStudentSafeJson().containsKey('visualClip'), isFalse);

      final safeBinding = EduVisualQuestionBinding(question: q, clip: safeParsed);
      expect(safeBinding.isAnswerSafeForStudent, isTrue);
      expect(safeBinding.toStudentSafeJson().containsKey('visualClip'), isTrue);

      // Pipeline with empty excludedAnswerRects stays fail-closed unless caller explicitly attests.
      final blank = EduRasterImage.filled(width: 40, height: 40, r: 240, g: 240, b: 240);
      final unverified = processQuestionVisualClip(
        pageImage: blank,
        questionId: 'q1',
        pageNumber: 1,
      );
      expect(unverified.clip.answerRegionExcluded, isFalse);
      final attested = processQuestionVisualClip(
        pageImage: blank,
        questionId: 'q1',
        pageNumber: 1,
        answerRegionExcluded: true,
      );
      expect(attested.clip.answerRegionExcluded, isTrue);
    });

    test('non-deskew whitening scrubs answer regions BEFORE background estimation (no halo or pencil erasure)', () {
      final answerHalf = EduNormalizedRect.fromLTRB(0.0, 0.5, 1.0, 1.0);

      // Case 1: Shadowed gray paper (150) with bright white vs black answer strip in bottom half.
      // Output must be bit-identical and produce zero false-ink halo along the seam (y=79).
      EduProcessedQuestionClipResult runShadowCase(int answerVal) {
        final page = EduRasterImage.filled(width: 160, height: 160, r: 150, g: 150, b: 150);
        _fillRect(page, 0, 80, 160, 160, r: answerVal, g: answerVal, b: answerVal);
        return processQuestionVisualClip(
          pageImage: page,
          questionId: 'q_halo',
          pageNumber: 1,
          whiten: true,
          trimMargins: true,
          excludedAnswerRects: [answerHalf],
        );
      }

      final shadowRef = runShadowCase(150);
      final shadowWhite = runShadowCase(255);
      final shadowBlack = runShadowCase(0);
      expect(shadowWhite.inkBounds!.hasInk, isFalse);
      expect(shadowWhite.trimmed, isFalse);
      expect(shadowWhite.image.rgba, shadowRef.image.rgba);
      expect(shadowBlack.image.rgba, shadowRef.image.rgba);
      expect(shadowWhite.clip.cropRect, shadowRef.clip.cropRect);

      // Case 2: Gray paper (200) with faint pencil (135) right above a dark (40) vs white (255) answer box.
      // Faint pencil must not be bleached away and output must be bit-identical regardless of answer fill.
      EduProcessedQuestionClipResult runPencilCase(int answerVal) {
        final page = EduRasterImage.filled(width: 160, height: 160, r: 200, g: 200, b: 200);
        _fillRect(page, 40, 72, 120, 79, r: 135, g: 135, b: 135);
        _fillRect(page, 0, 80, 160, 160, r: answerVal, g: answerVal, b: answerVal);
        return processQuestionVisualClip(
          pageImage: page,
          questionId: 'q_pencil',
          pageNumber: 1,
          whiten: true,
          trimMargins: false,
          excludedAnswerRects: [answerHalf],
        );
      }

      final pencilDarkAns = runPencilCase(40);
      final pencilWhiteAns = runPencilCase(255);
      expect(pencilDarkAns.image.rgba, pencilWhiteAns.image.rgba);
      expect(pencilDarkAns.image.lumaAt(80, 76), lessThan(220));
    });

    test('pre-deskew masking ignores dark desk outside deskewQuad and invalid quad falls back cleanly', () {
      // Tilted white paper (240) over dark desk (40) with a corner answer box inside the sheet.
      final photo = EduRasterImage.filled(width: 240, height: 240, r: 40, g: 40, b: 40);
      const quad = EduPaperQuad(
        topLeft: EduPoint2D(40, 30),
        topRight: EduPoint2D(200, 45),
        bottomRight: EduPoint2D(210, 210),
        bottomLeft: EduPoint2D(25, 195),
      );
      // Paint paper interior inside quad with white (240).
      final pts = quad.corners;
      for (var y = 0; y < photo.height; y++) {
        for (var x = 0; x < photo.width; x++) {
          var inside = true;
          for (var i = 0; i < 4; i++) {
            final a = pts[i];
            final b = pts[(i + 1) % 4];
            if ((b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x) < 0) {
              inside = false;
              break;
            }
          }
          if (inside) {
            final off = (y * photo.width + x) * 4;
            photo.rgba[off] = 240;
            photo.rgba[off + 1] = 240;
            photo.rgba[off + 2] = 240;
          }
        }
      }
      // Corner answer box overlapping the sheet's top-left corner area.
      _fillRect(photo, 44, 38, 66, 62, r: 15, g: 15, b: 15);
      final cornerAnswer = EduNormalizedRect.fromPixelBounds(
        left: 42,
        top: 35,
        right: 68,
        bottom: 65,
        imageWidth: 240,
        imageHeight: 240,
      );

      final result = processQuestionVisualClip(
        pageImage: photo,
        questionId: 'q_desk',
        pageNumber: 1,
        deskewQuad: quad,
        whiten: true,
        trimMargins: true,
        excludedAnswerRects: [cornerAnswer],
      );
      expect(result.deskewApplied, isTrue);
      expect(result.inkBounds!.hasInk, isFalse);
      expect(result.trimmed, isFalse);

      // Invalid deskewQuad falls back cleanly to non-deskew path while still scrubbing answer ink.
      final flat = EduRasterImage.filled(width: 120, height: 120, r: 245, g: 245, b: 245);
      _fillRect(flat, 20, 20, 80, 35, r: 20, g: 20, b: 20);
      _fillRect(flat, 20, 85, 80, 105, r: 20, g: 20, b: 20);
      final fallback = processQuestionVisualClip(
        pageImage: flat,
        questionId: 'q_fallback',
        pageNumber: 1,
        deskewQuad: const EduPaperQuad(
          topLeft: EduPoint2D(10, 10),
          topRight: EduPoint2D(90, 90),
          bottomRight: EduPoint2D(90, 10),
          bottomLeft: EduPoint2D(10, 90),
        ),
        excludedAnswerRects: [EduNormalizedRect.fromLTRB(0.1, 0.65, 0.9, 0.95)],
      );
      expect(fallback.deskewApplied, isFalse);
      expect(fallback.clip.sourceDeskewQuad, isNull);
      expect(fallback.trimmed, isTrue);
      expect(fallback.image.height, lessThan(45));
    });
  });
}
