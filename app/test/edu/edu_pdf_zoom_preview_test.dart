import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/artifacts.dart';
import 'package:dsh_app/ui/edu/edu_pdf_page_picker.dart';
import 'package:dsh_app/ui/theme/theme.dart';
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
    this.delayByPage = const <int, Duration>{},
  });

  final List<({int width, int height})> pages;
  final int? failFirstHdForPage;
  final Map<int, Duration> delayByPage;

  final List<({int page, int width})> pageCalls = <({int page, int width})>[];
  int closeCount = 0;
  int _inFlight = 0;
  int maxConcurrentCalls = 0;
  bool _failedOnce = false;

  Future<T> _track<T>(Future<T> Function() work, {Duration delay = const Duration(milliseconds: 2)}) async {
    _inFlight++;
    maxConcurrentCalls = math.max(maxConcurrentCalls, _inFlight);
    try {
      await Future<void>.delayed(delay);
      return await work();
    } finally {
      _inFlight--;
    }
  }

  @override
  Future<List<({int width, int height})>> pdfInfo(String hostPath) => _track(() async => pages);

  @override
  Future<Uint8List> pdfPage(String hostPath, int page, int width) => _track(
    () async {
      pageCalls.add((page: page, width: width));
      final isHd = width > kEduPdfThumbnailWidthPx;
      if (isHd && failFirstHdForPage == page && !_failedOnce) {
        _failedOnce = true;
        throw PlatformException(code: 'render_failed', message: 'transient error');
      }
      return _syntheticPagePng(pageIndex: page, width: isHd ? 200 : 80, height: isHd ? 280 : 112);
    },
    delay: delayByPage[page] ?? const Duration(milliseconds: 2),
  );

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

  for (final returnToFirst in [false, true]) {
    testWidgets(
      returnToFirst
          ? 'shares pending HD render when navigating back'
          : 'ignores stale slow HD render results after switching to another page',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(430, 860));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final channel = _PreviewFakePdfChannel(
          pages: const [(width: 595, height: 842), (width: 595, height: 842)],
          delayByPage: const {0: Duration(milliseconds: 60), 1: Duration(milliseconds: 2)},
        );

        var pickerDone = false;
        await tester.pumpWidget(
          _wrapApp(
            (context) => ElevatedButton(
              onPressed: () async {
                await showEduPdfPagePicker(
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
        await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_preview_page_0')).evaluate().isNotEmpty);

        // Open preview on slow page 0, then immediately switch to fast page 1 before page 0 finishes.
        await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_page_0')));
        await tester.pump();
        await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_preview_next_page')).evaluate().isNotEmpty);
        await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_next_page')));
        await tester.pump();
        if (returnToFirst) {
          await tester.tap(find.byKey(const ValueKey('edu_pdf_preview_prev_page')));
          await tester.pump();
        }
        final selected = returnToFirst ? 0 : 1;
        await _pumpUntil(
          tester,
          () => find.byKey(ValueKey('edu_pdf_preview_image_${selected}_hd')).evaluate().isNotEmpty,
        );
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 90)));
        await tester.pumpAndSettle();
        expect(find.byKey(ValueKey('edu_pdf_preview_image_${selected}_hd')), findsOneWidget);
        expect(find.byKey(ValueKey('edu_pdf_preview_image_${1 - selected}_hd')), findsNothing);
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
      },
    );
  }
}
