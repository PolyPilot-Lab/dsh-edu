import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dsh_app/board/edu_board_image_asset.dart';
import 'package:dsh_app/edu/edu_board_asset_store.dart';
import 'package:dsh_app/ui/board/edu_board_image_stage.dart';
import 'package:dsh_app/ui/board/edu_board_interaction.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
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

      // Writing a new spotlight lower on the page shifts translation downward.
      await tester.pumpWidget(buildHost(spotlight: spotBottom));
      await tester.pumpAndSettle();
      final trans2 = readViewerTranslation(tester, asset.assetId);
      expect(readViewerScale(tester, asset.assetId), greaterThan(2.0));
      expect(trans2.dy, lessThan(trans1.dy - 40));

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

      // Toolbar zoom-in / zoom-out work cleanly.
      final beforeZoomIn = readViewerScale(tester, asset.assetId);
      await tester.tap(find.byKey(ValueKey('edu-board-image-zoom-in-${asset.assetId}')));
      await tester.pumpAndSettle();
      expect(readViewerScale(tester, asset.assetId), greaterThan(beforeZoomIn));

      await tester.tap(find.byKey(ValueKey('edu-board-image-zoom-out-${asset.assetId}')));
      await tester.pumpAndSettle();
      expect(readViewerScale(tester, asset.assetId), lessThan(beforeZoomIn * 1.1));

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
  });
}
