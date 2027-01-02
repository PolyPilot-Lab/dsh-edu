import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/artifacts.dart';
import 'package:dsh_app/ui/edu/edu_pdf_page_picker.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../chat/support/harness.dart';

Uint8List _minimalPdfBytes() => Uint8List.fromList(latin1.encode('%PDF-1.4\n%%EOF\n'));

Uint8List _syntheticPagePng({required int pageIndex, int width = 160, int height = 220}) {
  final image = img.Image(width: width, height: height, numChannels: 4);
  final r = (40 + (pageIndex * 43) % 180).clamp(0, 255);
  final g = (70 + (pageIndex * 61) % 160).clamp(0, 255);
  final b = (90 + (pageIndex * 79) % 140).clamp(0, 255);
  img.fill(image, color: img.ColorRgba8(250, 250, 250, 255));
  img.fillRect(image, x1: 12, y1: 12, x2: width - 12, y2: height ~/ 2, color: img.ColorRgba8(r, g, b, 255));
  return img.encodePng(image);
}

class _PreviewFakePdfChannel extends FilesChannel {
  _PreviewFakePdfChannel({
    required this.pages,
    this.failFirstHdForPage,
    this.hdStartCompleters = const <int, Completer<void>>{},
    this.hdReleaseCompleters = const <int, Completer<void>>{},
  });

  final List<({int width, int height})> pages;
  final int? failFirstHdForPage;
  final Map<int, Completer<void>> hdStartCompleters;
  final Map<int, Completer<void>> hdReleaseCompleters;

  final List<({int page, int width})> pageCalls = <({int page, int width})>[];
  int closeCount = 0;
  int _inFlight = 0;
  int maxConcurrentCalls = 0;
  bool _failedOnce = false;

  Future<T> _track<T>(Future<T> Function() work) async {
    _inFlight++;
    maxConcurrentCalls = math.max(maxConcurrentCalls, _inFlight);
    try {
      await Future<void>.delayed(const Duration(milliseconds: 2));
      return await work();
    } finally {
      _inFlight--;
    }
  }

  @override
  Future<List<({int width, int height})>> pdfInfo(String hostPath) => _track(() async => pages);

  @override
  Future<Uint8List> pdfPage(String hostPath, int page, int width) => _track(() async {
    pageCalls.add((page: page, width: width));
    final isHd = width > kEduPdfThumbnailWidthPx;
    if (isHd) {
      final started = hdStartCompleters[page];
      if (started != null && !started.isCompleted) {
        started.complete();
      }
      final release = hdReleaseCompleters[page];
      if (release != null) {
        await release.future;
      }
    }
    if (isHd && failFirstHdForPage == page && !_failedOnce) {
      _failedOnce = true;
      throw PlatformException(code: 'render_failed', message: 'transient error');
    }
    return _syntheticPagePng(pageIndex: page, width: isHd ? 200 : 80, height: isHd ? 280 : 112);
  });

  @override
  Future<void> pdfClose() => _track(() async {
    closeCount++;
  });
}

Widget _wrapApp(Widget Function(BuildContext context) builder, {bool dark = false}) => MaterialApp(
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  locale: const Locale('zh'),
  theme: dark ? buildDarkTheme() : buildLightTheme(),
  home: Scaffold(body: Builder(builder: builder)),
);

