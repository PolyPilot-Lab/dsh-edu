import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dsh_app/edu/edu_material_parser.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/artifacts.dart';
import 'package:dsh_app/ui/edu/edu_image_crop_sheet.dart';
import 'package:dsh_app/ui/edu/edu_material_intake_sheet.dart';
import 'package:dsh_app/ui/edu/edu_pdf_page_picker.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../chat/support/harness.dart';

const _kTextStream = 'BT /F1 12 Tf (1. Find the limit of sin(x)/x as x approaches 0?) Tj ET';
const _kImageStream = 'q /Im0 Do Q';
const _kBlankStream = 'q Q';

String _textStream(String text) => 'BT /F1 12 Tf (${text.replaceAll('(', r'\(').replaceAll(')', r'\)')}) Tj ET';

/// Builds a minimal valid uncompressed multi-page PDF with controlled per-page
/// streams and an embedded 1x1 image XObject.
Uint8List _buildTestPdf(List<String> streams, {bool includeImageXObject = true}) {
  final firstPageId = includeImageXObject ? 5 : 4;
  final kids = [for (var i = 0; i < streams.length; i++) '${firstPageId + 2 * i} 0 R'].join(' ');
  final pdf = StringBuffer()
    ..writeln('%PDF-1.4')
    ..writeln('1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj')
    ..writeln('2 0 obj << /Type /Pages /Count ${streams.length} /Kids [$kids] >> endobj')
    ..writeln('3 0 obj << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> endobj');
  if (includeImageXObject) {
    pdf.writeln(
      '4 0 obj << /Type /XObject /Subtype /Image /Width 1 /Height 1 '
      '/ColorSpace /DeviceGray /BitsPerComponent 8 /Length 1 >>\nstream\nX\nendstream\nendobj',
    );
  }
  final xobjPart = includeImageXObject ? ' /XObject << /Im0 4 0 R >>' : '';
  for (var i = 0; i < streams.length; i++) {
    final id = firstPageId + 2 * i;
    final content = streams[i];
    pdf
      ..writeln(
        '$id 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] '
        '/Resources << /Font << /F1 3 0 R >>$xobjPart >> '
        '/Contents ${id + 1} 0 R >> endobj',
      )
      ..writeln('${id + 1} 0 obj << /Length ${content.length} >>\nstream\n$content\nendstream\nendobj');
  }
  return Uint8List.fromList(latin1.encode('$pdf%%EOF\n'));
}

/// Builds a 4-channel RGBA PNG (matching Android `ARGB_8888` PDF renders so
/// `cropEduImage` preserves PNG output and `.png` extension).
Uint8List _pagePng({required int pageIndex, int width = 160, int height = 100}) {
  final image = img.Image(width: width, height: height, numChannels: 4);
  final r = (40 + (pageIndex * 37) % 180).clamp(0, 255);
  final g = (60 + (pageIndex * 53) % 160).clamp(0, 255);
  final b = (80 + (pageIndex * 71) % 150).clamp(0, 255);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      // Distinct top/bottom bands so rotation/crop changes are observable.
      if (y < height ~/ 2) {
        image.setPixelRgba(x, y, r, g, b, 255);
      } else {
        image.setPixelRgba(x, y, 255 - r, 255 - g, 255 - b, 255);
      }
    }
  }
  return img.encodePng(image);
}

class _FakePdfFilesChannel extends FilesChannel {
  _FakePdfFilesChannel({required this.pages, this.infoError, this.hdPageError});

  static const Duration _callDelay = Duration(milliseconds: 2);

  final List<({int width, int height})> pages;
  final Object? infoError;
  final Object? hdPageError;

  final List<String> infoPaths = <String>[];
  final List<({String path, int page, int width})> pageCalls = <({String path, int page, int width})>[];
  int closeCount = 0;
  int _inFlight = 0;
  int maxConcurrentCalls = 0;
  int? observedPdfBytesLength;

  Future<T> _track<T>(Future<T> Function() work) async {
    _inFlight++;
    maxConcurrentCalls = math.max(maxConcurrentCalls, _inFlight);
    try {
      await Future<void>.delayed(_callDelay);
      return await work();
    } finally {
      _inFlight--;
    }
  }

  @override
  Future<List<({int width, int height})>> pdfInfo(String hostPath) => _track(() async {
    infoPaths.add(hostPath);
    final file = File(hostPath);
    if (await file.exists()) {
      observedPdfBytesLength = await file.length();
    }
    if (infoError != null) throw infoError!;
    return pages;
  });

  @override
  Future<Uint8List> pdfPage(String hostPath, int page, int width) => _track(() async {
    pageCalls.add((path: hostPath, page: page, width: width));
    final isHd = width > kEduPdfThumbnailWidthPx;
    if (isHd && hdPageError != null) throw hdPageError!;
    return _pagePng(pageIndex: page, width: isHd ? 160 : 80, height: isHd ? 100 : 50);
  });

  @override
  Future<void> pdfClose() => _track(() async {
    closeCount++;
    if (infoError is MissingPluginException || hdPageError is MissingPluginException) {
      throw MissingPluginException('No implementation found for method pdfClose');
    }
  });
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

Future<void> _pumpUntil(WidgetTester tester, bool Function() predicate, {int maxTicks = 80}) async {
  for (var i = 0; i < maxTicks && !predicate(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 25));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadTestFonts);

