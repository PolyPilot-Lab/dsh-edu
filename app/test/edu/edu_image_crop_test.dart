import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_app/edu/edu_image_crop.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/draft_store.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/widgets/attachments.dart';
import 'package:dsh_app/ui/chat/widgets/image_gallery.dart';
import 'package:dsh_app/ui/edu/edu_image_crop_sheet.dart';
import 'package:dsh_app/ui/edu/edu_material_intake_sheet.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

/// Builds a 4-quadrant color-coded image:
///   TL = Red (230, 30, 30), TR = Green (30, 220, 30),
///   BL = Blue (30, 30, 230), BR = Yellow (235, 225, 30).
img.Image _quadrantImage({int width = 160, int height = 80, int numChannels = 3}) {
  final image = img.Image(width: width, height: height, numChannels: numChannels);
  final halfW = width ~/ 2;
  final halfH = height ~/ 2;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final left = x < halfW;
      final top = y < halfH;
      final (r, g, b) = switch ((left, top)) {
        (true, true) => (230, 30, 30), // Red
        (false, true) => (30, 220, 30), // Green
        (true, false) => (30, 30, 230), // Blue
        (false, false) => (235, 225, 30), // Yellow
      };
      if (numChannels == 4) {
        image.setPixelRgba(x, y, r, g, b, x < halfW ? 128 : 255);
      } else {
        image.setPixelRgb(x, y, r, g, b);
      }
    }
  }
  return image;
}

void _expectDominantColor(img.Image decoded, int expectedR, int expectedG, int expectedB, {int tolerance = 35}) {
  final p = decoded.getPixel(decoded.width ~/ 2, decoded.height ~/ 2);
  expect((p.r - expectedR).abs(), lessThanOrEqualTo(tolerance), reason: 'r=${p.r}, expected $expectedR');
  expect((p.g - expectedG).abs(), lessThanOrEqualTo(tolerance), reason: 'g=${p.g}, expected $expectedG');
  expect((p.b - expectedB).abs(), lessThanOrEqualTo(tolerance), reason: 'b=${p.b}, expected $expectedB');
}

Uint8List _animatedGifBytes() {
  final anim = img.Image(width: 16, height: 16);
  img.fill(anim, color: img.ColorRgb8(220, 40, 40));
  final frame2 = anim.addFrame();
  img.fill(frame2, color: img.ColorRgb8(40, 40, 220));
  return img.encodeGif(anim);
}

Uint8List _animatedWebpHeaderBytes() {
  // Minimal RIFF WEBP container with VP8X animation flag (bit 1 = 0x02) + ANIM chunk.
  final out = BytesBuilder();
  final body = BytesBuilder()
    ..add(ascii.encode('WEBP'))
    ..add(ascii.encode('VP8X'))
    ..add([10, 0, 0, 0]) // chunk size = 10
    ..add([0x02, 0, 0, 0, 15, 0, 0, 15, 0, 0]) // animation flag set, 16x16
    ..add(ascii.encode('ANIM'))
    ..add([6, 0, 0, 0])
    ..add([0, 0, 0, 0, 0, 0]);
  final payload = body.toBytes();
  final sizeBytes = ByteData(4)..setUint32(0, payload.length, Endian.little);
  out
    ..add(ascii.encode('RIFF'))
    ..add(sizeBytes.buffer.asUint8List())
    ..add(payload);
  return out.toBytes();
}

Uint8List _apngHeaderBytes() {
  final basePng = img.encodePng(_quadrantImage(width: 16, height: 16));
  // Insert an acTL chunk right after IHDR (offset 8 + 25 = 33) declaring 2 frames.
  final actlData = ByteData(8)
    ..setUint32(0, 2) // num_frames = 2
    ..setUint32(4, 0); // num_plays = 0
  final lenBytes = ByteData(4)..setUint32(0, 8);
  final out = BytesBuilder()
    ..add(basePng.sublist(0, 33))
    ..add(lenBytes.buffer.asUint8List())
    ..add(ascii.encode('acTL'))
    ..add(actlData.buffer.asUint8List())
    ..add([0, 0, 0, 0]) // placeholder CRC (header scan inspects acTL before IDAT)
    ..add(basePng.sublist(33));
  return out.toBytes();
}

Widget _wrapHost({required Widget Function(BuildContext context) builder, ThemeData? theme}) => MaterialApp(
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  locale: const Locale('zh'),
  theme: theme ?? buildLightTheme(),
  home: Scaffold(body: Builder(builder: builder)),
);

