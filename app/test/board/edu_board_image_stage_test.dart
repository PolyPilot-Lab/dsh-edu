import 'dart:io';
import 'dart:ui' as ui;

import 'package:dsh_app/board/edu_board_image_asset.dart';
import 'package:dsh_app/board/edu_board_visual_frame.dart';
import 'package:dsh_app/edu/edu_board_asset_store.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/board/edu_board_image_stage.dart';
import 'package:dsh_app/ui/board/edu_board_interaction.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

Uint8List _makeSyntheticPng({int width = 160, int height = 90}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(240, 244, 248));
  img.fillRect(image, x1: 20, y1: 15, x2: 80, y2: 60, color: img.ColorRgb8(37, 99, 235));
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  group('EduBoardImageAsset & EduBoardImageSpotlight models', () {
    test('validates asset IDs, MIME allowlist, positive dimensions, and JSON round-trip', () {
      const asset = EduBoardImageAsset(
        assetId: 'img_0123456789abcdef',
        width: 1600,
        height: 900,
        mimeType: 'image/jpeg',
        caption: '红细胞显微图',
        sourceLabel: '人教版生物 P.42',
        altText: '红细胞双凹圆盘结构',
      );
      expect(EduBoardImageAsset.tryParse(asset.toJson()), asset);
      expect(asset.aspectRatio, closeTo(16 / 9, 1e-6));
      expect(asset.displayAspectRatio, closeTo(16 / 9, 1e-6));

      // Rejects traversal IDs, unsupported MIME types (e.g. SVG), and invalid dimensions.
      expect(isValidEduBoardAssetId('../secret'), isFalse);
      expect(isValidEduBoardAssetId('a/b'), isFalse);
      expect(isValidEduBoardAssetId(''), isFalse);
      expect(
        EduBoardImageAsset.tryParse({
          'assetId': '../escape',
          'width': 400,
          'height': 300,
          'mimeType': 'image/png',
        }),
        isNull,
      );
      expect(
        EduBoardImageAsset.tryParse({
          'assetId': 'img_safe',
          'width': 400,
          'height': 300,
          'mimeType': 'image/svg+xml',
        }),
        isNull,
      );
      expect(
        EduBoardImageAsset.tryParse({
          'assetId': 'img_safe',
          'width': 0,
          'height': 300,
          'mimeType': 'image/png',
        }),
        isNull,
      );
    });

    test('validates normalized spotlight regions and rejects NaN, empty, or out-of-range boxes', () {
      final fromList = EduBoardImageSpotlight.tryParse([0.1, 0.2, 0.4, 0.5]);
      expect(fromList, isNotNull);
      expect(fromList!.toLeftTopRightBottom(), const Rect.fromLTRB(0.1, 0.2, 0.5, 0.7));

      final fromMap = EduBoardImageSpotlight.tryParse({
        'region': [0.25, 0.15, 0.3, 0.2],
        'label': '中央淡染区',
        'color': 'red',
        'atPhrase': '看中间较浅的位置',
      });
      expect(fromMap, isNotNull);
      expect(EduBoardImageSpotlight.tryParse(fromMap!.toJson()), fromMap);

      expect(EduBoardImageSpotlight.tryParse([0.8, 0.2, 0.3, 0.2]), isNull); // x + w > 1
      expect(EduBoardImageSpotlight.tryParse([-0.1, 0.2, 0.3, 0.2]), isNull); // x < 0
      expect(EduBoardImageSpotlight.tryParse([0.2, 0.2, 0.0, 0.2]), isNull); // zero width
      expect(EduBoardImageSpotlight.tryParse([double.nan, 0.2, 0.3, 0.2]), isNull);
    });
  });

  group('Letterbox-free fitted image & spotlight geometry', () {
    test('projects normalized spotlight strictly onto fitted 16:9 image pixels inside a square container', () {
      // 16:9 image inside a 320x320 square container => drawn rect is 320x180 centered vertically (top=70, bottom=250).
      const container = Rect.fromLTWH(0, 0, 320, 320);
      final fitted = computeFittedImageRect(containerRect: container, imageWidth: 1600, imageHeight: 900);
      expect(fitted.left, closeTo(0, 1e-6));
      expect(fitted.top, closeTo(70, 1e-6));
      expect(fitted.width, closeTo(320, 1e-6));
      expect(fitted.height, closeTo(180, 1e-6));

      const spot = EduBoardImageSpotlight(x: 0.25, y: 0.5, width: 0.5, height: 0.5);
      final resolved = resolveImageSpotlightRect(
        containerRect: container,
        imageWidth: 1600,
        imageHeight: 900,
        spotlight: spot,
      );
      // Spotlight maps strictly inside fitted [70..250], never touching top/bottom letterbox [0..70] or [250..320].
      expect(resolved.left, closeTo(80, 1e-6));
      expect(resolved.top, closeTo(160, 1e-6));
      expect(resolved.right, closeTo(240, 1e-6));
      expect(resolved.bottom, closeTo(250, 1e-6));
      expect(resolved.top, greaterThanOrEqualTo(fitted.top));
      expect(resolved.bottom, lessThanOrEqualTo(fitted.bottom));
    });

    test('projects normalized spotlight strictly onto fitted 9:16 portrait image inside a wide container', () {
      // 9:16 image inside 360x160 container => scale = 160/1600 = 0.1 => drawn rect is 90x160 centered at x=135..225.
      const container = Rect.fromLTWH(0, 0, 360, 160);
      final fitted = computeFittedImageRect(containerRect: container, imageWidth: 900, imageHeight: 1600);
      expect(fitted.left, closeTo(135, 1e-6));
      expect(fitted.width, closeTo(90, 1e-6));
      expect(fitted.top, closeTo(0, 1e-6));
      expect(fitted.height, closeTo(160, 1e-6));

      const spot = EduBoardImageSpotlight(x: 0.0, y: 0.0, width: 1.0, height: 1.0);
      final resolved = resolveImageSpotlightRect(
        containerRect: container,
        imageWidth: 900,
        imageHeight: 1600,
        spotlight: spot,
      );
      expect(resolved, fitted);
    });
  });

  group('EduBoardAssetStore offline persistence', () {
    late Directory tempDir;
    late EduBoardAssetStore store;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('edu_board_asset_store_test_');
      store = EduBoardAssetStore(rootDir: () async => tempDir);
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('scope keys cannot alias a different board or the asset root', () async {
      final keys = ['a/b', 'a_b', '语文', '数学', '.', 'A', 'a', 'x' * 50, '${'x' * 50}z'];
      final names = keys.map(EduBoardAssetStore.sanitizeScope).map((s) => s.toLowerCase()).toSet();
      expect(names, isNot(contains('.')));
      expect(names, hasLength(keys.length));
      final asset = (await store.ingestBytes(scope: '语文', bytes: _makeSyntheticPng()))!;
      expect(await store.readBytes(scope: '数学', assetId: asset.assetId), isNull);
      await store.clearScope('数学');
      await store.clearScope('.');
      expect(await store.readBytes(scope: '语文', assetId: asset.assetId), isNotNull);
    });

    test('a later clear wins over an import still decoding in a different instance', () async {
      final other = EduBoardAssetStore(rootDir: () async => tempDir);
      final pending = store.ingestBytes(scope: 'shared', bytes: _makeSyntheticPng());
      final clearing = other.clearScope('shared');
      final asset = (await pending)!;
      await clearing;
      expect(await store.resolveFile(scope: 'shared', assetId: asset.assetId), isNull);
    });

    test('concurrent stores leave one intact image and reimport repairs corrupt content', () async {
      final png = _makeSyntheticPng();
      final other = EduBoardAssetStore(rootDir: () async => tempDir);
      final results = await Future.wait([
        store.ingestBytes(scope: 'shared', bytes: png),
        other.ingestBytes(scope: 'shared', bytes: png),
      ]);
      final asset = results.first!;
      expect(results.last, asset);
      final file = (await other.resolveFile(scope: 'shared', assetId: asset.assetId))!;
      final original = await file.readAsBytes();
      expect(await file.parent.list().length, 1);
      final damaged = Uint8List.fromList(original)..[0] ^= 1;
      await file.writeAsBytes(damaged);
      expect(await store.readBytes(scope: 'shared', assetId: asset.assetId.toUpperCase()), isNull);
      expect(await store.readBytes(scope: 'shared', assetId: asset.assetId), isNull);
      expect(await store.ingestBytes(scope: 'shared', bytes: png), asset);
      expect(await file.readAsBytes(), original);
    });

    test('ingests bytes atomically, deduplicates by content hash, isolates scopes, and handles missing IDs safely', () async {
      final png = _makeSyntheticPng(width: 240, height: 120);
      final asset1 = await store.ingestBytes(
        scope: 'board_alpha',
        bytes: png,
        sourceName: 'diagram.png',
        caption: '受力图',
      );
      expect(asset1, isNotNull);
      expect(isValidEduBoardAssetId(asset1!.assetId), isTrue);
      expect(asset1.width, 240);
      expect(asset1.height, 120);

      // Re-ingesting identical bytes produces the exact same content-addressed assetId.
      final asset2 = await store.ingestBytes(scope: 'board_alpha', bytes: png, sourceName: 'diagram.png');
      expect(asset2, isNotNull);
      expect(asset2!.assetId, asset1.assetId);

      // Resolves and reads bytes cleanly in owning scope, but returns null in another scope or for invalid IDs.
      final loaded = await store.readBytes(scope: 'board_alpha', assetId: asset1.assetId);
      expect(loaded, isNotNull);
      expect(loaded!.isNotEmpty, isTrue);
      expect(await store.resolveFile(scope: 'board_beta', assetId: asset1.assetId), isNull);
      expect(await store.resolveFile(scope: 'board_alpha', assetId: '../escape'), isNull);
      expect(await store.readBytes(scope: 'board_alpha', assetId: 'img_missing00000000'), isNull);

      // Corrupt bytes return null cleanly instead of throwing.
      final corrupt = await store.ingestBytes(
        scope: 'board_alpha',
        bytes: Uint8List.fromList([1, 2, 3, 4, 5]),
      );
      expect(corrupt, isNull);

      // Deletion & scope clearing remove stored files cleanly.
      expect(await store.deleteAsset(scope: 'board_alpha', assetId: asset1.assetId), isTrue);
      expect(await store.resolveFile(scope: 'board_alpha', assetId: asset1.assetId), isNull);
      await store.clearScope('board_alpha');
    });
  });

  group('EduBoardImageStage widget', () {
    test('a full-width panorama keeps the ring and label inside its 10-pixel strip', () async {
      final recorder = ui.PictureRecorder();
      const painter = EduBoardImageSpotlightPainter(
        asset: EduBoardImageAsset(assetId: 'wide', width: 2048, height: 64, mimeType: 'image/png'),
        spotlight: EduBoardImageSpotlight(x: 0, y: 0, width: 1, height: 1, label: '面积'),
        progress: 1,
        chalk: false,
      );
      painter.paint(Canvas(recorder), const Size(320, 120));
      final picture = recorder.endRecording();
      final image = await picture.toImage(320, 120);
      final data = (await image.toByteData())!.buffer.asUint8List();
      image.dispose();
      picture.dispose();
      expect(data.take(320 * 55 * 4).any((v) => v != 0), isFalse);
      expect(data.skip(320 * 65 * 4).any((v) => v != 0), isFalse);
      expect(data.any((v) => v != 0), isTrue);
    });

    testWidgets('a failed decode cannot paint a spotlight on the placeholder', (tester) async {
      const asset = EduBoardImageAsset(assetId: 'broken', width: 160, height: 90, mimeType: 'image/png');
      final provider = MemoryImage(Uint8List.fromList([1, 2, 3]));
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: SizedBox(
              width: 320,
              child: EduBoardImageStage(
                asset: asset,
                imageProvider: provider,
                activeSpotlight: const EduBoardImageSpotlight(x: 0, y: 0, width: 1, height: 1),
              ),
            ),
          ),
        ),
      );
      final before = tester.getSize(find.byType(EduBoardImageStage));
      await tester.runAsync(() async {
        await precacheImage(provider, tester.element(find.byType(EduBoardImageStage)), onError: (_, _) {});
      });
      await tester.pump();
      expect(find.byKey(const ValueKey('edu-board-image-missing-broken')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-board-image-spotlight-broken')), findsNothing);
      expect(tester.getSize(find.byType(EduBoardImageStage)), before);
      expect(tester.takeException(), isNull);
    });

    testWidgets('long attribution and caption fit in a narrow image card', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: SizedBox(
              width: 152,
              child: EduBoardImageStage(
                asset: EduBoardImageAsset(
                  assetId: 'small',
                  width: 2048,
                  height: 64,
                  mimeType: 'image/png',
                  caption: '全景',
                  sourceLabel: '教材与资料' * 30,
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('reserves identical aspect ratio for rendered image and missing placeholder at 360px on light & chalk', (
      tester,
    ) async {
      final png = _makeSyntheticPng(width: 320, height: 180);
      const asset = EduBoardImageAsset(
        assetId: 'img_stage_test_1',
        width: 320,
        height: 180,
        mimeType: 'image/png',
        caption: '实验装置示意',
        sourceLabel: '教材 P.18',
      );
      const spot = EduBoardImageSpotlight(x: 0.2, y: 0.2, width: 0.4, height: 0.4, label: '关键区');

      for (final chalk in [false, true]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: chalk ? buildDarkTheme() : buildLightTheme(),
            home: Scaffold(
              body: SizedBox(
                width: 360,
                child: EduBoardImageStage(
                  asset: asset,
                  imageBytes: png,
                  activeSpotlight: spot,
                  chalk: chalk,
                ),
              ),
            ),
          ),
        );
        await tester.runAsync(() async {
          await precacheImage(MemoryImage(png), tester.element(find.byType(EduBoardImageStage)));
        });
        await tester.pump();
        expect(tester.takeException(), isNull);
        final renderedBox = tester.getSize(find.byType(EduBoardImageStage));
        expect(find.byKey(const ValueKey('edu-board-image-img_stage_test_1')), findsOneWidget);
        expect(find.byKey(const ValueKey('edu-board-image-spotlight-img_stage_test_1')), findsOneWidget);

        // Missing-asset state preserves the exact same bounded geometry and skips spotlight painting.
        await tester.pumpWidget(
          MaterialApp(
            theme: chalk ? buildDarkTheme() : buildLightTheme(),
            home: Scaffold(
              body: SizedBox(
                width: 360,
                child: EduBoardImageStage(
                  asset: asset,
                  activeSpotlight: spot,
                  chalk: chalk,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('edu-board-image-missing-img_stage_test_1')), findsOneWidget);
        expect(find.byKey(const ValueKey('edu-board-image-spotlight-img_stage_test_1')), findsNothing);
        final missingBox = tester.getSize(find.byType(EduBoardImageStage));
        expect(missingBox.height, closeTo(renderedBox.height, 0.5));
      }
    });
  });

  group('Auto-focus & focal zoom pure-Dart geometry', () {
    test('auto-focus zooms dense A4 PDF lines past paper margins and clamps within viewport', () {
      const viewport = Size(360, 509);
      // Full text column on an A4 page (12% margins on each side).
      const lineSpot = EduBoardImageSpotlight(x: 0.12, y: 0.36, width: 0.76, height: 0.06);
      final lineTransform = computeEduImageAutoFocusTransform(
        viewportSize: viewport,
        imageWidth: 1440,
        imageHeight: 2036,
        spotlight: lineSpot,
      );
      expect(lineTransform.scale, greaterThan(1.15));
      expect(lineTransform.scale, lessThanOrEqualTo(3.2));
      expect(lineTransform.translation.dx, inInclusiveRange(viewport.width * (1 - lineTransform.scale), 0.0));
      expect(lineTransform.translation.dy, inInclusiveRange(viewport.height * (1 - lineTransform.scale), 0.0));

      // Narrow clause magnifies more strongly and centers smoothly.
      const clauseSpot = EduBoardImageSpotlight(x: 0.20, y: 0.65, width: 0.35, height: 0.08);
      final clauseTransform = computeEduImageAutoFocusTransform(
        viewportSize: viewport,
        imageWidth: 1440,
        imageHeight: 2036,
        spotlight: clauseSpot,
      );
      expect(clauseTransform.scale, closeTo(0.90 / 0.35, 0.05));
      expect(clauseTransform.translation.dy, lessThan(lineTransform.translation.dy));

      // Tiny phrase clamps cleanly at maxScale (3.2x).
      const tinySpot = EduBoardImageSpotlight(x: 0.42, y: 0.50, width: 0.08, height: 0.03);
      final tinyTransform = computeEduImageAutoFocusTransform(
        viewportSize: viewport,
        imageWidth: 1440,
        imageHeight: 2036,
        spotlight: tinySpot,
      );
      expect(tinyTransform.scale, closeTo(3.2, 1e-6));

      // Edge spotlight never pans outside [0, viewport].
      const cornerSpot = EduBoardImageSpotlight(x: 0.0, y: 0.0, width: 0.30, height: 0.20);
      final cornerTransform = computeEduImageAutoFocusTransform(
        viewportSize: viewport,
        imageWidth: 1440,
        imageHeight: 2036,
        spotlight: cornerSpot,
      );
      expect(cornerTransform.scale, greaterThan(2.5));
      expect(cornerTransform.translation.dx, closeTo(0.0, 1e-6));
      expect(cornerTransform.translation.dy, closeTo(0.0, 1e-6));

      // Whole-page or null spotlight returns identity.
      expect(
        computeEduImageAutoFocusTransform(
          viewportSize: viewport,
          imageWidth: 1440,
          imageHeight: 2036,
          spotlight: null,
        ),
        EduBoardImageViewportTransform.identity,
      );
      expect(
        computeEduImageAutoFocusTransform(
          viewportSize: viewport,
          imageWidth: 1440,
          imageHeight: 2036,
          spotlight: const EduBoardImageSpotlight(x: 0.02, y: 0.02, width: 0.96, height: 0.96),
        ),
        EduBoardImageViewportTransform.identity,
      );
    });

    test('focal zoom preserves the child point under the tap focal point and clamps bounds', () {
      const viewport = Size(360, 240);
      const focal = Offset(180, 120);
      final zoomed = computeEduImageFocalZoomTransform(
        viewportSize: viewport,
        current: EduBoardImageViewportTransform.identity,
        targetScale: 2.5,
        focalPoint: focal,
      );
      expect(zoomed.scale, closeTo(2.5, 1e-6));
      // Child point (180, 120) maps back to screen (180, 120): 2.5 * 180 + tx = 180 -> tx = -270.
      expect(zoomed.translation.dx, closeTo(-270.0, 1e-6));
      expect(zoomed.translation.dy, closeTo(-180.0, 1e-6));

      // Corner focal zoom clamps translation at 0.
      final cornerZoomed = computeEduImageFocalZoomTransform(
        viewportSize: viewport,
        current: EduBoardImageViewportTransform.identity,
        targetScale: 2.5,
        focalPoint: Offset.zero,
      );
      expect(cornerZoomed.translation, Offset.zero);
    });

    test('handles non-finite lerp inputs, off-image spotlights, letterboxed auto-focus, and minScale > 1', () {
      // Non-finite lerp t or endpoints never produce NaN/Infinity.
      const a = EduBoardImageViewportTransform(scale: 1.5, translation: Offset(-40, -20));
      const b = EduBoardImageViewportTransform(scale: 3.0, translation: Offset(-200, -120));
      final nanT = EduBoardImageViewportTransform.lerp(a, b, double.nan);
      expect(nanT.scale, closeTo(1.5, 1e-6));
      expect(nanT.translation, const Offset(-40, -20));
      final infT = EduBoardImageViewportTransform.lerp(a, b, double.infinity);
      expect(infT, b);
      final badEndpoints = EduBoardImageViewportTransform.lerp(
        const EduBoardImageViewportTransform(scale: double.nan, translation: Offset(double.infinity, double.nan)),
        b,
        0.5,
      );
      expect(badEndpoints.scale.isFinite, isTrue);
      expect(badEndpoints.translation.dx.isFinite, isTrue);
      expect(badEndpoints.translation.dy.isFinite, isTrue);

      // Directly constructed off-image spotlight returns identity instead of zooming void.
      const viewport = Size(320, 320);
      expect(
        computeEduImageAutoFocusTransform(
          viewportSize: viewport,
          imageWidth: 1600,
          imageHeight: 900,
          spotlight: const EduBoardImageSpotlight(x: 2.0, y: 2.0, width: 0.4, height: 0.4),
        ),
        EduBoardImageViewportTransform.identity,
      );

      // Non-finite minEffectiveZoom falls back cleanly and letterboxed 16:9 spotlight focuses inside fitted rect.
      final letterboxed = computeEduImageAutoFocusTransform(
        viewportSize: viewport,
        imageWidth: 1600,
        imageHeight: 900,
        spotlight: const EduBoardImageSpotlight(x: 0.25, y: 0.25, width: 0.30, height: 0.30),
        minEffectiveZoom: double.nan,
      );
      expect(letterboxed.scale, greaterThan(1.5));
      expect(letterboxed.translation.dx, inInclusiveRange(viewport.width * (1 - letterboxed.scale), 0.0));
      expect(letterboxed.translation.dy, inInclusiveRange(viewport.height * (1 - letterboxed.scale), 0.0));

      // minScale > 1.0 preserves minScale instead of collapsing to identity 1.0.
      final minEnforced = computeEduImageFocalZoomTransform(
        viewportSize: const Size(360, 240),
        current: const EduBoardImageViewportTransform(scale: 2.0, translation: Offset(-120, -80)),
        targetScale: 1.2,
        focalPoint: const Offset(180, 120),
        minScale: 1.5,
        maxScale: 4.0,
      );
      expect(minEnforced.scale, closeTo(1.5, 1e-6));

      // Chained non-identity focal zoom anchors exact child point under the tap focal point.
      const start = EduBoardImageViewportTransform(scale: 2.0, translation: Offset(-100, -60));
      const focal = Offset(160, 100);
      final chained = computeEduImageFocalZoomTransform(
        viewportSize: const Size(360, 240),
        current: start,
        targetScale: 3.0,
        focalPoint: focal,
      );
      final childPoint = Offset((focal.dx - start.translation.dx) / start.scale, (focal.dy - start.translation.dy) / start.scale);
      final screenAfter = Offset(
        childPoint.dx * chained.scale + chained.translation.dx,
        childPoint.dy * chained.scale + chained.translation.dy,
      );
      expect(screenAfter.dx, closeTo(focal.dx, 1e-6));
      expect(screenAfter.dy, closeTo(focal.dy, 1e-6));
    });
  });

  group('EduBoardImageStage interactive zoom & auto-focus', () {
    double readViewerScale(WidgetTester tester, String assetId) {
      final viewer = tester.widget<InteractiveViewer>(find.byKey(ValueKey('edu-board-image-viewer-$assetId')));
      return viewer.transformationController!.value.getMaxScaleOnAxis();
    }

    Offset readViewerTranslation(WidgetTester tester, String assetId) {
      final viewer = tester.widget<InteractiveViewer>(find.byKey(ValueKey('edu-board-image-viewer-$assetId')));
      final storage = viewer.transformationController!.value.storage;
      return Offset(storage[12], storage[13]);
    }

    Future<void> precachePng(WidgetTester tester, Uint8List png) async {
      await tester.runAsync(() async {
        await precacheImage(MemoryImage(png), tester.element(find.byType(EduBoardImageStage)));
      });
      await tester.pump();
    }

    testWidgets('auto-zooms onto newly written spotlights, glides on updates, and resets when cleared', (tester) async {
      final png = _makeSyntheticPng(width: 280, height: 400);
      const asset = EduBoardImageAsset(
        assetId: 'pdf_page_36',
        width: 1400,
        height: 2000,
        mimeType: 'image/png',
        caption: '《庄子集释》第 36 页',
      );
      const spotTop = EduBoardImageSpotlight(x: 0.15, y: 0.15, width: 0.35, height: 0.08, label: '前句');
      const spotBottom = EduBoardImageSpotlight(x: 0.45, y: 0.72, width: 0.35, height: 0.08, label: '后句');

      Widget buildHost({EduBoardImageSpotlight? spotlight, bool reducedMotion = false}) => MaterialApp(
        theme: buildLightTheme(),
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reducedMotion),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: EduBoardImageStage(
                  asset: asset,
                  imageBytes: png,
                  activeSpotlight: spotlight,
                ),
              ),
            ),
          ),
        ),
      );

      // Starts unzoomed when no spotlight is active.
      await tester.pumpWidget(buildHost(spotlight: null));
      await precachePng(tester, png);
      expect(readViewerScale(tester, asset.assetId), closeTo(1.0, 0.01));

      // Writing first spotlight triggers auto-zoom to frame it cleanly.
      await tester.pumpWidget(buildHost(spotlight: spotTop));
      await tester.pumpAndSettle();
      final scale1 = readViewerScale(tester, asset.assetId);
      final trans1 = readViewerTranslation(tester, asset.assetId);
      expect(scale1, greaterThan(2.0));

      // Writing a new spotlight lower on the page glides smoothly through intermediate frames before settling.
      await tester.pumpWidget(buildHost(spotlight: spotBottom));
      await tester.pump(const Duration(milliseconds: 120));
      final midTrans = readViewerTranslation(tester, asset.assetId);
      await tester.pumpAndSettle();
      final trans2 = readViewerTranslation(tester, asset.assetId);
      expect(readViewerScale(tester, asset.assetId), greaterThan(2.0));
      expect(trans2.dy, lessThan(trans1.dy - 40));
      expect(midTrans.dy, lessThan(trans1.dy - 5));
      expect(midTrans.dy, greaterThan(trans2.dy + 5));

      // Clearing spotlight smoothly returns to 1.0x full-page view.
      await tester.pumpWidget(buildHost(spotlight: null));
      await tester.pumpAndSettle();
      expect(readViewerScale(tester, asset.assetId), closeTo(1.0, 0.01));
      expect(readViewerTranslation(tester, asset.assetId).distance, lessThan(1.0));

      // Reduced motion jumps instantly on the very next frame.
      await tester.pumpWidget(buildHost(spotlight: spotTop, reducedMotion: true));
      await tester.pump();
      expect(readViewerScale(tester, asset.assetId), greaterThan(2.0));
      expect(tester.takeException(), isNull);
    });

    testWidgets('lightbox retires with its asset without dismissing a newer dialog', (tester) async {
      final png = _makeSyntheticPng();
      final page = ValueNotifier<String?>('first');
      addTearDown(page.dispose);
      await tester.pumpWidget(MaterialApp(
        theme: buildLightTheme(),
        home: Scaffold(
          body: ValueListenableBuilder<String?>(
            valueListenable: page,
            builder: (_, id, _) => id == null
                ? const Text('closed')
                : EduBoardImageStage(
                    asset: EduBoardImageAsset(assetId: id, width: 160, height: 90, mimeType: 'image/png'),
                    imageBytes: png,
                  ),
          ),
        ),
      ));
      await precachePng(tester, png);
      await tester.tap(find.byKey(const ValueKey('edu-board-image-fullscreen-first')));
      await tester.pumpAndSettle();
      final first = find.byKey(const ValueKey('edu-board-lightbox-first'));
      expect(first, findsOneWidget);
      page.value = 'second';
      await tester.pumpAndSettle();
      expect(first, findsNothing);

      await tester.tap(find.byKey(const ValueKey('edu-board-image-fullscreen-second')));
      await tester.pumpAndSettle();
      final second = find.byKey(const ValueKey('edu-board-lightbox-second'));
      final context = tester.element(second);
      showDialog<void>(context: context, builder: (_) => const AlertDialog(title: Text('new dialog')));
      await tester.pumpAndSettle();
      page.value = null;
      await tester.pumpAndSettle();
      expect(find.text('new dialog'), findsOneWidget);
      Navigator.of(tester.element(find.text('new dialog'))).pop();
      await tester.pumpAndSettle();
      expect(second, findsNothing);
      expect(find.text('closed'), findsOneWidget);
    });

    testWidgets('same-size page focuses when its image arrives after the spotlight', (tester) async {
      final png = _makeSyntheticPng(width: 280, height: 400);
      const spot = EduBoardImageSpotlight(x: 0.45, y: 0.78, width: 0.30, height: 0.08);
      Widget page(String id, Uint8List? bytes) => MaterialApp(
        theme: buildLightTheme(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: EduBoardImageStage(
                asset: EduBoardImageAsset(assetId: id, width: 1400, height: 2000, mimeType: 'image/png'),
                imageBytes: bytes,
                activeSpotlight: spot,
              ),
            ),
          ),
        ),
      );

      await tester.pumpWidget(page('first', png));
      await precachePng(tester, png);
      await tester.pumpAndSettle();
      final scale = readViewerScale(tester, 'first');
      final offset = readViewerTranslation(tester, 'first');
      expect(scale, greaterThan(2.5));
      expect(offset.dy, lessThan(0));

      await tester.pumpWidget(page('second', null));
      expect(find.byType(InteractiveViewer), findsNothing);
      await tester.pumpWidget(page('second', png));
      await tester.pumpAndSettle();
      expect(readViewerScale(tester, 'second'), closeTo(scale, 0.01));
      expect(readViewerTranslation(tester, 'second'), offset);
    });

    testWidgets('preserves manual user zoom when new spotlight arrives and refocuses on tap', (tester) async {
      final png = _makeSyntheticPng(width: 280, height: 400);
      const asset = EduBoardImageAsset(
        assetId: 'pdf_manual_guard',
        width: 1400,
        height: 2000,
        mimeType: 'image/png',
      );
      const spot1 = EduBoardImageSpotlight(x: 0.15, y: 0.20, width: 0.40, height: 0.08, label: '第一处');
      const spot2 = EduBoardImageSpotlight(x: 0.45, y: 0.78, width: 0.30, height: 0.08, label: '新批注');

      Widget buildHost(EduBoardImageSpotlight? spotlight, {EduBoardImageAsset? overrideAsset}) => MaterialApp(
        theme: buildLightTheme(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: EduBoardImageStage(
                asset: overrideAsset ?? asset,
                imageBytes: png,
                activeSpotlight: spotlight,
              ),
            ),
          ),
        ),
      );

      await tester.pumpWidget(buildHost(spot1));
      await precachePng(tester, png);
      await tester.pumpAndSettle();
      expect(readViewerScale(tester, asset.assetId), greaterThan(1.8));

      // User manually resets to 100% full page to inspect context.
      await tester.tap(find.byKey(ValueKey('edu-board-image-zoom-reset-${asset.assetId}')));
      await tester.pumpAndSettle();
      expect(readViewerScale(tester, asset.assetId), closeTo(1.0, 0.02));
      expect(find.text('回到聚焦'), findsOneWidget);

      // A new spotlight arrives while detached -> does NOT yank user's 100% view; shows '聚焦新内容'.
      await tester.pumpWidget(buildHost(spot2));
      await tester.pumpAndSettle();
      expect(readViewerScale(tester, asset.assetId), closeTo(1.0, 0.02));
      expect(find.text('聚焦新内容'), findsOneWidget);

      // Tapping the refocus pill smoothly zooms right onto spot2.
      await tester.tap(find.byKey(ValueKey('edu-board-image-refocus-${asset.assetId}')));
      await tester.pumpAndSettle();
      expect(readViewerScale(tester, asset.assetId), greaterThan(2.5));
      expect(find.byKey(ValueKey('edu-board-image-refocus-${asset.assetId}')), findsNothing);

      // A brand-new PDF page replaces the asset and resets detachment cleanly.
      await tester.tap(find.byKey(ValueKey('edu-board-image-zoom-reset-${asset.assetId}')));
      await tester.pumpAndSettle();
      const nextAsset = EduBoardImageAsset(
        assetId: 'pdf_page_37',
        width: 1400,
        height: 2000,
        mimeType: 'image/png',
      );
      await tester.pumpWidget(buildHost(spot2, overrideAsset: nextAsset));
      await precachePng(tester, png);
      await tester.pumpAndSettle();
      expect(readViewerScale(tester, nextAsset.assetId), greaterThan(2.5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('supports double-tap zoom, toolbar +/- controls, fullscreen lightbox, and conditional board lock', (
      tester,
    ) async {
      final png = _makeSyntheticPng(width: 320, height: 220);
      const asset = EduBoardImageAsset(
        assetId: 'pdf_gesture_lock',
        width: 1600,
        height: 1100,
        mimeType: 'image/png',
        caption: '例题原图',
      );
      const spot = EduBoardImageSpotlight(x: 0.25, y: 0.25, width: 0.30, height: 0.20, label: '关键区');

      final lockEvents = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: Center(
              child: EduBoardGestureLock(
                stepId: 's1',
                onLockChanged: lockEvents.add,
                child: SizedBox(
                  width: 340,
                  child: EduBoardImageStage(
                    asset: asset,
                    imageBytes: png,
                    activeSpotlight: spot,
                    autoFocusSpotlight: false,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await precachePng(tester, png);
      expect(readViewerScale(tester, asset.assetId), closeTo(1.0, 0.01));

      // At 1.0x overview, touching the image does NOT lock the parent whiteboard canvas.
      final viewerCenter = tester.getCenter(find.byKey(ValueKey('edu-board-image-viewer-${asset.assetId}')));
      final g1 = await tester.startGesture(viewerCenter);
      await tester.pump();
      expect(lockEvents, isEmpty);
      await g1.up();
      await tester.pump();

      // Double-tap zooms in to ~2.4x.
      await tester.tapAt(viewerCenter);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(viewerCenter);
      await tester.pumpAndSettle();
      expect(readViewerScale(tester, asset.assetId), greaterThan(2.1));

      // While zoomed in (> 1.01x), dragging the PDF engages and cleanly releases the board canvas lock.
      lockEvents.clear();
      final beforePan = readViewerTranslation(tester, asset.assetId);
      final g2 = await tester.startGesture(viewerCenter);
      await tester.pump();
      expect(lockEvents, [true]);
      await g2.moveBy(const Offset(-40, -25));
      await tester.pump();
      await g2.moveBy(const Offset(-20, -15));
      await tester.pump();
      final afterPan = readViewerTranslation(tester, asset.assetId);
      expect(afterPan.dx, lessThan(beforePan.dx));
      expect(afterPan.dy, lessThan(beforePan.dy));
      await g2.up();
      await tester.pump();
      expect(lockEvents, [true, false]);

      // Toolbar zoom-in / zoom-out step cleanly in both directions without collapsing to 1.0x.
      final beforeZoomIn = readViewerScale(tester, asset.assetId);
      await tester.tap(find.byKey(ValueKey('edu-board-image-zoom-in-${asset.assetId}')));
      await tester.pumpAndSettle();
      final afterZoomIn = readViewerScale(tester, asset.assetId);
      expect(afterZoomIn, greaterThan(beforeZoomIn + 0.3));

      await tester.tap(find.byKey(ValueKey('edu-board-image-zoom-out-${asset.assetId}')));
      await tester.pumpAndSettle();
      final afterZoomOut = readViewerScale(tester, asset.assetId);
      expect(afterZoomOut, lessThan(afterZoomIn - 0.3));
      expect(afterZoomOut, greaterThan(1.0));
      expect(afterZoomOut, closeTo(beforeZoomIn, 0.08));

      // Fullscreen lightbox opens, zooms, and closes cleanly.
      await tester.tap(find.byKey(ValueKey('edu-board-image-fullscreen-${asset.assetId}')));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('edu-board-lightbox-${asset.assetId}')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu-board-lightbox-zoom-in')));
      await tester.pumpAndSettle();
      final lbViewer = tester.widget<InteractiveViewer>(find.byKey(const ValueKey('edu-board-lightbox-viewer')));
      expect(lbViewer.transformationController!.value.getMaxScaleOnAxis(), greaterThan(1.2));
      await tester.tap(find.byKey(const ValueKey('edu-board-lightbox-close')));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('edu-board-lightbox-${asset.assetId}')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('cross-aspect-ratio asset switch measures new viewport before auto-focusing', (tester) async {
      final portraitPng = _makeSyntheticPng(width: 140, height: 200);
      final landscapePng = _makeSyntheticPng(width: 240, height: 120);
      const portraitAsset = EduBoardImageAsset(
        assetId: 'page_portrait',
        width: 1400,
        height: 2000,
        mimeType: 'image/png',
      );
      const landscapeAsset = EduBoardImageAsset(
        assetId: 'page_landscape',
        width: 2400,
        height: 1200,
        mimeType: 'image/png',
      );
      const spot = EduBoardImageSpotlight(x: 0.62, y: 0.68, width: 0.28, height: 0.22);

      Widget buildHost(EduBoardImageAsset asset, Uint8List bytes) => MaterialApp(
        theme: buildLightTheme(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: EduBoardImageStage(
                asset: asset,
                imageBytes: bytes,
                activeSpotlight: spot,
              ),
            ),
          ),
        ),
      );

      await tester.pumpWidget(buildHost(portraitAsset, portraitPng));
      await precachePng(tester, portraitPng);
      await tester.pumpAndSettle();
      final portraitViewport = tester.getSize(find.byKey(const ValueKey('edu-board-image-viewer-page_portrait')));

      await tester.pumpWidget(buildHost(landscapeAsset, landscapePng));
      await precachePng(tester, landscapePng);
      await tester.pumpAndSettle();
      final landscapeViewport = tester.getSize(find.byKey(const ValueKey('edu-board-image-viewer-page_landscape')));
      expect(landscapeViewport.height, lessThan(portraitViewport.height * 0.6));

      final expected = computeEduImageAutoFocusTransform(
        viewportSize: landscapeViewport,
        imageWidth: landscapeAsset.width.toDouble(),
        imageHeight: landscapeAsset.height.toDouble(),
        spotlight: spot,
        minScale: 1.0,
        maxScale: 3.2,
      );
      final actualScale = readViewerScale(tester, landscapeAsset.assetId);
      final actualTrans = readViewerTranslation(tester, landscapeAsset.assetId);
      expect(actualScale, closeTo(expected.scale, 0.02));
      expect(actualTrans.dx, closeTo(expected.translation.dx, 1.0));
      expect(actualTrans.dy, closeTo(expected.translation.dy, 1.0));
      expect(actualTrans.dy, inInclusiveRange(landscapeViewport.height * (1 - actualScale) - 0.5, 0.5));
    });

    testWidgets('same-asset async arrival, decode failure reset, and recovery re-focus cleanly', (tester) async {
      final validPng = _makeSyntheticPng(width: 280, height: 400);
      final brokenProvider = MemoryImage(Uint8List.fromList([1, 2, 3, 4]));
      const asset = EduBoardImageAsset(
        assetId: 'same_asset_async',
        width: 1400,
        height: 2000,
        mimeType: 'image/png',
      );
      const spot = EduBoardImageSpotlight(x: 0.40, y: 0.70, width: 0.30, height: 0.08);

      Widget buildHost({Uint8List? bytes, ImageProvider? provider}) => MaterialApp(
        theme: buildLightTheme(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: EduBoardImageStage(
                asset: asset,
                imageBytes: bytes,
                imageProvider: provider,
                activeSpotlight: spot,
              ),
            ),
          ),
        ),
      );

      // Missing initially -> placeholder only.
      await tester.pumpWidget(buildHost());
      expect(find.byKey(const ValueKey('edu-board-image-missing-same_asset_async')), findsOneWidget);

      // Bytes arrive for the same asset -> auto-focuses onto spotlight.
      await tester.pumpWidget(buildHost(bytes: validPng));
      await precachePng(tester, validPng);
      await tester.pumpAndSettle();
      expect(readViewerScale(tester, asset.assetId), greaterThan(2.5));

      // Provider becomes corrupt -> placeholder shown, controls hidden, zoom reset.
      await tester.pumpWidget(buildHost(provider: brokenProvider));
      await tester.runAsync(() async {
        await precacheImage(brokenProvider, tester.element(find.byType(EduBoardImageStage)), onError: (_, _) {});
      });
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-image-missing-same_asset_async')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-board-image-viewer-same_asset_async')), findsNothing);

      // Valid bytes recover -> auto-focuses onto spotlight again.
      await tester.pumpWidget(buildHost(bytes: validPng));
      await precachePng(tester, validPng);
      await tester.pumpAndSettle();
      expect(readViewerScale(tester, asset.assetId), greaterThan(2.5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('releases gesture lock on stepId:null removal and engages lock on 2-finger pinch from 1.0x', (
      tester,
    ) async {
      final png = _makeSyntheticPng(width: 320, height: 220);
      const asset = EduBoardImageAsset(
        assetId: 'pinch_lock_test',
        width: 1600,
        height: 1100,
        mimeType: 'image/png',
      );
      final lockEvents = <bool>[];
      final contactPhases = <EduBoardContactPhase>[];
      final wrapLock = ValueNotifier<bool>(true);
      addTearDown(wrapLock.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: Center(
              child: ValueListenableBuilder<bool>(
                valueListenable: wrapLock,
                builder: (_, wrapped, child) => wrapped
                    ? EduBoardGestureLock(
                        stepId: null,
                        onLockChanged: lockEvents.add,
                        onContact: (_, phase) => contactPhases.add(phase),
                        child: child!,
                      )
                    : child!,
                child: SizedBox(
                  width: 340,
                  child: EduBoardImageStage(
                    asset: asset,
                    imageBytes: png,
                    autoFocusSpotlight: false,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await precachePng(tester, png);

      final center = tester.getCenter(find.byKey(ValueKey('edu-board-image-viewer-${asset.assetId}')));

      // At 1.0x, single finger does not lock; second finger immediately locks both pointers and releases on lift.
      final p1 = await tester.startGesture(center + const Offset(-25, 0));
      await tester.pump();
      expect(lockEvents, isEmpty);

      final p2 = await tester.startGesture(center + const Offset(25, 0));
      await tester.pump();
      expect(lockEvents, [true]);
      expect(contactPhases.where((p) => p == EduBoardContactPhase.down).length, 2);

      await p1.moveBy(const Offset(-30, 0));
      await p2.moveBy(const Offset(30, 0));
      await tester.pump();

      await p2.up();
      await tester.pump();
      expect(lockEvents, [true]);

      await p1.up();
      await tester.pump();
      expect(lockEvents, [true, false]);
      expect(contactPhases.where((p) => p == EduBoardContactPhase.up).length, 2);

      // Zoom in and verify removing EduBoardGestureLock(stepId: null) mid-drag cancels and unlocks cleanly.
      await tester.tap(find.byKey(ValueKey('edu-board-image-zoom-in-${asset.assetId}')));
      await tester.pumpAndSettle();
      expect(readViewerScale(tester, asset.assetId), greaterThan(1.2));

      lockEvents.clear();
      contactPhases.clear();
      final drag = await tester.startGesture(center);
      await tester.pump();
      expect(lockEvents, [true]);
      expect(contactPhases, [EduBoardContactPhase.down]);

      wrapLock.value = false;
      await tester.pump();
      expect(lockEvents, [true, false]);
      expect(contactPhases, [EduBoardContactPhase.down, EduBoardContactPhase.cancel]);

      await drag.up();
      await tester.pump(const Duration(milliseconds: 350));
      expect(lockEvents, [true, false]);
    });

    testWidgets('lightbox syncs live spotlights, clamps on resize, honors 48dp targets, and dismisses via backdrop/Esc', (
      tester,
    ) async {
      final png = _makeSyntheticPng(width: 280, height: 400);
      const asset = EduBoardImageAsset(
        assetId: 'lightbox_live_sync',
        width: 1400,
        height: 2000,
        mimeType: 'image/png',
        caption: '例题扫描页',
      );
      const spotTop = EduBoardImageSpotlight(x: 0.15, y: 0.12, width: 0.35, height: 0.08, label: '上段');
      const spotBottom = EduBoardImageSpotlight(x: 0.45, y: 0.78, width: 0.35, height: 0.08, label: '下段');
      final spotlight = ValueNotifier<EduBoardImageSpotlight?>(spotTop);
      addTearDown(spotlight.dispose);

      tester.view.physicalSize = const Size(900, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: ValueListenableBuilder<EduBoardImageSpotlight?>(
                  valueListenable: spotlight,
                  builder: (_, active, _) => EduBoardImageStage(
                    asset: asset,
                    imageBytes: png,
                    activeSpotlight: active,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await precachePng(tester, png);
      await tester.pumpAndSettle();

      // Rapid double-tap on fullscreen opens only one lightbox route.
      final fsButton = find.byKey(const ValueKey('edu-board-image-fullscreen-lightbox_live_sync'));
      await tester.tap(fsButton);
      await tester.pump(const Duration(milliseconds: 30));
      await tester.tap(fsButton, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-lightbox-lightbox_live_sync')), findsOneWidget);

      // Verify accessible >=48dp touch targets on all lightbox controls.
      for (final key in const [
        ValueKey('edu-board-lightbox-zoom-out'),
        ValueKey('edu-board-lightbox-reset'),
        ValueKey('edu-board-lightbox-zoom-in'),
        ValueKey('edu-board-lightbox-refocus'),
        ValueKey('edu-board-lightbox-close'),
      ]) {
        final size = tester.getSize(find.byKey(key));
        expect(size.height, greaterThanOrEqualTo(48.0), reason: 'target $key height should be >= 48dp');
        expect(size.width, greaterThanOrEqualTo(48.0), reason: 'target $key width should be >= 48dp');
      }

      InteractiveViewer readLbViewer() =>
          tester.widget<InteractiveViewer>(find.byKey(const ValueKey('edu-board-lightbox-viewer')));
      double readLbScale() => readLbViewer().transformationController!.value.getMaxScaleOnAxis();
      Offset readLbTrans() {
        final s = readLbViewer().transformationController!.value.storage;
        return Offset(s[12], s[13]);
      }

      // Live spotlight update glides open lightbox onto spotBottom.
      final transTop = readLbTrans();
      expect(readLbScale(), greaterThan(1.5));
      spotlight.value = spotBottom;
      await tester.pumpAndSettle();
      final transBottom = readLbTrans();
      expect(transBottom.dy, lessThan(transTop.dy - 40));

      // Zoom in further, pan near edge, then shrink viewport -> translation clamps cleanly inside new bounds.
      await tester.tap(find.byKey(const ValueKey('edu-board-lightbox-zoom-in')));
      await tester.pumpAndSettle();
      final zoomedScale = readLbScale();
      expect(zoomedScale, greaterThan(2.0));
      tester.view.physicalSize = const Size(420, 640);
      await tester.pumpAndSettle();
      final shrunkSize = tester.getSize(find.byKey(const ValueKey('edu-board-lightbox-viewer')));
      final clampedScale = readLbScale();
      final clampedTrans = readLbTrans();
      expect(clampedTrans.dx, inInclusiveRange(shrunkSize.width * (1 - clampedScale) - 1.0, 1.0));
      expect(clampedTrans.dy, inInclusiveRange(shrunkSize.height * (1 - clampedScale) - 1.0, 1.0));

      // Zoom out, reset to 100%, refocus, double-tap out, then dismiss via dark backdrop tap.
      await tester.tap(find.byKey(const ValueKey('edu-board-lightbox-zoom-out')));
      await tester.pumpAndSettle();
      expect(readLbScale(), lessThan(clampedScale));

      await tester.tap(find.byKey(const ValueKey('edu-board-lightbox-reset')));
      await tester.pumpAndSettle();
      expect(readLbScale(), closeTo(1.0, 0.02));

      await tester.tap(find.byKey(const ValueKey('edu-board-lightbox-refocus')));
      await tester.pumpAndSettle();
      expect(readLbScale(), greaterThan(1.5));

      final lbCenter = tester.getCenter(find.byKey(const ValueKey('edu-board-lightbox-viewer')));
      await tester.tapAt(lbCenter);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(lbCenter);
      await tester.pumpAndSettle();
      expect(readLbScale(), closeTo(1.0, 0.02));

      // Tap dark backdrop outside the bottom pill -> dismisses lightbox.
      await tester.tapAt(const Offset(16, 610));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-lightbox-lightbox_live_sync')), findsNothing);

      // Re-open and dismiss with Escape key.
      await tester.tap(fsButton);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-lightbox-lightbox_live_sync')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-lightbox-lightbox_live_sync')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('guards enableInteractiveZoom:false, invalid maxZoom, and double-tap-out re-arming', (tester) async {
      final png = _makeSyntheticPng(width: 280, height: 400);
      const asset = EduBoardImageAsset(
        assetId: 'guard_edges',
        width: 1400,
        height: 2000,
        mimeType: 'image/png',
      );
      const spot = EduBoardImageSpotlight(x: 0.20, y: 0.20, width: 0.30, height: 0.08);

      // enableInteractiveZoom:false never mounts InteractiveViewer and keeps spotlight viewportScale == 1.0.
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: EduBoardImageStage(
                  asset: asset,
                  imageBytes: png,
                  activeSpotlight: spot,
                  enableInteractiveZoom: false,
                  maxZoom: 0.5,
                ),
              ),
            ),
          ),
        ),
      );
      await precachePng(tester, png);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-image-viewer-guard_edges')), findsNothing);
      final paint = tester.widget<CustomPaint>(find.byKey(const ValueKey('edu-board-image-spotlight-guard_edges')));
      expect((paint.foregroundPainter! as EduBoardImageSpotlightPainter).viewportScale, closeTo(1.0, 1e-6));

      // Invalid maxZoom (NaN / < 1.0) does not throw even with enableInteractiveZoom:true.
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: EduBoardImageStage(
                  asset: asset,
                  imageBytes: png,
                  activeSpotlight: null,
                  maxZoom: double.nan,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(readViewerScale(tester, asset.assetId), closeTo(1.0, 0.01));
      expect(tester.takeException(), isNull);

      // Double-tap zoom in then double-tap back out when activeSpotlight == null re-arms auto-focus.
      Widget buildReArm(EduBoardImageSpotlight? active) => MaterialApp(
        theme: buildLightTheme(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 300,
              child: EduBoardImageStage(
                asset: asset,
                imageBytes: png,
                activeSpotlight: active,
              ),
            ),
          ),
        ),
      );

      await tester.pumpWidget(buildReArm(null));
      await tester.pumpAndSettle();
      final center = tester.getCenter(find.byKey(const ValueKey('edu-board-image-viewer-guard_edges')));
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      expect(readViewerScale(tester, asset.assetId), greaterThan(2.0));

      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      expect(readViewerScale(tester, asset.assetId), closeTo(1.0, 0.02));

      // New spotlight arrives -> auto-focus engages cleanly instead of staying detached.
      await tester.pumpWidget(buildReArm(spot));
      await tester.pumpAndSettle();
      expect(readViewerScale(tester, asset.assetId), greaterThan(2.0));
    });

    testWidgets('separates image vs button semantics, renders English l10n, and keeps compact new-focus tooltip', (
      tester,
    ) async {
      final semanticsHandle = tester.ensureSemantics();
      try {
        final png = _makeSyntheticPng(width: 280, height: 400);
        const asset = EduBoardImageAsset(
          assetId: 'l10n_a11y_stage',
          width: 1400,
          height: 2000,
          mimeType: 'image/png',
        );
        const spot1 = EduBoardImageSpotlight(x: 0.15, y: 0.20, width: 0.35, height: 0.08);
        const spot2 = EduBoardImageSpotlight(x: 0.45, y: 0.72, width: 0.35, height: 0.08);

        Widget buildEnHost({
          required double width,
          Uint8List? bytes,
          EduBoardImageSpotlight? spot,
        }) => MaterialApp(
          locale: AppLocale.en,
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          theme: buildLightTheme(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: EduBoardImageStage(
                  asset: asset,
                  imageBytes: bytes,
                  activeSpotlight: spot,
                ),
              ),
            ),
          ),
        );

        // Missing placeholder renders English l10n.
        await tester.pumpWidget(buildEnHost(width: 300, bytes: null, spot: null));
        expect(find.text('Local image unavailable'), findsOneWidget);

        // Rendered English stage exposes separate button semantics and English tooltips/labels.
        await tester.pumpWidget(buildEnHost(width: 320, bytes: png, spot: spot1));
        await precachePng(tester, png);
        await tester.pumpAndSettle();

        final zoomInSem = tester.getSemantics(find.byKey(const ValueKey('edu-board-image-zoom-in-l10n_a11y_stage')));
        expect(zoomInSem.label, contains('Zoom in'));
        expect(zoomInSem.flagsCollection.isButton, isTrue);
        expect(zoomInSem.flagsCollection.isImage, isFalse);

        final resetSem = tester.getSemantics(find.byKey(const ValueKey('edu-board-image-zoom-reset-l10n_a11y_stage')));
        expect(resetSem.label, contains('Reset zoom'));
        expect(resetSem.flagsCollection.isButton, isTrue);
        expect(resetSem.flagsCollection.isEnabled, ui.Tristate.isTrue);

        // Reset to 100% -> shows English 'Refocus' and disables zoom-out semantically; new spotlight -> 'Focus new area'.
        await tester.tap(find.byKey(const ValueKey('edu-board-image-zoom-reset-l10n_a11y_stage')));
        await tester.pumpAndSettle();
        expect(find.text('Refocus'), findsOneWidget);
        final disabledOutSem = tester.getSemantics(
          find.byKey(const ValueKey('edu-board-image-zoom-out-l10n_a11y_stage')),
        );
        expect(disabledOutSem.flagsCollection.isEnabled, ui.Tristate.isFalse);

        await tester.pumpWidget(buildEnHost(width: 320, bytes: png, spot: spot2));
        await tester.pumpAndSettle();
        expect(find.text('Focus new area'), findsOneWidget);

        // Open lightbox -> renders English fallback title, 'Focus highlight', and 'Close' tooltip.
        await tester.tap(find.byKey(const ValueKey('edu-board-image-fullscreen-l10n_a11y_stage')));
        await tester.pumpAndSettle();
        expect(find.text('Image preview'), findsOneWidget);
        expect(find.text('Focus highlight'), findsOneWidget);
        final closeBtn = tester.widget<IconButton>(find.byKey(const ValueKey('edu-board-lightbox-close')));
        expect(closeBtn.tooltip, 'Close');
        await tester.tap(find.byKey(const ValueKey('edu-board-lightbox-close')));
        await tester.pumpAndSettle();

        // Compact card (<220px) preserves 'Focus new area' tooltip on inline refocus button.
        await tester.pumpWidget(buildEnHost(width: 180, bytes: png, spot: spot2));
        await tester.pumpAndSettle();
        final compactRefocusSem = tester.getSemantics(
          find.byKey(const ValueKey('edu-board-image-refocus-l10n_a11y_stage')),
        );
        expect(compactRefocusSem.label, 'Focus new area');
        expect(compactRefocusSem.flagsCollection.isButton, isTrue);
        expect(tester.takeException(), isNull);
      } finally {
        semanticsHandle.dispose();
      }
    });

    testWidgets('anchors off-center double-tap, detaches on manual pan, handles 320dp@1.3x, and guards lightbox decode error', (
      tester,
    ) async {
      final png = _makeSyntheticPng(width: 320, height: 220);
      final corruptProvider = MemoryImage(Uint8List.fromList([0, 1, 2, 3]));
      const asset = EduBoardImageAsset(
        assetId: 'focal_pan_overflow',
        width: 1600,
        height: 1100,
        mimeType: 'image/png',
        caption: 'Long textbook figure caption for narrow mobile check',
        sourceLabel: 'Chapter 4 · Page 112',
      );
      const spot1 = EduBoardImageSpotlight(x: 0.12, y: 0.15, width: 0.28, height: 0.20, label: 'Region A');
      const spot2 = EduBoardImageSpotlight(x: 0.58, y: 0.65, width: 0.28, height: 0.20, label: 'Region B');

      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final spotNotifier = ValueNotifier<EduBoardImageSpotlight?>(null);
      addTearDown(spotNotifier.dispose);

      await tester.pumpWidget(
        MaterialApp(
          locale: AppLocale.en,
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          theme: buildLightTheme(),
          home: MediaQuery(
            data: const MediaQueryData(size: Size(320, 640), textScaler: TextScaler.linear(1.3)),
            child: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(8),
                child: ValueListenableBuilder<EduBoardImageSpotlight?>(
                  valueListenable: spotNotifier,
                  builder: (_, active, _) => EduBoardImageStage(
                    asset: asset,
                    imageBytes: png,
                    activeSpotlight: active,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await precachePng(tester, png);
      await tester.pumpAndSettle();

      // Double-tap an off-center point in the lower-right quadrant -> anchors that point (not viewport center).
      final viewerFinder = find.byKey(const ValueKey('edu-board-image-viewer-focal_pan_overflow'));
      final rect = tester.getRect(viewerFinder);
      final offCenterLocal = Offset(rect.width * 0.80, rect.height * 0.78);
      final offCenterGlobal = rect.topLeft + offCenterLocal;
      await tester.tapAt(offCenterGlobal);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(offCenterGlobal);
      await tester.pumpAndSettle();

      final expectedOffCenter = computeEduImageFocalZoomTransform(
        viewportSize: rect.size,
        current: EduBoardImageViewportTransform.identity,
        targetScale: 2.4,
        focalPoint: offCenterLocal,
      );
      final centerTransform = computeEduImageFocalZoomTransform(
        viewportSize: rect.size,
        current: EduBoardImageViewportTransform.identity,
        targetScale: 2.4,
        focalPoint: Offset(rect.width * 0.5, rect.height * 0.5),
      );
      final actualTrans = readViewerTranslation(tester, asset.assetId);
      expect(readViewerScale(tester, asset.assetId), closeTo(expectedOffCenter.scale, 0.05));
      expect(actualTrans.dx, closeTo(expectedOffCenter.translation.dx, 3.0));
      expect(actualTrans.dy, closeTo(expectedOffCenter.translation.dy, 3.0));
      expect((actualTrans - centerTransform.translation).distance, greaterThan(40.0));

      // Double-tap back to 1.0x, then verify auto-focus + manual drag detachment via _onInteractionStart.
      await tester.tapAt(offCenterGlobal);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(offCenterGlobal);
      await tester.pumpAndSettle();
      spotNotifier.value = spot1;
      await tester.pumpAndSettle();
      expect(readViewerScale(tester, asset.assetId), greaterThan(1.8));

      final drag = await tester.startGesture(rect.center);
      await drag.moveBy(const Offset(-28, -18));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(find.text('Refocus'), findsOneWidget);

      final afterManualPan = readViewerTranslation(tester, asset.assetId);
      spotNotifier.value = spot2;
      await tester.pumpAndSettle();
      expect(find.text('Focus new area'), findsOneWidget);
      expect(readViewerTranslation(tester, asset.assetId), equals(afterManualPan));

      // Open fullscreen lightbox at 320dp @ 1.3x -> zero RenderFlex overflow.
      await tester.tap(find.byKey(const ValueKey('edu-board-image-fullscreen-focal_pan_overflow')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-lightbox-focal_pan_overflow')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('edu-board-lightbox-close')));
      await tester.pumpAndSettle();

      // Direct lightbox with corrupt provider hides zoom/refocus controls and dismisses on tap cleanly.
      final hostContext = tester.element(find.byType(EduBoardImageStage));
      showEduBoardImageLightbox(
        hostContext,
        asset: asset,
        imageProvider: corruptProvider,
        activeSpotlight: spot2,
      );
      await tester.runAsync(() async {
        await precacheImage(corruptProvider, hostContext, onError: (_, _) {});
      });
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-image-missing-focal_pan_overflow')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-board-lightbox-zoom-in')), findsNothing);
      expect(find.byKey(const ValueKey('edu-board-lightbox-refocus')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('edu-board-image-missing-focal_pan_overflow')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edu-board-lightbox-focal_pan_overflow')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