  group('Mixed & scanned PDF real page count diagnostics', () {
    test(
      '20-page mixed PDF reports real sourcePageCount, extractedTextPageCount, missingTextPageCount, and warning',
      () {
        final bytes = _buildTestPdf([_kTextStream, ...List.filled(19, _kImageStream)]);

        final extracted = extractMaterialBytes('高数期末卷.pdf', bytes);
        expect(extracted.sourcePageCount, 20);
        expect(extracted.totalSourcePageCount, 20);
        expect(extracted.extractedTextPageCount, 1);
        expect(extracted.missingTextPageCount, 19);
        expect(extracted.pages, hasLength(1));
        expect(extracted.pages.single.pageNumber, 1);
        expect(extracted.warning, isNotNull);
        expect(extracted.warning, contains('共 20 页'));
        expect(extracted.warning, contains('提取到 1 页文字'));
        expect(extracted.warning, contains('19 页'));
        expect(extracted.warning, contains('疑似扫描/图片页'));
        expect(extracted.warning, contains('按页截图框选单题'));

        final analyzed = EduMaterialIntakePipeline.analyze(fileName: '高数期末卷.pdf', bytes: bytes);
        expect(analyzed.pageCount, 20);
        expect(analyzed.sourcePageCount, 20);
        expect(analyzed.extractedTextPageCount, 1);
        expect(analyzed.missingTextPageCount, 19);
        expect(analyzed.hasMissingTextPages, isTrue);
        expect(analyzed.questionCount, 1);
        expect(analyzed.warning, extracted.warning);

        final preview = EduIntakePreview.fromAnalyzed(analyzed);
        expect(preview.pageCount, 20);
        expect(preview.extractedTextPageCount, 1);
        expect(preview.missingTextPageCount, 19);
        expect(preview.hasMissingTextPages, isTrue);
      },
    );

    test('multi-page blank/text mixed PDF lists missing page numbers and counts accurately', () {
      final bytes = _buildTestPdf([
        _kTextStream,
        _kBlankStream,
        _kBlankStream,
        _kBlankStream,
      ], includeImageXObject: false);

      final extracted = extractMaterialBytes('混合讲义.pdf', bytes);
      expect(extracted.sourcePageCount, 4);
      expect(extracted.extractedTextPageCount, 1);
      expect(extracted.missingTextPageCount, 3);
      expect(extracted.warning, contains('共 4 页'));
      expect(extracted.warning, contains('第 2、3、4 页未提取到文字'));
    });

    test('pure scanned multi-page PDF preserves real sourcePageCount with 0 extracted text pages', () {
      final bytes = _buildTestPdf(List.filled(8, _kImageStream));

      final extracted = extractMaterialBytes('全扫描试卷.pdf', bytes);
      expect(extracted.sourcePageCount, 8);
      expect(extracted.extractedTextPageCount, 0);
      expect(extracted.missingTextPageCount, 8);
      expect(extracted.pages, isEmpty);
      expect(extracted.warning, kEduPdfScannedWarning);

      final analyzed = EduMaterialIntakePipeline.analyze(fileName: '全扫描试卷.pdf', bytes: bytes);
      expect(analyzed.pageCount, 8);
      expect(analyzed.extractedTextPageCount, 0);
      expect(analyzed.missingTextPageCount, 8);
      expect(analyzed.hasMissingTextPages, isTrue);
    });

    test('EduExtractedMaterial JSON stays backward compatible when sourcePageCount is omitted', () {
      final legacy = EduExtractedMaterial.fromJson({
        'fileName': '旧缓存.pdf',
        'format': 'pdf',
        'pages': [
          {'pageNumber': 1, 'label': '第 1 页', 'text': '第一页正文'},
          {'pageNumber': 2, 'label': '第 2 页', 'text': '第二页正文'},
        ],
        'truncated': false,
      });
      expect(legacy.sourcePageCount, isNull);
      expect(legacy.totalSourcePageCount, 2);
      expect(legacy.extractedTextPageCount, 2);
      expect(legacy.missingTextPageCount, 0);

      const mixed = EduExtractedMaterial(
        fileName: '新缓存.pdf',
        format: 'pdf',
        pages: [EduMaterialPage(pageNumber: 1, label: '第 1 页', text: '仅首页文字')],
        truncated: false,
        sourcePageCount: 15,
      );
      final reloaded = EduExtractedMaterial.fromJson(mixed.toJson());
      expect(reloaded.sourcePageCount, 15);
      expect(reloaded.totalSourcePageCount, 15);
      expect(reloaded.extractedTextPageCount, 1);
      expect(reloaded.missingTextPageCount, 14);
    });
  });