Future<void> _setViewport(WidgetTester tester, Size size) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

Future<void> _pumpUntilGone(WidgetTester tester, Finder finder, {int maxTicks = 80}) async {
  for (var i = 0; i < maxTicks && finder.evaluate().isNotEmpty; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump(const Duration(milliseconds: 30));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadTestFonts);

  group('EduCropRect geometry', () {
    test('clamps out-of-bounds, repairs inverted edges, and enforces minSide', () {
      final clamped = EduCropRect.clamped(left: -0.4, top: 0.99, right: 0.01, bottom: 1.5);
      expect(clamped.left, 0.0);
      expect(clamped.right, closeTo(kEduCropMinSide, 1e-6));
      expect(clamped.bottom, 1.0);
      expect(clamped.top, closeTo(1.0 - kEduCropMinSide, 1e-6));

      final repaired = EduCropRect.clamped(left: 0.8, top: 0.7, right: 0.2, bottom: 0.3);
      expect(repaired.left, closeTo(0.2, 1e-6));
      expect(repaired.right, closeTo(0.8, 1e-6));
      expect(repaired.top, closeTo(0.3, 1e-6));
      expect(repaired.bottom, closeTo(0.7, 1e-6));
    });

    test('supports 4-corner, 4-edge resize and interior translation without crossing bounds', () {
      const box = EduCropRect(left: 0.2, top: 0.2, right: 0.8, bottom: 0.8);

      final moved = box.resize(EduCropHandle.move, 0.5, -0.5);
      expect(moved.left, closeTo(0.4, 1e-6));
      expect(moved.right, closeTo(1.0, 1e-6));
      expect(moved.top, closeTo(0.0, 1e-6));
      expect(moved.bottom, closeTo(0.6, 1e-6));

      final pinched = box.resize(EduCropHandle.left, 0.9, 0.0);
      expect(pinched.right, closeTo(0.8, 1e-6));
      expect(pinched.width, closeTo(kEduCropMinSide, 1e-6));

      final corner = box.resize(EduCropHandle.bottomRight, -0.2, -0.1);
      expect(corner.right, closeTo(0.6, 1e-6));
      expect(corner.bottom, closeTo(0.7, 1e-6));
      expect(corner.left, closeTo(0.2, 1e-6));
      expect(corner.top, closeTo(0.2, 1e-6));
    });
  });

  group('edu_image_crop pure Dart engine', () {
    test('normalized coordinate cropping maps exact regions and pixels', () async {
      final png = img.encodePng(_quadrantImage(width: 200, height: 100));

      final topRight = await cropEduImage(
        bytes: png,
        name: 'exam.png',
        rect: const EduCropRect(left: 0.5, top: 0.0, right: 1.0, bottom: 0.5),
      );
      expect(topRight.ok, isTrue);
      expect(topRight.originalWidth, 200);
      expect(topRight.originalHeight, 100);
      expect(topRight.croppedWidth, 100);
      expect(topRight.croppedHeight, 50);
      expect(topRight.mediaType, 'image/jpeg');
      expect(topRight.suggestedName, 'exam.jpg');
      expect(inlineImageType(topRight.bytes!), 'image/jpeg');
      final decodedTR = img.decodeJpg(topRight.bytes!)!;
      expect(decodedTR.width, 100);
      expect(decodedTR.height, 50);
      _expectDominantColor(decodedTR, 30, 220, 30); // Green

      final centerCrop = cropEduImageSync(
        bytes: png,
        name: 'exam.png',
        rect: const EduCropRect(left: 0.25, top: 0.2, right: 0.75, bottom: 0.8),
      );
      expect(centerCrop.ok, isTrue);
      expect(centerCrop.croppedWidth, 100);
      expect(centerCrop.croppedHeight, 60);
    });

    test('preserves PNG with alpha channel for transparent PNG inputs', () async {
      final rgbaPng = img.encodePng(_quadrantImage(width: 100, height: 100, numChannels: 4));

      final result = await cropEduImage(
        bytes: rgbaPng,
        name: 'diagram.png',
        rect: const EduCropRect(left: 0.0, top: 0.0, right: 0.5, bottom: 0.5),
      );
      expect(result.ok, isTrue);
      expect(result.mediaType, 'image/png');
      expect(result.suggestedName, 'diagram.png');
      expect(inlineImageType(result.bytes!), 'image/png');
      final decoded = img.decodePng(result.bytes!)!;
      expect(decoded.hasAlpha, isTrue);
      expect(decoded.getPixel(10, 10).a, 128);
    });

    test('90° / 180° / 270° clockwise rotation maps crop coordinates accurately', () async {
      // Source 160x80: TL=Red, TR=Green, BL=Blue, BR=Yellow.
      final srcBytes = img.encodePng(_quadrantImage(width: 160, height: 80));

      // 90° CW -> 80x160: new TL = old BL (Blue), new TR = old TL (Red).
      final rot90TL = await cropEduImage(
        bytes: srcBytes,
        name: 'q.png',
        quarterTurns: 1,
        rect: const EduCropRect(left: 0.0, top: 0.0, right: 0.5, bottom: 0.5),
      );
      expect(rot90TL.ok, isTrue);
      expect(rot90TL.croppedWidth, 40);
      expect(rot90TL.croppedHeight, 80);
      _expectDominantColor(img.decodeJpg(rot90TL.bytes!)!, 30, 30, 230); // Blue

      final rot90TR = cropEduImageSync(
        bytes: srcBytes,
        name: 'q.png',
        quarterTurns: 1,
        rect: const EduCropRect(left: 0.5, top: 0.0, right: 1.0, bottom: 0.5),
      );
      expect(rot90TR.ok, isTrue);
      _expectDominantColor(img.decodeJpg(rot90TR.bytes!)!, 230, 30, 30); // Red

      // 180° CW -> 160x80: new TL = old BR (Yellow).
      final rot180TL = cropEduImageSync(
        bytes: srcBytes,
        name: 'q.png',
        quarterTurns: 2,
        rect: const EduCropRect(left: 0.0, top: 0.0, right: 0.5, bottom: 0.5),
      );
      expect(rot180TL.ok, isTrue);
      expect(rot180TL.croppedWidth, 80);
      expect(rot180TL.croppedHeight, 40);
      _expectDominantColor(img.decodeJpg(rot180TL.bytes!)!, 235, 225, 30); // Yellow

      // 270° CW -> 80x160: new TL = old TR (Green).
      final rot270TL = cropEduImageSync(
        bytes: srcBytes,
        name: 'q.png',
        quarterTurns: 3,
        rect: const EduCropRect(left: 0.0, top: 0.0, right: 0.5, bottom: 0.5),
      );
      expect(rot270TL.ok, isTrue);
      expect(rot270TL.croppedWidth, 40);
      expect(rot270TL.croppedHeight, 80);
      _expectDominantColor(img.decodeJpg(rot270TL.bytes!)!, 30, 220, 30); // Green
    });

    test('bakes EXIF orientation before crop and strips all EXIF/GPS metadata on output', () async {
      // Raw 160x80 (TL=Red, BL=Blue) tagged with EXIF Orientation=6 (90° CW),
      // so visually it is 80x160 with visual TL = Blue.
      final raw = _quadrantImage(width: 160, height: 80);
      raw.exif.imageIfd.orientation = 6;
      raw.exif.imageIfd.make = 'SensitiveCameraMake';
      raw.exif.imageIfd.model = 'SecretModel99';
      raw.exif.gpsIfd.gpsLatitudeRef = 'N';
      raw.exif.gpsIfd.gpsLatitude = 39.9042;
      final exifJpeg = img.encodeJpg(raw, quality: 95);

      // Confirm source really carries EXIF orientation + GPS before cropping.
      final sourceExif = img.decodeJpgExif(exifJpeg);
      expect(sourceExif?.imageIfd.orientation, 6);
      expect(sourceExif?.gpsIfd.gpsLatitudeRef, 'N');

      // Header-only inspection must report EXIF-swapped visual dimensions.
      final info = inspectEduCropImage(exifJpeg);
      expect(info.supported, isTrue);
      expect(info.width, 80);
      expect(info.height, 160);

      final result = await cropEduImage(
        bytes: exifJpeg,
        name: 'phone_photo.jpeg',
        rect: const EduCropRect(left: 0.0, top: 0.0, right: 0.5, bottom: 0.5),
      );
      expect(result.ok, isTrue);
      expect(result.originalWidth, 80);
      expect(result.originalHeight, 160);
      expect(result.croppedWidth, 40);
      expect(result.croppedHeight, 80);
      expect(result.suggestedName, 'phone_photo.jpeg');

      final outDecoded = img.decodeJpg(result.bytes!)!;
      expect(outDecoded.width, 40);
      expect(outDecoded.height, 80);
      _expectDominantColor(outDecoded, 30, 30, 230); // Visual TL is Blue after EXIF orientation bake

      // EXIF/GPS metadata must be completely stripped from output bytes.
      final outExif = img.decodeJpgExif(result.bytes!);
      expect(outExif == null || outExif.isEmpty, isTrue);
      final rawLatin1 = latin1.decode(result.bytes!, allowInvalid: true);
      expect(rawLatin1, isNot(contains('SensitiveCameraMake')));
      expect(rawLatin1, isNot(contains('SecretModel99')));
      expect(rawLatin1, isNot(contains('Exif\u0000\u0000')));
    });

    test('downscales oversized images proportionally to <= 2048 and enforces maxBytes', () async {
      final huge = img.Image(width: 3000, height: 1500);
      img.fill(huge, color: img.ColorRgb8(245, 242, 235));
      final hugePng = img.encodePng(huge, level: 1);

      final result = await cropEduImage(bytes: hugePng, name: 'scan.png');
      expect(result.ok, isTrue);
      expect(result.originalWidth, 3000);
      expect(result.originalHeight, 1500);
      expect(result.croppedWidth, 2048);
      expect(result.croppedHeight, 1024);
      expect(result.croppedWidth!, lessThanOrEqualTo(kEduImageCropDefaultMaxDimension));
      expect(result.croppedHeight!, lessThanOrEqualTo(kEduImageCropDefaultMaxDimension));
      expect(inlineImageType(result.bytes!), 'image/jpeg');
      expect(result.bytes!.length, lessThanOrEqualTo(maxImageBytes));

      final decoded = img.decodeJpg(result.bytes!)!;
      expect(decoded.width, 2048);
      expect(decoded.height, 1024);

      final tooLarge = cropEduImageSync(bytes: hugePng, name: 'scan.png', maxBytes: 16);
      expect(tooLarge.ok, isFalse);
      expect(tooLarge.failureReason, EduCropFailureReason.outputTooLarge);
    });

    test('animated GIF, animated WebP, APNG, and corrupted bytes fail cleanly without throwing', () async {
      final gif = _animatedGifBytes();
      final gifInfo = inspectEduCropImage(gif);
      expect(gifInfo.supported, isFalse);
      expect(gifInfo.isAnimated, isTrue);
      expect(gifInfo.failureReason, EduCropFailureReason.animatedImage);

      final gifCrop = await cropEduImage(bytes: gif, name: 'anim.gif');
      expect(gifCrop.ok, isFalse);
      expect(gifCrop.failureReason, EduCropFailureReason.animatedImage);
      expect(gifCrop.errorMessage, isNotEmpty);

      final animWebp = _animatedWebpHeaderBytes();
      final webpCrop = cropEduImageSync(bytes: animWebp, name: 'anim.webp');
      expect(webpCrop.ok, isFalse);
      expect(webpCrop.failureReason, EduCropFailureReason.animatedImage);

      final apng = _apngHeaderBytes();
      final apngCrop = cropEduImageSync(bytes: apng, name: 'anim.png');
      expect(apngCrop.ok, isFalse);
      expect(apngCrop.failureReason, EduCropFailureReason.animatedImage);

      final emptyRes = cropEduImageSync(bytes: Uint8List(0), name: 'empty.jpg');
      expect(emptyRes.ok, isFalse);
      expect(emptyRes.failureReason, EduCropFailureReason.emptyInput);

      final garbageRes = cropEduImageSync(bytes: Uint8List.fromList([1, 2, 3, 4, 5, 6]), name: 'bad.bin');
      expect(garbageRes.ok, isFalse);
      expect(garbageRes.failureReason, EduCropFailureReason.unsupportedFormat);

      final brokenPng = cropEduImageSync(
        bytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00]),
        name: 'broken.png',
      );
      expect(brokenPng.ok, isFalse);
      expect(brokenPng.failureReason, EduCropFailureReason.decodeFailed);

      final brokenJpg = cropEduImageSync(
        bytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]),
        name: 'broken.jpg',
      );
      expect(brokenJpg.ok, isFalse);
      expect(brokenJpg.failureReason, EduCropFailureReason.decodeFailed);
    });
  });

  group('EduImageCropSheet widget tests', () {
    testWidgets('supports rotate, reset, cancel, and apply via Isolate.run', (tester) async {
      await _setViewport(tester, const Size(390, 844));
      final sourceBytes = img.encodePng(_quadrantImage(width: 160, height: 80));
      ({String name, Uint8List bytes})? result;
      var callCount = 0;

      await tester.pumpWidget(
        _wrapHost(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              result = await showEduImageCropSheet(context, name: 'question.png', bytes: sourceBytes);
              callCount += 1;
            },
            child: const Text('打开裁剪'),
          ),
        ),
      );

      // 1. Open, rotate, reset, then cancel -> returns null.
      await tester.tap(find.text('打开裁剪'));
      await tester.pumpAndSettle();

      expect(find.text('裁剪题目图片'), findsOneWidget);
      expect(find.textContaining('原图 160×80'), findsOneWidget);
      expect(find.byKey(const ValueKey('edu_crop_preview_image')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('edu_crop_rotate')));
      await tester.pump();
      expect(find.textContaining('旋转 90°'), findsOneWidget);
      expect(find.textContaining('裁切 80×160'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('edu_crop_reset')));
      await tester.pump();
      expect(find.textContaining('旋转 90°'), findsNothing);
      expect(find.textContaining('裁切 160×80'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('edu_crop_cancel')));
      await tester.pumpAndSettle();
      expect(callCount, 1);
      expect(result, isNull);

      // 2. Re-open, rotate 90°, drag top-left corner inward, then apply -> returns cropped bytes.
      await tester.tap(find.text('打开裁剪'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('edu_crop_rotate')));
      await tester.pump();

      final previewRect = tester.getRect(find.byKey(const ValueKey('edu_crop_preview_image')));
      await tester.dragFrom(previewRect.topLeft + const Offset(2, 2), const Offset(30, 40));
      await tester.pump();
      expect(find.textContaining('100%×100%'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('edu_crop_apply')));
      await tester.pump();
      await _pumpUntilGone(tester, find.byType(EduImageCropSheet));
      await tester.pumpAndSettle();

      expect(callCount, 2);
      expect(result, isNotNull);
      expect(result!.name, 'question.jpg');
      expect(inlineImageType(result!.bytes), 'image/jpeg');
      final decoded = img.decodeJpg(result!.bytes)!;
      expect(decoded.width, lessThan(80));
      expect(decoded.height, lessThan(160));
      expect(tester.takeException(), isNull);
    });

    testWidgets('shows clear unsupported state for animated GIF and lets user keep original', (tester) async {
      await _setViewport(tester, const Size(1024, 768));
      final gifBytes = _animatedGifBytes();
      ({String name, Uint8List bytes})? result = (name: 'sentinel', bytes: Uint8List(0));

      await tester.pumpWidget(
        _wrapHost(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              result = await showEduImageCropSheet(context, name: 'anim.gif', bytes: gifBytes);
            },
            child: const Text('打开动图'),
          ),
        ),
      );

      await tester.tap(find.text('打开动图'));
      await tester.pumpAndSettle();

      expect(find.text('暂不支持裁剪动图'), findsOneWidget);
      expect(find.byKey(const ValueKey('edu_crop_unsupported_message')), findsOneWidget);
      final applyBtn = tester.widget<FilledButton>(find.byKey(const ValueKey('edu_crop_apply')));
      expect(applyBtn.onPressed, isNull);

      await tester.tap(find.byKey(const ValueKey('edu_crop_keep_original')));
      await tester.pumpAndSettle();

      expect(result, isNull);
      expect(tester.takeException(), isNull);
    });
  });

  group('EduMaterialIntakeSheet crop integration', () {
    testWidgets('clicking 裁剪题目 replaces photo bytes, re-analyzes, and cancel keeps original', (tester) async {
      await _setViewport(tester, const Size(390, 844));
      final originalBytes = img.encodePng(_quadrantImage(width: 160, height: 80));
      final analyzedPayloads = <({String name, int? length})>[];
      EduIntakeResult? intakeResult;

      await tester.pumpWidget(
        _wrapHost(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              intakeResult = await showEduMaterialIntakeSheet(
                context,
                onPickPhoto: () async => (name: 'sheet_q1.png', bytes: originalBytes),
                onAnalyzePreview: (name, bytes, text) async {
                  analyzedPayloads.add((name: name, length: bytes?.length));
                  return EduIntakePreview(
                    pageCount: 1,
                    questionCount: 1,
                    firstQuestionStem: '预览：$name',
                  );
                },
              );
            },
            child: const Text('打开导入'),
          ),
        ),
      );

      await tester.tap(find.text('打开导入'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('拍照/选图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('拍照或选图'));
      await tester.pumpAndSettle();

      expect(find.text('sheet_q1.png'), findsOneWidget);
      expect(find.byKey(const ValueKey('edu_intake_crop_photo')), findsOneWidget);
      expect(analyzedPayloads, hasLength(1));

      // Cancel crop preserves original bytes and does not re-analyze.
      await tester.tap(find.byKey(const ValueKey('edu_intake_crop_photo')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu_crop_cancel')));
      await tester.pumpAndSettle();
      expect(find.text('sheet_q1.png'), findsOneWidget);
      expect(analyzedPayloads, hasLength(1));

      // Apply 90° rotation crop replaces image and triggers re-analysis.
      await tester.tap(find.byKey(const ValueKey('edu_intake_crop_photo')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu_crop_rotate')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu_crop_apply')));
      await tester.pump();
      await _pumpUntilGone(tester, find.byType(EduImageCropSheet));
      await tester.pumpAndSettle();

      expect(find.text('sheet_q1.jpg'), findsOneWidget);
      expect(analyzedPayloads, hasLength(2));
      expect(analyzedPayloads.last.name, 'sheet_q1.jpg');

      await tester.tap(find.text('开始试做'));
      await tester.pumpAndSettle();

      expect(intakeResult, isNotNull);
      expect(intakeResult!.imageName, 'sheet_q1.jpg');
      expect(intakeResult!.imageBytes, isNotNull);
      final decoded = img.decodeJpg(intakeResult!.imageBytes!)!;
      expect(decoded.width, 80);
      expect(decoded.height, 160);
      expect(tester.takeException(), isNull);
    });
  });

  group('ChatScreen draft crop integration and session-switch isolation', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    testWidgets('preserves tap-to-preview and replaces draft attachment in place on crop', (tester) async {
      usePhoneView(tester);
      mockClipboard(tester);
      final originalBytes = img.encodePng(_quadrantImage(width: 160, height: 80));
      final draft = DraftAttachment.sniff('draft_q.png', originalBytes);
      final harness = ChatHarness(session: 'session-init');

      await tester.pumpWidget(testApp(const ChatScreen(), overrides: harness.overrides));
      await pumpFrames(tester);

      final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
      container.read(draftStoreProvider.notifier).save('session-a', '', [draft]);
      container.read(currentSessionProvider.notifier).select('session-a');
      await pumpFrames(tester);

      expect(tester.widget<ComposerTray>(find.byType(ComposerTray)).items.single.name, 'draft_q.png');

      // Tap thumbnail -> opens original full-screen preview with Crop button.
      await tester.tap(find.descendant(of: find.byType(ComposerTray), matching: find.bySemanticsLabel('图片')));
      await pumpFrames(tester);
      expect(find.byType(ImagePager), findsOneWidget);
      expect(find.byKey(const ValueKey('attachment-gallery-crop')), findsOneWidget);

      // Tap Crop -> closes preview and opens EduImageCropSheet.
      await tester.tap(find.byKey(const ValueKey('attachment-gallery-crop')));
      await pumpFrames(tester);
      expect(find.byType(EduImageCropSheet), findsOneWidget);

      // Rotate 90° and apply.
      await tester.tap(find.byKey(const ValueKey('edu_crop_rotate')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu_crop_apply')));
      await tester.pump();
      await _pumpUntilGone(tester, find.byType(EduImageCropSheet));
      await pumpFrames(tester);

      final updatedItems = tester.widget<ComposerTray>(find.byType(ComposerTray)).items;
      expect(updatedItems, hasLength(1));
      expect(updatedItems.single.name, 'draft_q.jpg');
      final decoded = img.decodeJpg(updatedItems.single.bytes)!;
      expect(decoded.width, 80);
      expect(decoded.height, 160);
      expect(container.read(draftStoreProvider).drafts['session-a']!.attachments.single.name, 'draft_q.jpg');
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 500));
    });

    testWidgets('switching sessions while cropping never pollutes the newly opened session draft', (tester) async {
      usePhoneView(tester);
      mockClipboard(tester);
      final bytesA = img.encodePng(_quadrantImage(width: 160, height: 80));
      final bytesB = img.encodePng(_quadrantImage(width: 60, height: 60));
      final draftA = DraftAttachment.sniff('session_a.png', bytesA);
      final draftB = DraftAttachment.sniff('session_b.png', bytesB);
      final harness = ChatHarness(session: 'session-init');

      await tester.pumpWidget(testApp(const ChatScreen(), overrides: harness.overrides));
      await pumpFrames(tester);

      final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
      container.read(draftStoreProvider.notifier).save('session-a', 'A 草稿', [draftA]);
      container.read(draftStoreProvider.notifier).save('session-b', 'B 草稿', [draftB]);
      container.read(currentSessionProvider.notifier).select('session-a');
      await pumpFrames(tester);

      // Open preview and enter crop sheet from session-a.
      await tester.tap(find.descendant(of: find.byType(ComposerTray), matching: find.bySemanticsLabel('图片')));
      await pumpFrames(tester);
      await tester.tap(find.byKey(const ValueKey('attachment-gallery-crop')));
      await pumpFrames(tester);
      expect(find.byType(EduImageCropSheet), findsOneWidget);

      // Session switches to session-b while crop sheet is open.
      container.read(currentSessionProvider.notifier).select('session-b');
      await tester.pump();

      // User completes crop on the stale sheet.
      await tester.tap(find.byKey(const ValueKey('edu_crop_rotate')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu_crop_apply')));
      await tester.pump();
      await _pumpUntilGone(tester, find.byType(EduImageCropSheet));
      await pumpFrames(tester);

      // session-b must keep its own draft intact and unpolluted.
      final trayItemsB = tester.widget<ComposerTray>(find.byType(ComposerTray)).items;
      expect(trayItemsB, [draftB]);
      expect(container.read(draftStoreProvider).drafts['session-b']!.attachments, [draftB]);
      // session-a's saved draft was not corrupted either.
      expect(container.read(draftStoreProvider).drafts['session-a']!.attachments, [draftA]);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 500));
    });

    testWidgets('replaces only the targeted draft image in place alongside other attachments', (tester) async {
      usePhoneView(tester);
      mockClipboard(tester);
      final bytes1 = img.encodePng(_quadrantImage(width: 100, height: 100));
      final bytes2 = img.encodePng(_quadrantImage(width: 160, height: 80));
      final firstImage = DraftAttachment.sniff('first.png', bytes1);
      final notesFile = DraftAttachment(name: 'notes.txt', bytes: Uint8List.fromList([65, 66]));
      final secondImage = DraftAttachment.sniff('second.png', bytes2);
      final harness = ChatHarness(session: 'session-init');

      await tester.pumpWidget(testApp(const ChatScreen(), overrides: harness.overrides));
      await pumpFrames(tester);

      final container = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
      container.read(draftStoreProvider.notifier).save('session-mix', '', [firstImage, notesFile, secondImage]);
      container.read(currentSessionProvider.notifier).select('session-mix');
      await pumpFrames(tester);

      // Tap second image thumbnail, enter crop, rotate 90°, apply.
      await tester.tap(find.descendant(of: find.byType(ComposerTray), matching: find.bySemanticsLabel('图片')).at(1));
      await pumpFrames(tester);
      expect(find.text('2 / 2'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('attachment-gallery-crop')));
      await pumpFrames(tester);
      await tester.tap(find.byKey(const ValueKey('edu_crop_rotate')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu_crop_apply')));
      await tester.pump();
      await _pumpUntilGone(tester, find.byType(EduImageCropSheet));
      await pumpFrames(tester);

      final updated = tester.widget<ComposerTray>(find.byType(ComposerTray)).items;
      expect(updated, hasLength(3));
      expect(updated[0].id, firstImage.id);
      expect(updated[1].id, notesFile.id);
      expect(updated[2].name, 'second.jpg');
      final decoded = img.decodeJpg(updated[2].bytes)!;
      expect(decoded.width, 80);
      expect(decoded.height, 160);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 500));
    });
  });

  group('Review blockers: pre-decode pixel budget and small crop box hit-testing', () {
    testWidgets('rejects 10000x10000 PNG header pre-decode and preserves original on sheet cancel', (tester) async {
      // Minimal valid PNG (IHDR declaring 10000x10000 = 100 MP, ~381 MiB RGBA, valid CRC + IEND)
      // with zero IDAT pixel allocation required.
      final hugeHeaderPng = Uint8List.fromList(const [
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // PNG signature
        0x00, 0x00, 0x00, 0x0D, // IHDR length = 13
        0x49, 0x48, 0x44, 0x52, // 'IHDR'
        0x00, 0x00, 0x27, 0x10, // width = 10000
        0x00, 0x00, 0x27, 0x10, // height = 10000
        0x08, 0x06, 0x00, 0x00, 0x00, // 8-bit RGBA
        0xBA, 0x4E, 0x62, 0x27, // valid IHDR CRC32
        0x00, 0x00, 0x00, 0x00, // IEND length = 0
        0x49, 0x45, 0x4E, 0x44, // 'IEND'
        0xAE, 0x42, 0x60, 0x82, // valid IEND CRC32
      ]);

      final info = inspectEduCropImage(hugeHeaderPng);
      expect(info.supported, isFalse);
      expect(info.failureReason, EduCropFailureReason.imageTooLarge);
      expect(info.errorMessage, contains('内存上限'));

      final result = cropEduImageSync(bytes: hugeHeaderPng, name: 'bomb.png');
      expect(result.ok, isFalse);
      expect(result.failureReason, EduCropFailureReason.imageTooLarge);

      // Opening the crop sheet shows the unsupported-size notice without decoding and cancels to null (original preserved).
      ({String name, Uint8List bytes})? sheetResult = (name: 'sentinel', bytes: Uint8List(0));
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  sheetResult = await showEduImageCropSheet(
                    context,
                    name: 'bomb.png',
                    bytes: hugeHeaderPng,
                  );
                },
                child: const Text('打开超大裁剪'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开超大裁剪'));
      await tester.pumpAndSettle();
      expect(find.text('分辨率超限 · 暂不支持裁剪'), findsOneWidget);
      expect(find.byKey(const ValueKey('edu_crop_preview_image')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('edu_crop_cancel')));
      await tester.pumpAndSettle();
      expect(sheetResult, isNull);
      expect(tester.takeException(), isNull);
    });

    test('hitTestEduCropHandle preserves center move zone and fixed dimensions on <=16px crop boxes', () {
      for (final rect in const [
        Rect.fromLTWH(100, 100, 16, 16),
        Rect.fromLTWH(100, 100, 12, 40),
        Rect.fromLTWH(100, 100, 10, 10),
        // A 5% selection on the short side of a 300 x 60 preview.
        Rect.fromLTWH(100, 10, 150, 3),
        Rect.fromLTWH(10, 100, 3, 150),
        Rect.fromLTWH(10, 10, 2, 2),
      ]) {
        final centerHandle = hitTestEduCropHandle(rect.center, rect);
        expect(centerHandle, EduCropHandle.move);
        // Dragging via the center hit-test handle translates the box without altering width or height.
        const initial = EduCropRect(left: 0.2, top: 0.2, right: 0.3, bottom: 0.35);
        final moved = initial.resize(centerHandle!, 0.15, -0.05);
        expect(moved.width, closeTo(initial.width, 1e-9));
        expect(moved.height, closeTo(initial.height, 1e-9));
        expect(moved.left, closeTo(0.35, 1e-9));
        expect(moved.top, closeTo(0.15, 1e-9));

        expect(hitTestEduCropHandle(rect.topLeft, rect), EduCropHandle.topLeft);
        expect(hitTestEduCropHandle(rect.bottomRight, rect), EduCropHandle.bottomRight);
        expect(hitTestEduCropHandle(Offset(rect.center.dx, rect.top), rect), EduCropHandle.top);
        expect(hitTestEduCropHandle(Offset(rect.left, rect.center.dy), rect), EduCropHandle.left);
      }
      // Normal large crop box still retains generous corner/edge handles and center move.
      const large = Rect.fromLTWH(20, 20, 240, 180);
      expect(hitTestEduCropHandle(large.center, large), EduCropHandle.move);
      expect(hitTestEduCropHandle(large.topLeft + const Offset(16, 16), large), EduCropHandle.topLeft);
      expect(hitTestEduCropHandle(Offset(large.center.dx, large.top + 12), large), EduCropHandle.top);
    });
  });
}