Future<void> _pumpUntil(WidgetTester tester, bool Function() predicate, {int maxTicks = 100}) async {
  for (var i = 0; i < maxTicks && !predicate(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
    await tester.pump(const Duration(milliseconds: 25));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadTestFonts);

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('edu_pdf_zoom_preview_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  double readPreviewScale(WidgetTester tester) {
    final viewer = tester.widget<InteractiveViewer>(find.byKey(const ValueKey('edu_pdf_preview_viewer')));
    return viewer.transformationController!.value.getMaxScaleOnAxis();
  }

  Offset readPreviewTranslation(WidgetTester tester) {
    final viewer = tester.widget<InteractiveViewer>(find.byKey(const ValueKey('edu_pdf_preview_viewer')));
    final s = viewer.transformationController!.value.storage;
    return Offset(s[12], s[13]);
  }

  testWidgets('narrow tiles keep the enlarged page number clear of the preview target', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final channel = _PreviewFakePdfChannel(pages: List.filled(10, (width: 595, height: 842)));
    var done = false;
    await tester.pumpWidget(_wrapApp((context) => ElevatedButton(
      onPressed: () async {
        await showEduPdfPagePicker(
          context,
          fileName: 'pages.pdf',
          pdfBytes: _minimalPdfBytes(),
          filesChannel: channel,
          tempDirectoryProvider: () async => tempDir,
          desktopOverride: false,
          cropSheetLauncher: (_, {required name, required bytes}) async => fail('preview must not crop'),
        );
        done = true;
      },
      child: const Text('打开选页'),
    )));
    await tester.tap(find.text('打开选页'));
    final grid = find.byKey(const ValueKey('edu_pdf_page_grid'));
    await _pumpUntil(tester, () => grid.evaluate().isNotEmpty);
    await tester.drag(grid, const Offset(0, -800));
    await tester.pumpAndSettle();
    final preview = find.byKey(const ValueKey('edu_pdf_preview_page_9'));
    final target = tester.getRect(preview);
    expect(tester.getRect(find.text('第 10 页')).inflate(7).overlaps(target), isFalse);
    expect(target.shortestSide, greaterThanOrEqualTo(48));
    expect(find.byTooltip('放大预览第 10 页'), findsOneWidget);
    expect(tester.getSemantics(preview), isSemantics(isButton: true, hasTapAction: true));
    await tester.tapAt(target.bottomCenter - const Offset(0, 3));
    await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_preview_image_9_hd')).evaluate().isNotEmpty);
    expect(find.byKey(const ValueKey('edu_pdf_preview_image_9_hd')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_close')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu_pdf_picker_cancel')));
    await _pumpUntil(tester, () => done);
    expect(done, isTrue);
  });

  testWidgets('supports HD zoom preview, drag panning, double-tap zoom, page switching, and zero-rerender full-page use', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(430, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final channel = _PreviewFakePdfChannel(
      pages: const [
        (width: 595, height: 842),
        (width: 595, height: 842),
        (width: 595, height: 842),
      ],
    );
    ({String name, Uint8List bytes})? picked;

    await tester.pumpWidget(
      _wrapApp(
        (context) => ElevatedButton(
          onPressed: () async {
            picked = await showEduPdfPagePicker(
              context,
              fileName: '庄子集释A4.pdf',
              pdfBytes: _minimalPdfBytes(),
              filesChannel: channel,
              tempDirectoryProvider: () async => tempDir,
              desktopOverride: false,
            );
          },
          child: const Text('打开选页'),
        ),
      ),
    );

    await tester.tap(find.text('打开选页'));
    await tester.pump();
    await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_preview_page_0')).evaluate().isNotEmpty);

    // Open interactive zoom preview on Page 1.
    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_page_0')));
    await tester.pump();
    await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_preview_image_0_hd')).evaluate().isNotEmpty);

    expect(find.byKey(const ValueKey('edu_pdf_zoom_preview_dialog')), findsOneWidget);
    expect(readPreviewScale(tester), closeTo(1.0, 0.01));

    // Zoom in via toolbar button, then pan/drag the magnified PDF page.
    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_zoom_in')));
    await tester.pumpAndSettle();
    final scaleAfterZoomIn = readPreviewScale(tester);
    expect(scaleAfterZoomIn, greaterThan(1.25));

    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_zoom_in')));
    await tester.pumpAndSettle();
    expect(readPreviewScale(tester), greaterThan(scaleAfterZoomIn));

    final transBeforePan = readPreviewTranslation(tester);
    final viewerCenter = tester.getCenter(find.byKey(const ValueKey('edu_pdf_preview_viewer')));
    await tester.dragFrom(viewerCenter, const Offset(-50, -40));
    await tester.pumpAndSettle();
    final transAfterPan = readPreviewTranslation(tester);
    expect((transAfterPan - transBeforePan).distance, greaterThan(10));

    // Reset zoom returns cleanly to 100%, then double-tap zooms to ~2.5x.
    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_zoom_reset')));
    await tester.pumpAndSettle();
    expect(readPreviewScale(tester), closeTo(1.0, 0.02));

    await tester.tapAt(viewerCenter);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(viewerCenter);
    await tester.pumpAndSettle();
    expect(readPreviewScale(tester), greaterThan(2.2));

    // Switch to Page 2 -> zoom resets to 1.0x and Page 2 HD renders cleanly.
    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_next_page')));
    await tester.pump();
    await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_preview_image_1_hd')).evaluate().isNotEmpty);
    expect(readPreviewScale(tester), closeTo(1.0, 0.02));

    final hdCallsBeforeSelect = channel.pageCalls.where((c) => c.page == 1 && c.width > kEduPdfThumbnailWidthPx).length;
    expect(hdCallsBeforeSelect, 1);

    // Choose '整页使用' directly from zoom preview -> reuses cached HD bytes with zero duplicate render!
    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_full_page')));
    await tester.pump();
    await _pumpUntil(tester, () => picked != null);
    await tester.pumpAndSettle();

    expect(picked, isNotNull);
    expect(picked!.name, '庄子集释A4-P2.png');
    expect(listEquals(picked!.bytes, _syntheticPagePng(pageIndex: 1, width: 200, height: 280)), isTrue);
    final hdCallsAfterSelect = channel.pageCalls.where((c) => c.page == 1 && c.width > kEduPdfThumbnailWidthPx).length;
    expect(hdCallsAfterSelect, 1);
    expect(channel.maxConcurrentCalls, 1);
    expect(channel.closeCount, 1);
    expect(tempDir.listSync(), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hands off cached HD bytes to crop studio from preview and recovers from transient HD render failure', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(430, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final channel = _PreviewFakePdfChannel(
      pages: const [(width: 595, height: 842), (width: 595, height: 842)],
      failFirstHdForPage: 0,
    );
    ({String name, Uint8List bytes})? picked;
    String? croppedInputName;

    await tester.pumpWidget(
      _wrapApp(
        (context) => ElevatedButton(
          onPressed: () async {
            picked = await showEduPdfPagePicker(
              context,
              fileName: '模拟卷.pdf',
              pdfBytes: _minimalPdfBytes(),
              filesChannel: channel,
              tempDirectoryProvider: () async => tempDir,
              desktopOverride: false,
              cropSheetLauncher: (ctx, {required name, required bytes}) async {
                croppedInputName = name;
                return (name: 'cropped-$name', bytes: bytes);
              },
            );
          },
          child: const Text('打开裁题'),
        ),
        dark: true,
      ),
    );

    await tester.tap(find.text('打开裁题'));
    await tester.pump();
    await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_preview_page_0')).evaluate().isNotEmpty);
    await _pumpUntil(tester, () => find.byType(Image).evaluate().isNotEmpty);

    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_page_0')));
    await tester.pump();
    await _pumpUntil(tester, () => find.text('重试').evaluate().isNotEmpty || find.text('重试渲染').evaluate().isNotEmpty);

    // Retry recovers cleanly and upgrades to HD.
    final retryFinder = find.text('重试');
    final retry = tester.widget<TextButton>(find.widgetWithText(TextButton, '重试'));
    final scheme = Theme.of(tester.element(retryFinder)).colorScheme;
    expect(contrastRatio(retry.style!.foregroundColor!.resolve({})!, scheme.error), greaterThanOrEqualTo(4.5));
    await tester.tap(retryFinder);
    await tester.pump();
    await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_preview_image_0_hd')).evaluate().isNotEmpty);

    final hdCountBeforeCrop = channel.pageCalls.where((c) => c.page == 0 && c.width > kEduPdfThumbnailWidthPx).length;
    final crop = tester.widget<FilledButton>(find.byKey(const ValueKey('edu_pdf_preview_crop')));
    final style = crop.style!;
    expect(
      contrastRatio(style.foregroundColor!.resolve({})!, style.backgroundColor!.resolve({})!),
      greaterThanOrEqualTo(4.5),
    );
    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_crop')));
    await tester.pump();
    await _pumpUntil(tester, () => picked != null);
    await tester.pumpAndSettle();

    expect(croppedInputName, '模拟卷-P1.png');
    expect(picked?.name, 'cropped-模拟卷-P1.png');
    expect(channel.pageCalls.where((c) => c.page == 0 && c.width > kEduPdfThumbnailWidthPx).length, hdCountBeforeCrop);
    expect(channel.maxConcurrentCalls, 1);
    expect(channel.closeCount, 1);
    expect(tempDir.listSync(), isEmpty);
    expect(tester.takeException(), isNull);
  });

  Uint8List readDisplayedPreviewBytes(WidgetTester tester, int pageIndex) {
    final image = tester.widget<Image>(find.byKey(ValueKey('edu_pdf_preview_image_${pageIndex}_hd')));
    return (image.image as MemoryImage).bytes;
  }

  testWidgets('ignores stale slow HD render results completing after switching to a cached page', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final page0Started = Completer<void>();
    final page0Release = Completer<void>();
    final expectedPage0Hd = _syntheticPagePng(pageIndex: 0, width: 200, height: 280);
    final expectedPage1Hd = _syntheticPagePng(pageIndex: 1, width: 200, height: 280);
    expect(listEquals(expectedPage0Hd, expectedPage1Hd), isFalse);

    final channel = _PreviewFakePdfChannel(
      pages: const [(width: 595, height: 842), (width: 595, height: 842)],
      hdStartCompleters: {0: page0Started},
      hdReleaseCompleters: {0: page0Release},
    );

    ({String name, Uint8List bytes})? picked;
    var pickerDone = false;
    await tester.pumpWidget(
      _wrapApp(
        (context) => ElevatedButton(
          onPressed: () async {
            picked = await showEduPdfPagePicker(
              context,
              fileName: '慢渲染测试.pdf',
              pdfBytes: _minimalPdfBytes(),
              filesChannel: channel,
              tempDirectoryProvider: () async => tempDir,
              desktopOverride: false,
            );
            pickerDone = true;
          },
          child: const Text('打开翻页测试'),
        ),
      ),
    );

    await tester.tap(find.text('打开翻页测试'));
    await tester.pump();
    await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_preview_page_1')).evaluate().isNotEmpty);

    // Pre-cache page 1 HD so switching back to page 1 completes before slow page 0 resolves.
    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_page_1')));
    await tester.pump();
    await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_preview_image_1_hd')).evaluate().isNotEmpty);
    expect(listEquals(readDisplayedPreviewBytes(tester, 1), expectedPage1Hd), isTrue);

    // Switch to uncached page 0 and hold its HD render in-flight.
    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_prev_page')));
    await tester.pump();
    await _pumpUntil(tester, () => page0Started.isCompleted);
    expect(find.byKey(const ValueKey('edu_pdf_preview_image_0_hd')), findsNothing);

    // Switch back to cached page 1 while page 0's HD render is still pending.
    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_next_page')));
    await tester.pump();
    await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_preview_image_1_hd')).evaluate().isNotEmpty);
    expect(page0Release.isCompleted, isFalse);

    // Release slow page 0 strictly after page 1 is displayed; stale bytes must not clobber page 1.
    page0Release.complete();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('edu_pdf_preview_image_1_hd')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu_pdf_preview_image_0_hd')), findsNothing);
    expect(listEquals(readDisplayedPreviewBytes(tester, 1), expectedPage1Hd), isTrue);
    expect(listEquals(readDisplayedPreviewBytes(tester, 1), expectedPage0Hd), isFalse);
    expect(channel.pageCalls.where((c) => c.page == 0 && c.width > kEduPdfThumbnailWidthPx), hasLength(1));

    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_full_page')));
    await tester.pump();
    await _pumpUntil(tester, () => pickerDone && tempDir.listSync().isEmpty);
    await tester.pumpAndSettle();
    expect(picked?.name, '慢渲染测试-P2.png');
    expect(listEquals(picked?.bytes, expectedPage1Hd), isTrue);
    expect(channel.closeCount, 1);
    expect(tempDir.listSync(), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shares pending HD render when navigating back before completion', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final page0Started = Completer<void>();
    final page0Release = Completer<void>();
    final expectedPage0Hd = _syntheticPagePng(pageIndex: 0, width: 200, height: 280);

    final channel = _PreviewFakePdfChannel(
      pages: const [(width: 595, height: 842), (width: 595, height: 842)],
      hdStartCompleters: {0: page0Started},
      hdReleaseCompleters: {0: page0Release},
    );

    var pickerDone = false;
    await tester.pumpWidget(
      _wrapApp(
        (context) => ElevatedButton(
          onPressed: () async {
            await showEduPdfPagePicker(
              context,
              fileName: '共享渲染测试.pdf',
              pdfBytes: _minimalPdfBytes(),
              filesChannel: channel,
              tempDirectoryProvider: () async => tempDir,
              desktopOverride: false,
            );
            pickerDone = true;
          },
          child: const Text('打开翻页测试'),
        ),
      ),
    );

    await tester.tap(find.text('打开翻页测试'));
    await tester.pump();
    await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_preview_page_0')).evaluate().isNotEmpty);

    // Open preview on page 0 and hold its HD render in-flight.
    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_page_0')));
    await tester.pump();
    await _pumpUntil(tester, () => page0Started.isCompleted);
    expect(find.byKey(const ValueKey('edu_pdf_preview_image_0_hd')), findsNothing);
    expect(channel.pageCalls.where((c) => c.page == 0 && c.width > kEduPdfThumbnailWidthPx), hasLength(1));

    // Switch away to page 1 and back to page 0 while page 0's render is still pending.
    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_next_page')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_prev_page')));
    await tester.pump();
    expect(page0Release.isCompleted, isFalse);
    expect(find.byKey(const ValueKey('edu_pdf_preview_image_0_hd')), findsNothing);

    // Release the single in-flight render and verify zero duplicate native calls.
    page0Release.complete();
    await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_preview_image_0_hd')).evaluate().isNotEmpty);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('edu_pdf_preview_image_0_hd')), findsOneWidget);
    expect(find.byKey(const ValueKey('edu_pdf_preview_image_1_hd')), findsNothing);
    expect(listEquals(readDisplayedPreviewBytes(tester, 0), expectedPage0Hd), isTrue);
    expect(channel.pageCalls.where((c) => c.page == 0 && c.width > kEduPdfThumbnailWidthPx), hasLength(1));

    final close = tester.widget<IconButton>(find.byKey(const ValueKey('edu_pdf_preview_close'))).onPressed!;
    // Two callbacks can arrive before the outgoing route is unmounted.
    close();
    close();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edu_pdf_picker_cancel')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edu_pdf_picker_cancel')));
    await tester.pump();
    await _pumpUntil(tester, () => pickerDone && tempDir.listSync().isEmpty);
    await tester.pumpAndSettle();
    expect(pickerDone, isTrue);
    expect(channel.closeCount, 1);
    expect(tempDir.listSync(), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('evicts least-recently-used HD page cache entries after revisiting a cached page', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final channel = _PreviewFakePdfChannel(pages: List.filled(5, (width: 595, height: 842)));
    var pickerDone = false;

    await tester.pumpWidget(
      _wrapApp(
        (context) => ElevatedButton(
          onPressed: () async {
            await showEduPdfPagePicker(
              context,
              fileName: '五页缓存测试.pdf',
              pdfBytes: _minimalPdfBytes(),
              filesChannel: channel,
              tempDirectoryProvider: () async => tempDir,
              desktopOverride: false,
            );
            pickerDone = true;
          },
          child: const Text('打开缓存测试'),
        ),
      ),
    );

    await tester.tap(find.text('打开缓存测试'));
    await tester.pump();
    await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_preview_page_0')).evaluate().isNotEmpty);

    int hdCallsFor(int page) => channel.pageCalls.where((c) => c.page == page && c.width > kEduPdfThumbnailWidthPx).length;

    // Fill the 4-entry HD cache in order: 0 -> 1 -> 2 -> 3.
    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_page_0')));
    await tester.pump();
    await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_preview_image_0_hd')).evaluate().isNotEmpty);
    for (var page = 1; page <= 3; page++) {
      await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_next_page')));
      await tester.pump();
      await _pumpUntil(tester, () => find.byKey(ValueKey('edu_pdf_preview_image_${page}_hd')).evaluate().isNotEmpty);
    }
    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_close')));
    await tester.pumpAndSettle();

    // Revisit page 0 directly from the grid so page 0 becomes MRU and page 1 becomes LRU.
    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_page_0')));
    await tester.pump();
    await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_preview_image_0_hd')).evaluate().isNotEmpty);
    expect(hdCallsFor(0), 1);
    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_close')));
    await tester.pumpAndSettle();

    // Scroll to page 4 and preview it -> must evict page 1 (LRU), not page 0 (FIFO).
    final grid = find.byKey(const ValueKey('edu_pdf_page_grid'));
    await tester.drag(grid, const Offset(0, -600));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_page_4')));
    await tester.pump();
    await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_preview_image_4_hd')).evaluate().isNotEmpty);
    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_close')));
    await tester.pumpAndSettle();

    // Scroll back to top: page 0 must still be a cache hit, while page 1 must re-render.
    await tester.drag(grid, const Offset(0, 600));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_page_0')));
    await tester.pump();
    await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_preview_image_0_hd')).evaluate().isNotEmpty);
    expect(hdCallsFor(0), 1);
    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_close')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_page_1')));
    await tester.pump();
    await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_preview_image_1_hd')).evaluate().isNotEmpty);
    expect(hdCallsFor(1), 2);
    await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_close')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('edu_pdf_picker_cancel')));
    await tester.pump();
    await _pumpUntil(tester, () => pickerDone && tempDir.listSync().isEmpty);
    await tester.pumpAndSettle();
    expect(pickerDone, isTrue);
    expect(channel.closeCount, 1);
    expect(tempDir.listSync(), isEmpty);
    expect(tester.takeException(), isNull);
  });
}