  group('PDF page render sizing & naming helpers', () {
    test('computeEduPdfRenderWidth respects targetWidth and caps long edge for tall pages', () {
      // Standard A4 portrait (595x842): 1440 * 842 / 595 = 2038 <= 2400 -> full 1440px.
      expect(computeEduPdfRenderWidth(pageWidth: 595, pageHeight: 842), 1440);
      // Landscape slide (960x540): full 1440px.
      expect(computeEduPdfRenderWidth(pageWidth: 960, pageHeight: 540), 1440);
      // Tall receipt (200x1200, 1:6): cap height at 2400 -> width = 400px.
      expect(computeEduPdfRenderWidth(pageWidth: 200, pageHeight: 1200), 400);
      // Extreme ultra-tall (50x5000): clamps cleanly at minimum 64px.
      expect(computeEduPdfRenderWidth(pageWidth: 50, pageHeight: 5000), 64);
      // Thumbnail budget on tall page: height <= 640 -> width <= 106.
      expect(
        computeEduPdfRenderWidth(
          pageWidth: 200,
          pageHeight: 1200,
          targetWidth: kEduPdfThumbnailWidthPx,
          maxLongEdge: kEduPdfThumbnailMaxLongEdgePx,
        ),
        106,
      );
    });

    test('buildEduPdfPageImageName formats <stem>-P<n>.png cleanly', () {
      expect(buildEduPdfPageImageName('高数期末卷.pdf', 3), '高数期末卷-P3.png');
      expect(buildEduPdfPageImageName('线性代数.PDF', 12), '线性代数-P12.png');
      expect(buildEduPdfPageImageName('  ', 1), 'PDF资料-P1.png');
    });
  });

  group('EduPdfPagePicker mobile widget flow', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('edu_pdf_picker_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    testWidgets('lazy thumbnails, serial queue, page select -> EduImageCropSheet -> cleanup on confirm', (
      tester,
    ) async {
      await _setViewport(tester, const Size(390, 844));
      final pdfBytes = _buildTestPdf(List.filled(20, _kImageStream));
      final channel = _FakePdfFilesChannel(pages: List.generate(20, (_) => (width: 595, height: 842)));
      ({String name, Uint8List bytes})? picked;

      await tester.pumpWidget(
        _wrapHost(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              picked = await showEduPdfPagePicker(
                context,
                fileName: '高数期末卷.pdf',
                pdfBytes: pdfBytes,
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
      await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_page_tile_0')).evaluate().isNotEmpty);
      await _pumpUntil(tester, () => channel.pageCalls.isNotEmpty);
      // Let the modal bottom sheet entrance animation finish before hitting row 2 tiles.
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 50));

      // Temp PDF was written with exact byte size and pdfInfo called once.
      expect(channel.infoPaths, hasLength(1));
      expect(channel.infoPaths.single, startsWith(tempDir.path));
      expect(channel.observedPdfBytesLength, pdfBytes.length);

      // Lazy thumbnails: only visible/cached pages rendered, strictly fewer than all 20 pages,
      // every thumbnail requested within thumbnail width budget, and never concurrent.
      final renderedThumbPages = {for (final c in channel.pageCalls) c.page};
      expect(renderedThumbPages, isNotEmpty);
      expect(renderedThumbPages.length, lessThan(20));
      expect(channel.pageCalls.every((c) => c.width <= kEduPdfThumbnailWidthPx), isTrue);
      expect(channel.maxConcurrentCalls, 1);

      // Tap Page 2 -> opens EduImageCropSheet, then cancel crop to verify session remains usable.
      await tester.tap(find.byKey(const ValueKey('edu_pdf_page_tile_1')));
      await tester.pump();
      await _pumpUntil(tester, () => find.byType(EduImageCropSheet).evaluate().isNotEmpty);
      expect(channel.closeCount, 0);

      await tester.tap(find.byKey(const ValueKey('edu_crop_cancel')));
      await tester.pump();
      await _pumpUntil(tester, () => find.byType(EduImageCropSheet).evaluate().isEmpty);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('edu_pdf_page_tile_2')), findsOneWidget);

      // Tap Page 3 -> HD render at 1440px -> rotate 90° in EduImageCropSheet -> apply crop.
      await tester.ensureVisible(find.byKey(const ValueKey('edu_pdf_page_tile_2')));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.byKey(const ValueKey('edu_pdf_page_tile_2')));
      await tester.pump();
      await _pumpUntil(tester, () => find.byType(EduImageCropSheet).evaluate().isNotEmpty);

      final hdCallForPage3 = channel.pageCalls.lastWhere((c) => c.page == 2 && c.width > kEduPdfThumbnailWidthPx);
      expect(hdCallForPage3.width, kEduPdfRenderTargetWidthPx);

      await tester.tap(find.byKey(const ValueKey('edu_crop_rotate')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('edu_crop_apply')));
      await tester.pump();
      await _pumpUntil(tester, () => picked != null);
      await tester.pumpAndSettle();

      expect(picked, isNotNull);
      expect(picked!.name, '高数期末卷-P3.png');
      final decoded = img.decodePng(picked!.bytes)!;
      // Original HD page was 160x100 -> rotated 90° becomes 100x160.
      expect(decoded.width, 100);
      expect(decoded.height, 160);

      // Strict cleanup: pdfClose() called once, serial queue preserved, zero temp files remain.
      expect(channel.closeCount, 1);
      expect(channel.maxConcurrentCalls, 1);
      expect(tempDir.listSync(), isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('full-page shortcut returns <name>-P<n>.png with tall-page pixel cap and cleans up', (tester) async {
      await _setViewport(tester, const Size(390, 844));
      final pdfBytes = _buildTestPdf(List.filled(3, _kImageStream));
      final channel = _FakePdfFilesChannel(
        pages: const [
          (width: 595, height: 842),
          (width: 200, height: 1200), // tall receipt aspect ratio
          (width: 595, height: 842),
        ],
      );
      ({String name, Uint8List bytes})? picked;

      await tester.pumpWidget(
        _wrapHost(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              picked = await showEduPdfPagePicker(
                context,
                fileName: '长图试卷.pdf',
                pdfBytes: pdfBytes,
                filesChannel: channel,
                tempDirectoryProvider: () async => tempDir,
                desktopOverride: false,
              );
            },
            child: const Text('整页入口'),
          ),
        ),
      );

      await tester.tap(find.text('整页入口'));
      await tester.pump();
      await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_use_full_page_1')).evaluate().isNotEmpty);

      await tester.tap(find.byKey(const ValueKey('edu_pdf_use_full_page_1')));
      await tester.pump();
      await _pumpUntil(tester, () => picked != null);
      await tester.pumpAndSettle();

      expect(picked, isNotNull);
      expect(picked!.name, '长图试卷-P2.png');
      final hdCall = channel.pageCalls.lastWhere((c) => c.page == 1 && c.width > kEduPdfThumbnailWidthPx);
      expect(hdCall.width, 400); // 200x1200 capped so height <= 2400
      expect(channel.closeCount, 1);
      expect(tempDir.listSync(), isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('cancelling page picker calls pdfClose() and deletes temporary PDF file', (tester) async {
      await _setViewport(tester, const Size(390, 844));
      final pdfBytes = _buildTestPdf(List.filled(4, _kImageStream));
      final channel = _FakePdfFilesChannel(pages: List.generate(4, (_) => (width: 595, height: 842)));
      ({String name, Uint8List bytes})? picked = (name: 'sentinel', bytes: Uint8List(0));
      var completed = false;

      await tester.pumpWidget(
        _wrapHost(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              picked = await showEduPdfPagePicker(
                context,
                fileName: '取消测试.pdf',
                pdfBytes: pdfBytes,
                filesChannel: channel,
                tempDirectoryProvider: () async => tempDir,
                desktopOverride: false,
              );
              completed = true;
            },
            child: const Text('取消入口'),
          ),
        ),
      );

      await tester.tap(find.text('取消入口'));
      await tester.pump();
      await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_picker_cancel')).evaluate().isNotEmpty);

      await tester.tap(find.byKey(const ValueKey('edu_pdf_picker_cancel')));
      await tester.pump();
      await _pumpUntil(tester, () => completed);
      await tester.pumpAndSettle();

      expect(picked, isNull);
      expect(channel.closeCount, 1);
      expect(tempDir.listSync(), isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PlatformException during pdfInfo shows clear error, calls pdfClose(), and deletes temp file', (
      tester,
    ) async {
      await _setViewport(tester, const Size(390, 844));
      final pdfBytes = _buildTestPdf([_kImageStream]);
      final channel = _FakePdfFilesChannel(
        pages: const [],
        infoError: PlatformException(code: 'pdf_password', message: '需要密码'),
      );
      ({String name, Uint8List bytes})? picked = (name: 'sentinel', bytes: Uint8List(0));
      var completed = false;

      await tester.pumpWidget(
        _wrapHost(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              picked = await showEduPdfPagePicker(
                context,
                fileName: '加密卷.pdf',
                pdfBytes: pdfBytes,
                filesChannel: channel,
                tempDirectoryProvider: () async => tempDir,
                desktopOverride: false,
              );
              completed = true;
            },
            child: const Text('异常入口'),
          ),
        ),
      );

      await tester.tap(find.text('异常入口'));
      await tester.pump();
      await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_picker_error_message')).evaluate().isNotEmpty);

      expect(find.textContaining('需要密码'), findsOneWidget);
      // Cleanup already ran immediately on open failure.
      expect(channel.closeCount, 1);
      expect(tempDir.listSync(), isEmpty);

      await tester.tap(find.byKey(const ValueKey('edu_pdf_picker_error_close')));
      await tester.pump();
      await _pumpUntil(tester, () => completed);
      await tester.pumpAndSettle();

      expect(picked, isNull);
      expect(tempDir.listSync(), isEmpty);
      expect(tester.takeException(), isNull);
    });
  });

  group('Desktop & MissingPluginException guardrails', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('edu_pdf_picker_desktop_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('supportsNativePdfPageRendering accurately reflects mobile vs desktop override', () {
      expect(supportsNativePdfPageRendering(desktopOverride: true), isFalse);
      expect(supportsNativePdfPageRendering(desktopOverride: false), isTrue);
    });

    testWidgets('desktop shows clear notice, skips FilesChannel & temp files, and returns null', (tester) async {
      await _setViewport(tester, const Size(1024, 768));
      final pdfBytes = _buildTestPdf([_kImageStream]);
      final spyChannel = _FakePdfFilesChannel(pages: const [(width: 595, height: 842)]);
      ({String name, Uint8List bytes})? picked = (name: 'sentinel', bytes: Uint8List(0));
      var completed = false;

      await tester.pumpWidget(
        _wrapHost(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              picked = await showEduPdfPagePicker(
                context,
                fileName: '桌面测试.pdf',
                pdfBytes: pdfBytes,
                filesChannel: spyChannel,
                tempDirectoryProvider: () async => tempDir,
                desktopOverride: true,
              );
              completed = true;
            },
            child: const Text('桌面选页'),
          ),
        ),
      );

      await tester.tap(find.text('桌面选页'));
      await tester.pumpAndSettle();

      expect(find.text(kEduPdfPagePickerDesktopNotice), findsOneWidget);
      expect(spyChannel.infoPaths, isEmpty);
      expect(spyChannel.pageCalls, isEmpty);
      expect(spyChannel.closeCount, 0);
      expect(tempDir.listSync(), isEmpty);

      await tester.tap(find.byKey(const ValueKey('edu_pdf_picker_unsupported_close')));
      await tester.pumpAndSettle();

      expect(completed, isTrue);
      expect(picked, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('MissingPluginException shows clear unsupported notice, cleans temp file, and returns null', (
      tester,
    ) async {
      await _setViewport(tester, const Size(390, 844));
      final pdfBytes = _buildTestPdf([_kImageStream]);
      final missingChannel = _FakePdfFilesChannel(
        pages: const [],
        infoError: MissingPluginException('No implementation found for method pdfInfo'),
      );
      ({String name, Uint8List bytes})? picked = (name: 'sentinel', bytes: Uint8List(0));
      var completed = false;

      await tester.pumpWidget(
        _wrapHost(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              picked = await showEduPdfPagePicker(
                context,
                fileName: '缺插件.pdf',
                pdfBytes: pdfBytes,
                filesChannel: missingChannel,
                tempDirectoryProvider: () async => tempDir,
                desktopOverride: false,
              );
              completed = true;
            },
            child: const Text('缺插件入口'),
          ),
        ),
      );

      await tester.tap(find.text('缺插件入口'));
      await tester.pump();
      await _pumpUntil(
        tester,
        () => find.byKey(const ValueKey('edu_pdf_picker_unsupported_message')).evaluate().isNotEmpty,
      );

      expect(find.text(kEduPdfPagePickerUnavailableNotice), findsOneWidget);
      expect(missingChannel.closeCount, 1);
      expect(tempDir.listSync(), isEmpty);

      await tester.tap(find.byKey(const ValueKey('edu_pdf_picker_unsupported_close')));
      await tester.pump();
      await _pumpUntil(tester, () => completed);
      await tester.pumpAndSettle();

      expect(picked, isNull);
      expect(tempDir.listSync(), isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('MissingPluginException during HD pdfPage switches to unsupported notice and cleans up', (
      tester,
    ) async {
      await _setViewport(tester, const Size(390, 844));
      final pdfBytes = _buildTestPdf([_kImageStream, _kImageStream]);
      final channel = _FakePdfFilesChannel(
        pages: const [(width: 595, height: 842), (width: 595, height: 842)],
        hdPageError: MissingPluginException('No implementation found for method pdfPage'),
      );
      ({String name, Uint8List bytes})? picked = (name: 'sentinel', bytes: Uint8List(0));
      var completed = false;

      await tester.pumpWidget(
        _wrapHost(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              picked = await showEduPdfPagePicker(
                context,
                fileName: '高清缺插件.pdf',
                pdfBytes: pdfBytes,
                filesChannel: channel,
                tempDirectoryProvider: () async => tempDir,
                desktopOverride: false,
              );
              completed = true;
            },
            child: const Text('高清异常入口'),
          ),
        ),
      );

      await tester.tap(find.text('高清异常入口'));
      await tester.pump();
      await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_page_tile_0')).evaluate().isNotEmpty);

      await tester.tap(find.byKey(const ValueKey('edu_pdf_page_tile_0')));
      await tester.pump();
      await _pumpUntil(
        tester,
        () => find.byKey(const ValueKey('edu_pdf_picker_unsupported_message')).evaluate().isNotEmpty,
      );

      expect(find.text(kEduPdfPagePickerUnavailableNotice), findsOneWidget);
      expect(channel.closeCount, 1);
      expect(tempDir.listSync(), isEmpty);

      await tester.tap(find.byKey(const ValueKey('edu_pdf_picker_unsupported_close')));
      await tester.pump();
      await _pumpUntil(tester, () => completed);
      await tester.pumpAndSettle();

      expect(picked, isNull);
      expect(tempDir.listSync(), isEmpty);
      expect(tester.takeException(), isNull);
    });
  });

  group('EduMaterialIntakeSheet end-to-end mixed PDF page picker + crop integration', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('edu_intake_pdf_crop_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    testWidgets('mixed 20-page PDF shows missing-page warning, crops page 3, and submits only single-question image', (
      tester,
    ) async {
      await _setViewport(tester, const Size(390, 844));
      final mixedPdfBytes = _buildTestPdf([_kTextStream, ...List.filled(19, _kImageStream)]);
      final channel = _FakePdfFilesChannel(pages: List.generate(20, (_) => (width: 595, height: 842)));
      EduIntakeResult? intakeResult;

      await tester.pumpWidget(
        _wrapHost(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              intakeResult = await showEduMaterialIntakeSheet(
                context,
                existingSubjects: const ['高数', '线性代数'],
                onPickFile: () async => (name: '高数期中卷.pdf', bytes: mixedPdfBytes),
                onAnalyzePreview: (name, bytes, text) async {
                  if (bytes != null && name.toLowerCase().endsWith('.png')) {
                    return EduIntakePreview(pageCount: 1, questionCount: 1, firstQuestionStem: '已载入裁切单题图「$name」');
                  }
                  final analyzed = EduMaterialIntakePipeline.analyze(fileName: name, bytes: bytes, rawText: text);
                  return EduIntakePreview.fromAnalyzed(analyzed);
                },
                onPickPdfPage: (ctx, {required fileName, required pdfBytes}) => showEduPdfPagePicker(
                  ctx,
                  fileName: fileName,
                  pdfBytes: pdfBytes,
                  filesChannel: channel,
                  tempDirectoryProvider: () async => tempDir,
                  desktopOverride: false,
                ),
              );
            },
            child: const Text('打开资料导入'),
          ),
        ),
      );

      await tester.tap(find.text('打开资料导入'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('点击选择试卷或课件文件'));
      await tester.pumpAndSettle();

      // Preview accurately shows original 20 pages vs 1 extracted text page + missing-page warning.
      expect(find.text('高数期中卷.pdf'), findsOneWidget);
      expect(find.textContaining('共 20 页（已提取 1 页文字）'), findsOneWidget);
      expect(find.textContaining('另有 19 页疑似扫描/图片页'), findsOneWidget);
      expect(find.byKey(const ValueKey('edu_intake_pick_pdf_page')), findsOneWidget);

      // Tap 按页截图裁题 -> select Page 3 -> apply crop in EduImageCropSheet.
      await tester.tap(find.byKey(const ValueKey('edu_intake_pick_pdf_page')));
      await tester.pump();
      await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_page_tile_2')).evaluate().isNotEmpty);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.ensureVisible(find.byKey(const ValueKey('edu_pdf_page_tile_2')));
      await tester.pump(const Duration(milliseconds: 50));

      await tester.tap(find.byKey(const ValueKey('edu_pdf_page_tile_2')));
      await tester.pump();
      await _pumpUntil(tester, () => find.byType(EduImageCropSheet).evaluate().isNotEmpty);

      await tester.tap(find.byKey(const ValueKey('edu_crop_apply')));
      await tester.pump();
      await _pumpUntil(tester, () => find.byType(EduImageCropSheet).evaluate().isEmpty);
      await _pumpUntil(tester, () => find.text('高数期中卷-P3.png').evaluate().isNotEmpty);
      await tester.pumpAndSettle();

      // Intake sheet automatically switched to the cropped single-question photo preview.
      expect(find.text('高数期中卷-P3.png'), findsOneWidget);
      expect(find.text('已载入裁切单题图「高数期中卷-P3.png」'), findsOneWidget);
      expect(channel.closeCount, 1);
      expect(tempDir.listSync(), isEmpty);

      // Launch masked practice -> only the cropped single-question PNG is returned and uploaded!
      await tester.tap(find.text('遮答案先试做'));
      await tester.pumpAndSettle();

      expect(intakeResult, isNotNull);
      expect(intakeResult!.sourceName, '高数期中卷-P3.png');
      expect(intakeResult!.imageName, '高数期中卷-P3.png');
      expect(intakeResult!.imageBytes, isNotNull);
      expect(intakeResult!.imageBytes, isNot(equals(mixedPdfBytes)));
      expect(img.decodePng(intakeResult!.imageBytes!), isNotNull);

      final analyzedFinal = EduMaterialIntakePipeline.analyze(
        fileName: intakeResult!.sourceName,
        bytes: intakeResult!.imageBytes,
        rawText: intakeResult!.rawText,
      );
      final upload = buildEduIntakeUploadPayload(result: intakeResult!, analyzed: analyzedFinal);
      expect(upload, isNotNull);
      expect(upload!.name, '高数期中卷-P3.png');
      expect(img.decodePng(upload.bytes), isNotNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('desktop intake never sends full PDF when 按页截图裁题 is unsupported', (tester) async {
      await _setViewport(tester, const Size(1024, 768));
      final scannedPdfBytes = _buildTestPdf(List.filled(6, _kImageStream));
      EduIntakeResult? intakeResult;

      await tester.pumpWidget(
        _wrapHost(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              intakeResult = await showEduMaterialIntakeSheet(
                context,
                onPickFile: () async => (name: '扫描卷.pdf', bytes: scannedPdfBytes),
                onPickPdfPage: (ctx, {required fileName, required pdfBytes}) => showEduPdfPagePicker(
                  ctx,
                  fileName: fileName,
                  pdfBytes: pdfBytes,
                  tempDirectoryProvider: () async => tempDir,
                  desktopOverride: true,
                ),
              );
            },
            child: const Text('桌面导入'),
          ),
        ),
      );

      await tester.tap(find.text('桌面导入'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('点击选择试卷或课件文件'));
      await tester.pumpAndSettle();

      // Local fallback preview also preserves real 6-page scanned count.
      expect(find.text('共 6 页（已提取 0 页文字）'), findsOneWidget);
      expect(find.text(kEduPdfScannedWarning), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('edu_intake_pick_pdf_page')));
      await tester.pumpAndSettle();

      expect(find.text(kEduPdfPagePickerDesktopNotice), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('edu_pdf_picker_unsupported_close')));
      await tester.pumpAndSettle();

      // Sheet remains open cleanly without silently submitting the 6-page PDF.
      expect(intakeResult, isNull);
      expect(find.byType(EduMaterialIntakeSheet), findsOneWidget);
      expect(tempDir.listSync(), isEmpty);
      expect(tester.takeException(), isNull);
    });
  });

  group('Review blockers: >200-page total count, char-truncation vs missing pages, and image preview', () {
    test('300-page PDF reports exact 300 source pages while capping extraction at 200', () {
      final streams = List<String>.generate(
        300,
        (i) => _textStream('Page ${i + 1}: Problem ${i + 1} solve x + ${i + 1} = 100'),
      );
      final pdfBytes = _buildTestPdf(streams);

      final extracted = extractMaterialBytes('large_300.pdf', pdfBytes);
      expect(extracted.sourcePageCount, 300);
      expect(extracted.totalSourcePageCount, 300);
      expect(extracted.resolvedInspectedPageCount, 200);
      expect(extracted.extractedTextPageCount, 200);
      expect(extracted.missingTextPageCount, 0);
      expect(extracted.truncated, isTrue);
      expect(extracted.warning, contains('仅处理了前 200 页'));
      expect(extracted.warning, isNot(contains('未提取到文字')));

      // Quick-reference prompt distinguishes 200 collected pages from 300 total source pages.
      final analyzed300 = EduMaterialIntakePipeline.analyze(fileName: 'large_300.pdf', bytes: pdfBytes);
      final quickPrompt = EduMaterialIntakePipeline.buildIntakePrompt(
        subject: '高等数学',
        analyzed: analyzed300,
        modeName: 'quickReference',
      );
      expect(quickPrompt, contains('资料：《large_300.pdf》（共 300 页）'));
      expect(quickPrompt, contains('等共 ${analyzed300.extracted.pages.length} 页（原文共 300 页）'));
      expect(quickPrompt, isNot(contains('等共 300 页')));
    });

    test('stream-only PDF without /Pages tree stops at 200 and leaves sourcePageCount unknown (null)', () {
      final pdf = StringBuffer()..writeln('%PDF-1.4');
      for (var i = 1; i <= 250; i++) {
        final stream = _textStream('Stream $i question body solve x = $i');
        pdf.writeln('$i 0 obj << /Length ${stream.length} >>\nstream\n$stream\nendstream\nendobj');
      }
      pdf.writeln('%%EOF');
      final bytes = Uint8List.fromList(latin1.encode(pdf.toString()));

      final extracted = extractMaterialBytes('stream_only_250.pdf', bytes);
      expect(extracted.sourcePageCount, isNull);
      expect(extracted.resolvedInspectedPageCount, 200);
      expect(extracted.extractedTextPageCount, 200);
      expect(extracted.missingTextPageCount, 0);
      expect(extracted.truncated, isTrue);
      expect(extracted.warning, contains('仅处理了前 200 页'));

      final analyzed = EduMaterialIntakePipeline.analyze(fileName: 'stream_only_250.pdf', bytes: bytes);
      final quickPrompt = EduMaterialIntakePipeline.buildIntakePrompt(
        subject: '高等数学',
        analyzed: analyzed,
        modeName: 'quickReference',
      );
      expect(quickPrompt, contains('已收录 ${analyzed.extracted.pages.length} 页，超出上限未完全扫描'));
      expect(quickPrompt, isNot(contains('共 250 页')));
    });

    test('char-truncated all-text PDF separates retained pages from missingTextPageCount', () {
      final longBody = List<String>.filled(40, 'Solve linear algebra matrix rank problem carefully.').join(' ');
      final streams = List<String>.generate(10, (i) => _textStream('Page ${i + 1}: $longBody'));
      final pdfBytes = _buildTestPdf(streams);

      final extracted = extractMaterialBytes('long_10.pdf', pdfBytes, maxChars: 2500);
      expect(extracted.sourcePageCount, 10);
      expect(extracted.resolvedInspectedPageCount, 10);
      expect(extracted.extractedTextPageCount, 10);
      expect(extracted.retainedTextPageCount, lessThan(10));
      expect(extracted.charTruncatedPageCount, 10 - extracted.retainedTextPageCount);
      expect(extracted.missingTextPageCount, 0);
      expect(extracted.truncated, isTrue);
      expect(extracted.warning, contains('超出部分已截断'));
      expect(extracted.warning, isNot(contains('未提取到文字')));

      final analyzed = EduMaterialIntakePipeline.analyze(fileName: 'long_10.pdf', bytes: pdfBytes, maxChars: 2500);
      final preview = EduIntakePreview.fromAnalyzed(analyzed);
      expect(preview.pageCount, 10);
      expect(preview.missingTextPageCount, 0);
      expect(preview.hasMissingTextPages, isFalse);
    });

    testWidgets('previewEduIntakeMaterial handles cropped PNG/JPG from chat entry without unsupported warning', (
      tester,
    ) async {
      await _setViewport(tester, const Size(390, 844));
      final pngBytes = _pagePng(pageIndex: 0, width: 120, height: 90);
      final jpgBytes = img.encodeJpg(img.Image(width: 120, height: 90));

      final pngPreview = previewEduIntakeMaterial('试卷-P2.png', pngBytes, null);
      expect(pngPreview.warning, isNull);
      expect(pngPreview.pageCount, 1);
      expect(pngPreview.questionCount, 1);
      expect(pngPreview.firstQuestionStem, contains('试卷-P2.png'));

      final jpgPreview = previewEduIntakeMaterial('试卷-P2.jpg', jpgBytes, '');
      expect(jpgPreview.warning, isNull);
      expect(jpgPreview.firstQuestionStem, contains('试卷-P2.jpg'));

      // Real intake sheet wired with previewEduIntakeMaterial (as used by ChatScreen & Drawer).
      final mixedPdf = _buildTestPdf([_textStream('1. Evaluate integral x dx'), _kImageStream]);
      final tempDir = Directory.systemTemp.createTempSync('edu_pdf_chat_preview_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final channel = _FakePdfFilesChannel(
        pages: const [(width: 595, height: 842), (width: 595, height: 842)],
      );

      await tester.pumpWidget(
        _wrapHost(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              await showEduMaterialIntakeSheet(
                context,
                onAnalyzePreview: (name, bytes, text) async => previewEduIntakeMaterial(name, bytes, text),
                onPickFile: () async => (name: '混合卷.pdf', bytes: mixedPdf),
                onPickPdfPage: (ctx, {required fileName, required pdfBytes}) => showEduPdfPagePicker(
                  ctx,
                  fileName: fileName,
                  pdfBytes: pdfBytes,
                  filesChannel: channel,
                  tempDirectoryProvider: () async => tempDir,
                  desktopOverride: false,
                ),
              );
            },
            child: const Text('真实入口'),
          ),
        ),
      );

      await tester.tap(find.text('真实入口'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('点击选择试卷或课件文件'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('edu_intake_pick_pdf_page')));
      await tester.pump();
      await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_page_tile_1')).evaluate().isNotEmpty);
      // Cancel crop once -> stays on page picker cleanly, then apply crop -> image preview loads without error.
      await tester.tap(find.byKey(const ValueKey('edu_pdf_page_tile_1')));
      await tester.pump();
      await _pumpUntil(tester, () => find.byType(EduImageCropSheet).evaluate().isNotEmpty);
      await tester.tap(find.byKey(const ValueKey('edu_crop_cancel')));
      await tester.pump();
      await _pumpUntil(tester, () => find.byType(EduImageCropSheet).evaluate().isEmpty);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('edu_pdf_page_tile_1')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('edu_pdf_page_tile_1')));
      await tester.pump();
      await _pumpUntil(tester, () => find.byType(EduImageCropSheet).evaluate().isNotEmpty);
      await tester.tap(find.byKey(const ValueKey('edu_crop_apply')));
      await tester.pump();
      await _pumpUntil(tester, () => find.byType(EduImageCropSheet).evaluate().isEmpty);
      await _pumpUntil(tester, () => find.text('混合卷-P2.png').evaluate().isNotEmpty);
      await tester.pumpAndSettle();

      expect(find.textContaining('已载入题目图片「混合卷-P2.png」'), findsOneWidget);
      expect(find.textContaining('暂不支持'), findsNothing);
      expect(tempDir.listSync(), isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('partial temp PDF write failure deletes partial file before picker closes', (tester) async {
      await _setViewport(tester, const Size(390, 844));
      final pdfBytes = _buildTestPdf([_kImageStream]);
      final tempDir = Directory.systemTemp.createTempSync('edu_pdf_partial_write_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final channel = _FakePdfFilesChannel(pages: const [(width: 595, height: 842)]);
      String? createdPath;
      ({String name, Uint8List bytes})? picked = (name: 'sentinel', bytes: Uint8List(0));
      var completed = false;

      await tester.pumpWidget(
        _wrapHost(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              picked = await showEduPdfPagePicker(
                context,
                fileName: '半写入.pdf',
                pdfBytes: pdfBytes,
                filesChannel: channel,
                tempDirectoryProvider: () async => tempDir,
                tempFileWriter: (file, bytes) async {
                  createdPath = file.path;
                  await file.writeAsBytes(bytes.sublist(0, math.min(16, bytes.length)), flush: true);
                  throw const FileSystemException('Simulated disk full during temp PDF write');
                },
                desktopOverride: false,
              );
              completed = true;
            },
            child: const Text('写入失败入口'),
          ),
        ),
      );

      await tester.tap(find.text('写入失败入口'));
      await tester.pump();
      await _pumpUntil(tester, () => find.byKey(const ValueKey('edu_pdf_picker_error_message')).evaluate().isNotEmpty);

      expect(createdPath, isNotNull);
      expect(File(createdPath!).existsSync(), isFalse);
      expect(tempDir.listSync(), isEmpty);

      await tester.tap(find.byKey(const ValueKey('edu_pdf_picker_error_close')));
      await tester.pump();
      await _pumpUntil(tester, () => completed);
      await tester.pumpAndSettle();

      expect(picked, isNull);
      expect(tempDir.listSync(), isEmpty);
      expect(tester.takeException(), isNull);
    });
  });
}
