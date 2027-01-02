// Mobile native PDF page picker with direct handoff to EduImageCropSheet.
//
// Reuses the existing `dsh/files` (`pdfInfo` / `pdfPage` / `pdfClose`) native
// renderer on Android, iOS, and HarmonyOS. Writes in-memory PDF bytes to a
// unique temporary file, serializes every channel call to avoid racing single-
// document native renderers, lazily renders visible thumbnails, renders the
// chosen page within an aspect-aware pixel budget, hands off to
// `showEduImageCropSheet`, and guarantees `pdfClose()` + temp-file deletion in
// all exit paths. Desktop and unsupported environments show a clear friendly
// notice and return `null` without ever forwarding the whole PDF.

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../desktop/platform.dart';
import '../../state/artifacts.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_image_crop_sheet.dart';
import 'edu_studio_tokens.dart';

/// Friendly notice displayed on desktop platforms where `dsh/files` does not
/// implement native PDF page rendering.
const String kEduPdfPagePickerDesktopNotice = '当前桌面端暂不支持 PDF 逐页渲染，请截单题图后切换到「拍照/选图」导入并框选裁剪';

/// Friendly notice displayed when the host platform raises
/// [MissingPluginException] for native PDF rendering.
const String kEduPdfPagePickerUnavailableNotice = '当前环境暂不支持 PDF 逐页渲染，请截单题图后切换到「拍照/选图」导入并框选裁剪';

/// Thumbnail raster width (px) for lazy page-grid previews.
const int kEduPdfThumbnailWidthPx = 240;

/// Maximum thumbnail long-edge pixels to protect tall pages during grid scroll.
const int kEduPdfThumbnailMaxLongEdgePx = 640;

/// Target high-resolution width (px) when rendering a selected page for cropping.
const int kEduPdfRenderTargetWidthPx = 1440;

/// Hard long-edge pixel budget when rendering a selected page to prevent OOM
/// on tall receipts or extreme aspect-ratio pages.
const int kEduPdfRenderMaxLongEdgePx = 2400;

const int _kMinPdfRenderWidthPx = 64;
const int _kMaxThumbCacheEntries = 24;
const int _kMaxHdCacheEntries = 4;
const double _kPreviewMinZoom = 1.0;
const double _kPreviewMaxZoom = 5.0;
const double _kPreviewDoubleTapZoom = 2.5;
const double _kPreviewZoomStep = 1.35;

/// Signature for launching the single-question crop studio.
typedef EduPdfCropSheetLauncher = Future<({String name, Uint8List bytes})?> Function(
  BuildContext context, {
  required String name,
  required Uint8List bytes,
});

/// Returns `true` on mobile platforms (Android / iOS / HarmonyOS) where
/// `dsh/files` provides native `pdfInfo`/`pdfPage`/`pdfClose`, and `false` on
/// desktop (`macOS` / `Windows` / `Linux`) or web.
bool supportsNativePdfPageRendering({bool? desktopOverride}) => !kIsWeb && !(desktopOverride ?? isDesktop);

/// Computes a safe raster width in `[64, targetWidth]` so neither width nor
/// projected height exceeds [maxLongEdge], preventing OOM on tall pages.
int computeEduPdfRenderWidth({
  required int pageWidth,
  required int pageHeight,
  int targetWidth = kEduPdfRenderTargetWidthPx,
  int maxLongEdge = kEduPdfRenderMaxLongEdgePx,
}) {
  final safeW = math.max(1, pageWidth);
  final safeH = math.max(1, pageHeight);
  final cappedTarget = math.min(targetWidth, maxLongEdge).clamp(_kMinPdfRenderWidthPx, maxLongEdge);
  final projectedHeight = (cappedTarget * safeH / safeW).round();
  if (projectedHeight <= maxLongEdge) return cappedTarget;
  final scaledWidth = (maxLongEdge * safeW / safeH).floor();
  return scaledWidth.clamp(_kMinPdfRenderWidthPx, cappedTarget);
}

/// Builds a page-image filename such as `高数期末卷-P3.png` from [pdfFileName]
/// and 1-based [pageNumber].
String buildEduPdfPageImageName(String pdfFileName, int pageNumber, {String extension = 'png'}) {
  final trimmed = pdfFileName.trim();
  final stem = trimmed.replaceFirst(RegExp(r'\.pdf$', caseSensitive: false), '').trim();
  final safeStem = stem.isEmpty ? 'PDF资料' : stem;
  final safePage = math.max(1, pageNumber);
  return '$safeStem-P$safePage.$extension';
}

/// Opens the native PDF page picker on mobile (rendering pages lazily via
/// [FilesChannel] and handing off to [showEduImageCropSheet]), or shows a clear
/// guidance modal on desktop/unsupported platforms and returns `null`.
///
/// Always calls [FilesChannel.pdfClose] and deletes the temporary PDF file in
/// `finally` before returning, regardless of confirmation, cancellation, or error.
Future<({String name, Uint8List bytes})?> showEduPdfPagePicker(
  BuildContext context, {
  required String fileName,
  required Uint8List pdfBytes,
  FilesChannel? filesChannel,
  Future<Directory> Function()? tempDirectoryProvider,
  @visibleForTesting Future<void> Function(File file, Uint8List bytes)? tempFileWriter,
  bool? desktopOverride,
  EduPdfCropSheetLauncher? cropSheetLauncher,
}) async {
  final nativeSupported = supportsNativePdfPageRendering(desktopOverride: desktopOverride);
  final session = nativeSupported
      ? _EduPdfRenderSession(
          channel: filesChannel ?? const FilesChannel(),
          tempDirectoryProvider: tempDirectoryProvider ?? getTemporaryDirectory,
          tempFileWriter: tempFileWriter,
        )
      : null;

  try {
    final size = MediaQuery.sizeOf(context);
    final reduced = AppMotion.reduced(context);
    final wide = size.width >= 760;

    if (wide) {
      final dialogWidth = math.min(720.0, size.width - 48);
      final dialogHeight = math.min(760.0, size.height - 48);
      final barrierLabel = MaterialLocalizations.of(context).modalBarrierDismissLabel;
      return await showGeneralDialog<({String name, Uint8List bytes})>(
        context: context,
        useRootNavigator: false,
        barrierDismissible: true,
        barrierLabel: barrierLabel,
        barrierColor: Colors.black.withValues(alpha: 0.42),
        transitionDuration: reduced ? Duration.zero : AppMotion.standard,
        pageBuilder: (dialogContext, _, _) => Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: dialogWidth, maxHeight: dialogHeight),
            child: _EduPdfPagePickerSheet(
              isDialog: true,
              fileName: fileName,
              pdfBytes: pdfBytes,
              session: session,
              cropSheetLauncher: cropSheetLauncher ?? showEduImageCropSheet,
            ),
          ),
        ),
        transitionBuilder: (dialogContext, animation, _, child) {
          if (reduced) return child;
          final curved = CurvedAnimation(parent: animation, curve: AppMotion.enter, reverseCurve: AppMotion.exit);
          return FadeTransition(
            opacity: curved,
            child: ScaleTransition(scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved), child: child),
          );
        },
      );
    }

    return await showModalBottomSheet<({String name, Uint8List bytes})>(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      elevation: 0,
      sheetAnimationStyle: reduced
          ? AnimationStyle.noAnimation
          : const AnimationStyle(
              duration: AppMotion.sheetIn,
              reverseDuration: AppMotion.sheetOut,
              curve: AppMotion.sheetRise,
              reverseCurve: AppMotion.sheetFall,
            ),
      builder: (sheetContext) {
        final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.92;
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: _EduPdfPagePickerSheet(
            isDialog: false,
            fileName: fileName,
            pdfBytes: pdfBytes,
            session: session,
            cropSheetLauncher: cropSheetLauncher ?? showEduImageCropSheet,
          ),
        );
      },
    );
  } finally {
    await session?.close();
  }
}

/// Serializes native `dsh/files` PDF operations (`pdfInfo`, `pdfPage`,
/// `pdfClose`) against a single temp PDF file and guarantees cleanup.
class _EduPdfRenderSession {
  _EduPdfRenderSession({
    required this.channel,
    required this.tempDirectoryProvider,
    Future<void> Function(File file, Uint8List bytes)? tempFileWriter,
  }) : _tempFileWriter = tempFileWriter ?? _defaultWriteTempFile;

  static int _tempFileSeq = 0;

  static Future<void> _defaultWriteTempFile(File file, Uint8List bytes) => file.writeAsBytes(bytes, flush: true);

  final FilesChannel channel;
  final Future<Directory> Function() tempDirectoryProvider;
  final Future<void> Function(File file, Uint8List bytes) _tempFileWriter;

  Future<void> _queue = Future<void>.value();
  File? _tempFile;
  bool _closed = false;
  bool _openedChannel = false;
  Future<void>? _closeFuture;

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stack) {
        completer.completeError(error, stack);
      }
    });
    return completer.future;
  }

  Future<List<({int width, int height})>> open(Uint8List pdfBytes) {
    return _enqueue(() async {
      if (_closed) throw StateError('PDF session already closed');
      if (pdfBytes.isEmpty) throw const FormatException('PDF 文件为空');
      final dir = await tempDirectoryProvider();
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final seq = ++_tempFileSeq;
      final file = File(
        '${dir.path}${Platform.pathSeparator}edu_pdf_picker_${DateTime.now().microsecondsSinceEpoch}_$seq.pdf',
      );
      // Register before writing so partial files created before an I/O failure
      // are always deleted during error cleanup or session disposal.
      _tempFile = file;
      try {
        await _tempFileWriter(file, pdfBytes);
      } catch (_) {
        await _deleteTempFile();
        rethrow;
      }
      if (_closed) {
        await _deleteTempFile();
        throw StateError('PDF session closed during setup');
      }
      _openedChannel = true;
      try {
        return await channel.pdfInfo(file.path);
      } catch (_) {
        await _closeNativeSafely();
        await _deleteTempFile();
        rethrow;
      }
    });
  }

  Future<Uint8List> renderPage(int index, int width) {
    return _enqueue(() async {
      final file = _tempFile;
      if (_closed || file == null) {
        throw StateError('PDF session is closed');
      }
      try {
        return await channel.pdfPage(file.path, index, width);
      } on MissingPluginException {
        await _closeNativeSafely();
        await _deleteTempFile();
        rethrow;
      }
    });
  }

  Future<void> close() {
    _closed = true;
    return _closeFuture ??= _enqueue(() async {
      await _closeNativeSafely();
      await _deleteTempFile();
    });
  }

  Future<void> _closeNativeSafely() async {
    if (!_openedChannel) return;
    _openedChannel = false;
    try {
      await channel.pdfClose();
    } catch (_) {
      // Never block temp-file cleanup or route disposal if native close fails.
    }
  }

  Future<void> _deleteTempFile() async {
    final file = _tempFile;
    _tempFile = null;
    if (file == null) return;
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Best-effort cleanup if the OS already reclaimed the temp file.
    }
  }
}

class _EduPdfPagePickerSheet extends StatefulWidget {
  const _EduPdfPagePickerSheet({
    required this.isDialog,
    required this.fileName,
    required this.pdfBytes,
    required this.session,
    required this.cropSheetLauncher,
  });

  final bool isDialog;
  final String fileName;
  final Uint8List pdfBytes;
  final _EduPdfRenderSession? session;
  final EduPdfCropSheetLauncher cropSheetLauncher;

  @override
  State<_EduPdfPagePickerSheet> createState() => _EduPdfPagePickerSheetState();
}

class _EduPdfPagePickerSheetState extends State<_EduPdfPagePickerSheet> {
  final LinkedHashMap<int, Uint8List> _thumbBytes = LinkedHashMap<int, Uint8List>();
  final Map<int, MemoryImage> _thumbImages = <int, MemoryImage>{};
  final LinkedHashMap<int, Uint8List> _hdBytes = LinkedHashMap<int, Uint8List>();
  final _pendingHd = <int, Future<Uint8List>>{};
  final Set<int> _loadingThumbs = <int>{};
  final Set<int> _failedThumbs = <int>{};

  bool _loadingInfo = false;
  List<({int width, int height})>? _pages;
  String? _unsupportedNotice;
  String? _fatalError;
  String? _actionError;
  int? _renderingPageIndex;
  bool _launchingCrop = false;
  bool _previewingPage = false;

  @override
  void initState() {
    super.initState();
    final session = widget.session;
    if (session == null) {
      _unsupportedNotice = kEduPdfPagePickerDesktopNotice;
    } else {
      _loadingInfo = true;
      unawaited(_loadPdfInfo(session));
    }
  }

  @override
  void dispose() {
    for (final image in _thumbImages.values) {
      PaintingBinding.instance.imageCache.evict(image, includeLive: false);
    }
    _thumbImages.clear();
    _thumbBytes.clear();
    _hdBytes.clear();
    _pendingHd.clear();
    if (widget.session case final session?) {
      unawaited(session.close());
    }
    super.dispose();
  }

  Future<void> _loadPdfInfo(_EduPdfRenderSession session) async {
    try {
      final pages = await session.open(widget.pdfBytes);
      if (!mounted) return;
      if (pages.isEmpty) {
        setState(() {
          _loadingInfo = false;
          _fatalError = '未能读取该 PDF 的页面内容，可截单题图后切换到「拍照/选图」导入。';
        });
        return;
      }
      setState(() {
        _loadingInfo = false;
        _pages = pages;
      });
    } on MissingPluginException {
      if (!mounted) return;
      setState(() {
        _loadingInfo = false;
        _unsupportedNotice = kEduPdfPagePickerUnavailableNotice;
      });
    } on PlatformException catch (error) {
      if (!mounted) return;
      final detail = error.message?.trim();
      setState(() {
        _loadingInfo = false;
        _fatalError = (detail != null && detail.isNotEmpty)
            ? '无法打开该 PDF（$detail），可截单题图后切换到「拍照/选图」导入。'
            : '无法渲染该 PDF 页面，请检查文件是否加密或损坏，也可截单题图后切换到「拍照/选图」导入。';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingInfo = false;
        _fatalError = '无法读取该 PDF 页面，请重试或截单题图后切换到「拍照/选图」导入。';
      });
    }
  }

  void _ensureThumbnailRequested(int index) {
    final session = widget.session;
    final pages = _pages;
    if (session == null || pages == null || index < 0 || index >= pages.length) return;
    if (_thumbBytes.containsKey(index) || _loadingThumbs.contains(index) || _failedThumbs.contains(index)) {
      return;
    }
    _loadingThumbs.add(index);
    final page = pages[index];
    final thumbWidth = computeEduPdfRenderWidth(
      pageWidth: page.width,
      pageHeight: page.height,
      targetWidth: kEduPdfThumbnailWidthPx,
      maxLongEdge: kEduPdfThumbnailMaxLongEdgePx,
    );
    unawaited(_fetchThumbnail(session, index, thumbWidth));
  }

  Future<void> _fetchThumbnail(_EduPdfRenderSession session, int index, int width) async {
    try {
      final bytes = await session.renderPage(index, width);
      if (!mounted) return;
      _loadingThumbs.remove(index);
      if (bytes.isEmpty) {
        setState(() => _failedThumbs.add(index));
        return;
      }
      _storeThumbnail(index, bytes);
      setState(() {});
    } on MissingPluginException {
      if (!mounted) return;
      _loadingThumbs.remove(index);
      setState(() {
        _pages = null;
        _unsupportedNotice = kEduPdfPagePickerUnavailableNotice;
      });
    } catch (_) {
      if (!mounted) return;
      _loadingThumbs.remove(index);
      setState(() => _failedThumbs.add(index));
    }
  }

  void _storeThumbnail(int index, Uint8List bytes) {
    _thumbBytes.remove(index);
    _thumbBytes[index] = bytes;
    final oldImage = _thumbImages.remove(index);
    if (oldImage != null) {
      PaintingBinding.instance.imageCache.evict(oldImage, includeLive: false);
    }
    _thumbImages[index] = MemoryImage(bytes);

    while (_thumbBytes.length > _kMaxThumbCacheEntries) {
      final oldestKey = _thumbBytes.keys.first;
      _thumbBytes.remove(oldestKey);
      final evicted = _thumbImages.remove(oldestKey);
      if (evicted != null) {
        PaintingBinding.instance.imageCache.evict(evicted, includeLive: false);
      }
    }
  }

  Uint8List? _readHdBytes(int index) {
    final bytes = _hdBytes.remove(index);
    if (bytes == null || bytes.isEmpty) return null;
    _hdBytes[index] = bytes;
    return bytes;
  }

  void _storeHdBytes(int index, Uint8List bytes) {
    _hdBytes.remove(index);
    _hdBytes[index] = bytes;
    while (_hdBytes.length > _kMaxHdCacheEntries) {
      _hdBytes.remove(_hdBytes.keys.first);
    }
  }

  Future<Uint8List> _renderHdPage(_EduPdfRenderSession session, List<({int width, int height})> pages, int index) async {
    final cached = _readHdBytes(index);
    if (cached != null) return cached;
    final page = pages[index];
    final renderWidth = computeEduPdfRenderWidth(
      pageWidth: page.width,
      pageHeight: page.height,
      targetWidth: kEduPdfRenderTargetWidthPx,
      maxLongEdge: kEduPdfRenderMaxLongEdgePx,
    );
    // Revisiting a page can race its first render in the native queue.
    return _pendingHd.putIfAbsent(index, () async {
      try {
        final bytes = await session.renderPage(index, renderWidth);
        if (mounted && identical(session, widget.session) && bytes.isNotEmpty) {
          _storeHdBytes(index, bytes);
        }
        return bytes;
      } finally {
        _pendingHd.remove(index);
      }
    });
  }

  Future<void> _openPagePreview(int index) async {
    final session = widget.session;
    final pages = _pages;
    if (session == null || pages == null || index < 0 || index >= pages.length) return;
    if (_renderingPageIndex != null || _launchingCrop || _previewingPage) return;

    setState(() {
      _previewingPage = true;
      _actionError = null;
    });

    final reduced = AppMotion.reduced(context);
    final barrierLabel = MaterialLocalizations.of(context).modalBarrierDismissLabel;
    ({int pageIndex, bool openCrop, Uint8List? bytes})? action;
    try {
      action = await showGeneralDialog<({int pageIndex, bool openCrop, Uint8List? bytes})>(
        context: context,
        useRootNavigator: false,
        barrierDismissible: true,
        barrierLabel: barrierLabel,
        barrierColor: Colors.black.withValues(alpha: 0.78),
        transitionDuration: reduced ? Duration.zero : AppMotion.standard,
        pageBuilder: (dialogContext, _, _) => _EduPdfPageZoomPreviewDialog(
          fileName: widget.fileName,
          pageCount: pages.length,
          initialIndex: index,
          thumbnailFor: (i) => _thumbImages[i],
          cachedHdFor: _readHdBytes,
          renderHdPage: (i) => _renderHdPage(session, pages, i),
          onUnsupported: () {
            if (!mounted) return;
            setState(() {
              _pages = null;
              _unsupportedNotice = kEduPdfPagePickerUnavailableNotice;
            });
          },
        ),
        transitionBuilder: (dialogContext, animation, _, child) {
          if (reduced) return child;
          return FadeTransition(opacity: CurvedAnimation(parent: animation, curve: AppMotion.enter), child: child);
        },
      );
    } finally {
      if (mounted) {
        setState(() => _previewingPage = false);
      }
    }

    if (!mounted || action == null || ModalRoute.of(context)?.isCurrent != true) return;
    await _selectPage(action.pageIndex, openCrop: action.openCrop, preRenderedBytes: action.bytes);
  }

  Future<void> _selectPage(int index, {required bool openCrop, Uint8List? preRenderedBytes}) async {
    final session = widget.session;
    final pages = _pages;
    if (session == null || pages == null || index < 0 || index >= pages.length) return;
    if (_renderingPageIndex != null || _launchingCrop || _previewingPage) return;

    final existingHd = (preRenderedBytes != null && preRenderedBytes.isNotEmpty)
        ? preRenderedBytes
        : _readHdBytes(index);

    if (existingHd == null) {
      setState(() {
        _renderingPageIndex = index;
        _actionError = null;
      });
    } else {
      setState(() => _actionError = null);
    }

    try {
      final hdBytes = existingHd ?? await _renderHdPage(session, pages, index);
      if (!mounted) return;
      if (ModalRoute.of(context)?.isCurrent != true) {
        setState(() => _renderingPageIndex = null);
        return;
      }
      if (hdBytes.isEmpty) {
        setState(() {
          _renderingPageIndex = null;
          _actionError = '第 ${index + 1} 页渲染结果为空，请重试或改用截图导入。';
        });
        return;
      }

      final pageName = buildEduPdfPageImageName(widget.fileName, index + 1);
      if (!openCrop) {
        Navigator.of(context).pop((name: pageName, bytes: hdBytes));
        return;
      }

      setState(() {
        _renderingPageIndex = null;
        _launchingCrop = true;
      });
      final cropped = await widget.cropSheetLauncher(context, name: pageName, bytes: hdBytes);
      if (!mounted) return;
      setState(() => _launchingCrop = false);
      if (cropped != null && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop(cropped);
      }
    } on MissingPluginException {
      if (!mounted) return;
      setState(() {
        _renderingPageIndex = null;
        _launchingCrop = false;
        _pages = null;
        _unsupportedNotice = kEduPdfPagePickerUnavailableNotice;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _renderingPageIndex = null;
        _launchingCrop = false;
        _actionError = '第 ${index + 1} 页高清渲染失败，请重试或截单题图后切换到「拍照/选图」导入。';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = EduStudioPalette.of(context);
    final borderRadius = widget.isDialog
        ? AppShape.radiusXl
        : const BorderRadius.vertical(top: Radius.circular(AppShape.xl));
    final busy = _renderingPageIndex != null || _launchingCrop || _previewingPage;

    return PopScope<Object?>(
      canPop: !busy,
      child: Material(
        color: palette.canvas,
        shape: SquircleBorder(
          borderRadius: borderRadius,
          side: BorderSide(color: palette.hairline),
        ),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          top: false,
          bottom: true,
          child: Column(
            mainAxisSize: _pages != null ? MainAxisSize.max : MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!widget.isDialog)
                Padding(
                  padding: const EdgeInsets.only(top: 10, bottom: 2),
                  child: Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: palette.inkTertiary.withValues(alpha: 0.32),
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                ),
              _buildHeader(theme, palette, busy),
              Divider(height: 1, thickness: 1, color: palette.hairline),
              if (_unsupportedNotice != null)
                _buildNoticeBody(
                  theme: theme,
                  palette: palette,
                  icon: AppIcons.unsupported,
                  title: '暂不支持 PDF 逐页渲染',
                  message: _unsupportedNotice!,
                  messageKey: const ValueKey('edu_pdf_picker_unsupported_message'),
                  buttonKey: const ValueKey('edu_pdf_picker_unsupported_close'),
                  buttonLabel: '知道了',
                )
              else if (_fatalError != null)
                _buildNoticeBody(
                  theme: theme,
                  palette: palette,
                  icon: AppIcons.warning,
                  title: '未能加载 PDF 页面',
                  message: _fatalError!,
                  messageKey: const ValueKey('edu_pdf_picker_error_message'),
                  buttonKey: const ValueKey('edu_pdf_picker_error_close'),
                  buttonLabel: '关闭',
                )
              else if (_loadingInfo)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.xl * 2),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2.4, color: palette.accent),
                      ),
                      const SizedBox(height: AppSpace.md),
                      Text('正在读取 PDF 页面列表…', style: theme.textTheme.bodySmall?.copyWith(color: palette.inkSecondary)),
                    ],
                  ),
                )
              else
                Expanded(child: _buildGridStage(theme, palette)),
              if (_pages != null) ...[
                Divider(height: 1, thickness: 1, color: palette.hairline),
                _buildFooter(theme, palette, busy),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(ThemeData theme, EduStudioPalette palette, bool busy) {
    final pageCount = _pages?.length;
    final subtitle = pageCount != null ? '${widget.fileName} · 共 $pageCount 页，点击页面框选单题' : widget.fileName;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.sm, AppSpace.md),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: ShapeDecoration(
              color: palette.accentContainer,
              shape: AppShape.outlined(palette.accent.withValues(alpha: 0.3), radius: AppShape.sm),
            ),
            child: Icon(AppIcons.pdf, size: 19, color: palette.accent),
          ),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '按页截图裁题',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(color: palette.ink, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: palette.inkSecondary),
                ),
              ],
            ),
          ),
          IconButton(
            key: const ValueKey('edu_pdf_picker_close'),
            tooltip: '关闭',
            onPressed: busy ? null : () => Navigator.of(context).pop(),
            icon: Icon(AppIcons.close, size: 18, color: palette.inkSecondary),
          ),
        ],
      ),
    );
  }

  Widget _buildNoticeBody({
    required ThemeData theme,
    required EduStudioPalette palette,
    required IconData icon,
    required String title,
    required String message,
    required Key messageKey,
    required Key buttonKey,
    required String buttonLabel,
  }) {
    return Padding(
      padding: const EdgeInsets.all(AppSpace.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: ShapeDecoration(
              color: palette.amberContainer,
              shape: AppShape.outlined(palette.amber.withValues(alpha: 0.35), radius: AppShape.md),
            ),
            child: Icon(icon, size: 24, color: palette.amber),
          ),
          const SizedBox(height: AppSpace.md),
          Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleSmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: AppSpace.sm),
          Text(
            message,
            key: messageKey,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: palette.inkSecondary, height: 1.5),
          ),
          const SizedBox(height: AppSpace.lg),
          FilledButton(
            key: buttonKey,
            onPressed: () => Navigator.of(context).pop(),
            style: FilledButton.styleFrom(
              backgroundColor: palette.accent,
              foregroundColor: palette.onAccent,
              shape: const SquircleBorder(borderRadius: AppShape.radiusMd),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 11),
            ),
            child: Text(buttonLabel),
          ),
        ],
      ),
    );
  }

  Widget _buildGridStage(ThemeData theme, EduStudioPalette palette) {
    final pages = _pages!;
    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_actionError != null)
              Container(
                margin: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, 0),
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: 8),
                decoration: ShapeDecoration(
                  color: palette.amberContainer,
                  shape: AppShape.outlined(palette.amber.withValues(alpha: 0.4), radius: AppShape.sm),
                ),
                child: Row(
                  children: [
                    Icon(AppIcons.warning, size: 15, color: palette.onAmberContainer),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _actionError!,
                        style: theme.textTheme.bodySmall?.copyWith(color: palette.onAmberContainer),
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final columns = constraints.maxWidth >= 540 ? 3 : 2;
                  return GridView.builder(
                    key: const ValueKey('edu_pdf_page_grid'),
                    padding: const EdgeInsets.all(AppSpace.lg),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      crossAxisSpacing: AppSpace.md,
                      mainAxisSpacing: AppSpace.md,
                      childAspectRatio: 0.66,
                    ),
                    itemCount: pages.length,
                    itemBuilder: (context, index) => _PdfPageTile(
                      key: ValueKey('edu_pdf_page_tile_$index'),
                      index: index,
                      image: _thumbImages[index],
                      failed: _failedThumbs.contains(index),
                      palette: palette,
                      onVisible: () => _ensureThumbnailRequested(index),
                      onTapPreview: () => _openPagePreview(index),
                      onTapCrop: () => _selectPage(index, openCrop: true),
                      onTapFullPage: () => _selectPage(index, openCrop: false),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
        if (_renderingPageIndex != null)
          Positioned.fill(
            child: ColoredBox(
              color: Colors.black.withValues(alpha: 0.36),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.md),
                  decoration: ShapeDecoration(
                    color: palette.card,
                    shape: AppShape.outlined(palette.hairline, radius: AppShape.lg),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2.2, color: palette.accent),
                      ),
                      const SizedBox(width: AppSpace.md),
                      Text(
                        '正在高清渲染第 ${_renderingPageIndex! + 1} 页…',
                        style: theme.textTheme.bodySmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w500),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildFooter(ThemeData theme, EduStudioPalette palette, bool busy) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.md),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '点选页面进入框选裁题，仅发送单题图片',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: palette.inkSecondary),
            ),
          ),
          const SizedBox(width: AppSpace.sm),
          TextButton(
            key: const ValueKey('edu_pdf_picker_cancel'),
            onPressed: busy ? null : () => Navigator.of(context).pop(),
            style: TextButton.styleFrom(foregroundColor: palette.inkSecondary),
            child: const Text('取消'),
          ),
        ],
      ),
    );
  }
}

class _PdfPageTile extends StatefulWidget {
  const _PdfPageTile({
    super.key,
    required this.index,
    required this.image,
    required this.failed,
    required this.palette,
    required this.onVisible,
    required this.onTapPreview,
    required this.onTapCrop,
    required this.onTapFullPage,
  });

  final int index;
  final MemoryImage? image;
  final bool failed;
  final EduStudioPalette palette;
  final VoidCallback onVisible;
  final VoidCallback onTapPreview;
  final VoidCallback onTapCrop;
  final VoidCallback onTapFullPage;

  @override
  State<_PdfPageTile> createState() => _PdfPageTileState();
}

class _PdfPageTileState extends State<_PdfPageTile> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onVisible();
    });
  }

  @override
  void didUpdateWidget(_PdfPageTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index && widget.image == null && !widget.failed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onVisible();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = widget.palette;
    final pageNum = widget.index + 1;

    return Material(
      color: palette.card,
      shape: AppShape.outlined(palette.hairline, radius: AppShape.md),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                InkWell(
                  onTap: widget.onTapCrop,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(
                        color: Colors.white,
                        child: widget.image != null
                            ? Image(
                                image: widget.image!,
                                fit: BoxFit.contain,
                                gaplessPlayback: true,
                                errorBuilder: (_, _, _) =>
                                    Center(child: Icon(AppIcons.imageBroken, size: 24, color: palette.inkTertiary)),
                              )
                            : Center(
                                child: widget.failed
                                    ? Icon(AppIcons.imageBroken, size: 24, color: palette.inkTertiary)
                                    : SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: palette.accent),
                                      ),
                              ),
                      ),
                      Positioned(
                        top: 6,
                        left: 6,
                        right: kMinInteractiveDimension + 6,
                        child: Align(
                          alignment: Alignment.topLeft,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.64),
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Text(
                                '第 $pageNum 页',
                                style: AppType.tabular(
                                  (theme.textTheme.labelSmall ?? const TextStyle(fontSize: 11)).copyWith(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  top: 0,
                  right: 0,
                  width: kMinInteractiveDimension,
                  height: kMinInteractiveDimension,
                  child: IconButton(
                    key: ValueKey('edu_pdf_preview_page_${widget.index}'),
                    tooltip: '放大预览第 $pageNum 页',
                    onPressed: widget.onTapPreview,
                    icon: CircleAvatar(
                      radius: 16,
                      backgroundColor: Colors.black.withValues(alpha: 0.64),
                      child: const Icon(AppIcons.search, size: 18, color: Colors.white),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, thickness: 1, color: palette.hairline),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    borderRadius: AppShape.radiusSm,
                    onTap: widget.onTapCrop,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(AppIcons.fullscreen, size: 13, color: palette.accent),
                            const SizedBox(width: 3),
                            Text(
                              '框选裁题',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: palette.accent,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                TextButton(
                  key: ValueKey('edu_pdf_use_full_page_${widget.index}'),
                  onPressed: widget.onTapFullPage,
                  style: TextButton.styleFrom(
                    foregroundColor: palette.inkSecondary,
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    minimumSize: Size.zero,
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                  ),
                  child: Text('整页使用', style: theme.textTheme.labelSmall?.copyWith(color: palette.inkSecondary)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EduPdfPageZoomPreviewDialog extends StatefulWidget {
  const _EduPdfPageZoomPreviewDialog({
    required this.fileName,
    required this.pageCount,
    required this.initialIndex,
    required this.thumbnailFor,
    required this.cachedHdFor,
    required this.renderHdPage,
    required this.onUnsupported,
  });

  final String fileName;
  final int pageCount;
  final int initialIndex;
  final MemoryImage? Function(int index) thumbnailFor;
  final Uint8List? Function(int index) cachedHdFor;
  final Future<Uint8List> Function(int index) renderHdPage;
  final VoidCallback onUnsupported;

  @override
  State<_EduPdfPageZoomPreviewDialog> createState() => _EduPdfPageZoomPreviewDialogState();
}

class _EduPdfPageZoomPreviewDialogState extends State<_EduPdfPageZoomPreviewDialog>
    with SingleTickerProviderStateMixin {
  final TransformationController _transformController = TransformationController();
  late final AnimationController _animController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  )..addListener(_onAnimTick);

  Matrix4 _animFrom = Matrix4.identity();
  Matrix4 _animTo = Matrix4.identity();

  late int _pageIndex = widget.initialIndex.clamp(0, math.max(0, widget.pageCount - 1));
  int _loadGeneration = 0;
  bool _loadingHd = false;
  String? _errorMessage;
  Uint8List? _hdBytes;
  MemoryImage? _hdImage;
  Size _viewportSize = Size.zero;
  double _currentScale = 1.0;
  Offset? _doubleTapDownLocal;

  @override
  void initState() {
    super.initState();
    _transformController.addListener(_onTransformChanged);
    unawaited(_loadPage(_pageIndex, notifySync: false));
  }

  @override
  void dispose() {
    _evictHdImage();
    _animController.removeListener(_onAnimTick);
    _animController.dispose();
    _transformController.removeListener(_onTransformChanged);
    _transformController.dispose();
    super.dispose();
  }

  void _evictHdImage() {
    final old = _hdImage;
    _hdImage = null;
    if (old != null) {
      PaintingBinding.instance.imageCache.evict(old, includeLive: false);
    }
  }

  void _onTransformChanged() {
    final nextScale = _transformController.value.getMaxScaleOnAxis();
    final safeScale = nextScale.isFinite && nextScale > 0 ? nextScale : 1.0;
    if ((safeScale - _currentScale).abs() > 0.005 && mounted) {
      setState(() => _currentScale = safeScale);
    }
  }

  void _onAnimTick() {
    final t = Curves.easeOutCubic.transform(_animController.value);
    final fromScale = _animFrom.getMaxScaleOnAxis();
    final toScale = _animTo.getMaxScaleOnAxis();
    final scale = fromScale + (toScale - fromScale) * t;
    final tx = _animFrom.storage[12] + (_animTo.storage[12] - _animFrom.storage[12]) * t;
    final ty = _animFrom.storage[13] + (_animTo.storage[13] - _animFrom.storage[13]) * t;
    _transformController.value = _buildPreviewMatrix(scale: scale, tx: tx, ty: ty);
  }

  Matrix4 _buildPreviewMatrix({required double scale, required double tx, required double ty}) {
    final m = Matrix4.identity();
    m.storage[0] = scale;
    m.storage[5] = scale;
    m.storage[12] = tx;
    m.storage[13] = ty;
    return m;
  }

  Matrix4 _clampedFocalMatrix({required double targetScale, required Offset focalPoint}) {
    if (_viewportSize.width <= 0 || _viewportSize.height <= 0) {
      return Matrix4.identity();
    }
    final clampedScale = targetScale.clamp(_kPreviewMinZoom, _kPreviewMaxZoom).toDouble();
    if (clampedScale <= _kPreviewMinZoom + 0.001) {
      return Matrix4.identity();
    }
    final cur = _transformController.value;
    final curScale = cur.getMaxScaleOnAxis().clamp(_kPreviewMinZoom, _kPreviewMaxZoom).toDouble();
    final curTx = cur.storage[12];
    final curTy = cur.storage[13];
    final fx = focalPoint.dx.clamp(0.0, _viewportSize.width).toDouble();
    final fy = focalPoint.dy.clamp(0.0, _viewportSize.height).toDouble();
    final childX = (fx - curTx) / curScale;
    final childY = (fy - curTy) / curScale;
    final minTx = math.min(0.0, _viewportSize.width - _viewportSize.width * clampedScale);
    final minTy = math.min(0.0, _viewportSize.height - _viewportSize.height * clampedScale);
    final tx = (fx - childX * clampedScale).clamp(minTx, 0.0).toDouble();
    final ty = (fy - childY * clampedScale).clamp(minTy, 0.0).toDouble();
    return _buildPreviewMatrix(scale: clampedScale, tx: tx, ty: ty);
  }

  void _animateToMatrix(Matrix4 target) {
    final reduced = mounted && AppMotion.reduced(context);
    if (reduced) {
      _animController.stop();
      _transformController.value = target;
      return;
    }
    _animFrom = Matrix4.copy(_transformController.value);
    _animTo = target;
    _animController.forward(from: 0.0);
  }

  void _zoomByFactor(double factor) {
    if (_viewportSize.width <= 0 || _viewportSize.height <= 0) return;
    final targetScale = (_currentScale * factor).clamp(_kPreviewMinZoom, _kPreviewMaxZoom).toDouble();
    final target = _clampedFocalMatrix(
      targetScale: targetScale,
      focalPoint: Offset(_viewportSize.width * 0.5, _viewportSize.height * 0.5),
    );
    _animateToMatrix(target);
  }

  void _resetZoom() {
    _animateToMatrix(Matrix4.identity());
  }

  void _handleDoubleTap() {
    if (_viewportSize.width <= 0 || _viewportSize.height <= 0) return;
    if (_currentScale > 1.15) {
      _resetZoom();
      return;
    }
    final focal = _doubleTapDownLocal ?? Offset(_viewportSize.width * 0.5, _viewportSize.height * 0.5);
    _animateToMatrix(_clampedFocalMatrix(targetScale: _kPreviewDoubleTapZoom, focalPoint: focal));
  }

  Future<void> _loadPage(int index, {bool notifySync = true}) async {
    final gen = ++_loadGeneration;
    _animController.stop();
    _transformController.value = Matrix4.identity();
    _currentScale = 1.0;

    final cached = widget.cachedHdFor(index);
    if (cached != null && cached.isNotEmpty) {
      _evictHdImage();
      _hdBytes = cached;
      _hdImage = MemoryImage(cached);
      if (notifySync && mounted) {
        setState(() {
          _pageIndex = index;
          _loadingHd = false;
          _errorMessage = null;
        });
      } else {
        _pageIndex = index;
        _loadingHd = false;
        _errorMessage = null;
      }
      return;
    }

    _evictHdImage();
    _hdBytes = null;
    if (notifySync && mounted) {
      setState(() {
        _pageIndex = index;
        _loadingHd = true;
        _errorMessage = null;
      });
    } else {
      _pageIndex = index;
      _loadingHd = true;
      _errorMessage = null;
    }

    try {
      final bytes = await widget.renderHdPage(index);
      if (!mounted || gen != _loadGeneration) return;
      if (bytes.isEmpty) {
        setState(() {
          _loadingHd = false;
          _errorMessage = '第 ${index + 1} 页高清渲染结果为空，请重试。';
        });
        return;
      }
      _evictHdImage();
      _hdBytes = bytes;
      _hdImage = MemoryImage(bytes);
      setState(() {
        _loadingHd = false;
        _errorMessage = null;
      });
    } on MissingPluginException {
      if (!mounted || gen != _loadGeneration) return;
      widget.onUnsupported();
      _closePreview();
    } catch (_) {
      if (!mounted || gen != _loadGeneration) return;
      setState(() {
        _loadingHd = false;
        _errorMessage = '第 ${index + 1} 页高清渲染失败，可点击重试或返回选页。';
      });
    }
  }

  void _closePreview({bool? openCrop}) {
    // The outgoing dialog remains mounted until its reverse animation ends.
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    Navigator.of(context).pop(openCrop == null ? null : (pageIndex: _pageIndex, openCrop: openCrop, bytes: _hdBytes));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = EduStudioPalette.of(context);
    final displayImage = _hdImage ?? widget.thumbnailFor(_pageIndex);
    final pageNum = _pageIndex + 1;
    final canPrev = _pageIndex > 0;
    final canNext = _pageIndex + 1 < widget.pageCount;

    return Scaffold(
      key: const ValueKey('edu_pdf_zoom_preview_dialog'),
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.sm, AppSpace.sm),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          widget.fileName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '第 $pageNum / ${widget.pageCount} 页 · 双指捏合、拖动或双击放大查看文字',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.tabular(
                            (theme.textTheme.bodySmall ?? const TextStyle(fontSize: 12)).copyWith(
                              color: Colors.white.withValues(alpha: 0.78),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('edu_pdf_preview_close'),
                    tooltip: '关闭预览',
                    onPressed: _closePreview,
                    icon: const Icon(AppIcons.close, color: Colors.white, size: 20),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    _viewportSize = constraints.biggest;
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        if (displayImage != null)
                          GestureDetector(
                            onDoubleTapDown: (details) => _doubleTapDownLocal = details.localPosition,
                            onDoubleTap: _handleDoubleTap,
                            child: InteractiveViewer(
                              key: const ValueKey('edu_pdf_preview_viewer'),
                              transformationController: _transformController,
                              minScale: _kPreviewMinZoom,
                              maxScale: _kPreviewMaxZoom,
                              panEnabled: true,
                              scaleEnabled: true,
                              boundaryMargin: EdgeInsets.zero,
                              onInteractionStart: (_) => _animController.stop(),
                              child: SizedBox(
                                width: _viewportSize.width,
                                height: _viewportSize.height,
                                child: Center(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Image(
                                      key: ValueKey('edu_pdf_preview_image_${_pageIndex}_${_hdImage != null ? 'hd' : 'thumb'}'),
                                      image: displayImage,
                                      fit: BoxFit.contain,
                                      gaplessPlayback: true,
                                      semanticLabel: '第 $pageNum 页预览',
                                      errorBuilder: (_, _, _) => const Center(
                                        child: Icon(AppIcons.imageBroken, size: 32, color: Colors.white70),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          )
                        else
                          Center(
                            child: _errorMessage != null
                                ? Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(AppIcons.imageBroken, size: 32, color: Colors.white70),
                                      const SizedBox(height: AppSpace.sm),
                                      Text(
                                        _errorMessage!,
                                        textAlign: TextAlign.center,
                                        style: theme.textTheme.bodySmall?.copyWith(color: Colors.white),
                                      ),
                                      const SizedBox(height: AppSpace.sm),
                                      OutlinedButton(
                                        onPressed: () => unawaited(_loadPage(_pageIndex)),
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: Colors.white,
                                          side: const BorderSide(color: Colors.white54),
                                        ),
                                        child: const Text('重试渲染'),
                                      ),
                                    ],
                                  )
                                : const CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                          ),
                        if (_loadingHd)
                          Positioned(
                            top: AppSpace.sm,
                            left: 0,
                            right: 0,
                            child: Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.68),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const SizedBox(
                                      width: 13,
                                      height: 13,
                                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      '正在高清渲染第 $pageNum 页…',
                                      style: theme.textTheme.labelSmall?.copyWith(color: Colors.white),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        if (_errorMessage != null && displayImage != null)
                          Positioned(
                            top: AppSpace.sm,
                            left: AppSpace.md,
                            right: AppSpace.md,
                            child: Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.error,
                                  borderRadius: BorderRadius.circular(AppShape.sm),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        _errorMessage!,
                                        style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onError),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    TextButton(
                                      onPressed: () => unawaited(_loadPage(_pageIndex)),
                                      style: TextButton.styleFrom(
                                        foregroundColor: theme.colorScheme.onError,
                                        minimumSize: Size.zero,
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      child: const Text('重试'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpace.md, AppSpace.sm, AppSpace.md, AppSpace.md),
              child: Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppSpace.sm,
                runSpacing: AppSpace.sm,
                children: [
                  if (widget.pageCount > 1)
                    Material(
                      color: Colors.black.withValues(alpha: 0.62),
                      shape: StadiumBorder(side: BorderSide(color: Colors.white.withValues(alpha: 0.16))),
                      clipBehavior: Clip.antiAlias,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            key: const ValueKey('edu_pdf_preview_prev_page'),
                            tooltip: '上一页',
                            visualDensity: VisualDensity.compact,
                            onPressed: canPrev ? () => unawaited(_loadPage(_pageIndex - 1)) : null,
                            icon: Icon(AppIcons.back, size: 16, color: canPrev ? Colors.white : Colors.white38),
                          ),
                          Text(
                            '$pageNum/${widget.pageCount}',
                            style: AppType.tabular(
                              (theme.textTheme.labelMedium ?? const TextStyle(fontSize: 12)).copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          IconButton(
                            key: const ValueKey('edu_pdf_preview_next_page'),
                            tooltip: '下一页',
                            visualDensity: VisualDensity.compact,
                            onPressed: canNext ? () => unawaited(_loadPage(_pageIndex + 1)) : null,
                            icon: Icon(AppIcons.forward, size: 16, color: canNext ? Colors.white : Colors.white38),
                          ),
                        ],
                      ),
                    ),
                  Material(
                    color: Colors.black.withValues(alpha: 0.62),
                    shape: StadiumBorder(side: BorderSide(color: Colors.white.withValues(alpha: 0.16))),
                    clipBehavior: Clip.antiAlias,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          key: const ValueKey('edu_pdf_preview_zoom_out'),
                          tooltip: '缩小',
                          visualDensity: VisualDensity.compact,
                          onPressed: _currentScale > 1.01 ? () => _zoomByFactor(1 / _kPreviewZoomStep) : null,
                          icon: Icon(
                            AppIcons.decrement,
                            size: 16,
                            color: _currentScale > 1.01 ? Colors.white : Colors.white38,
                          ),
                        ),
                        Tooltip(
                          message: '重置缩放为 100%',
                          child: Semantics(
                            button: true,
                            label: '重置缩放为 100%',
                            child: InkWell(
                              key: const ValueKey('edu_pdf_preview_zoom_reset'),
                              borderRadius: BorderRadius.circular(999),
                              onTap: _currentScale > 1.01 ? _resetZoom : null,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                                child: Text(
                                  '${(_currentScale * 100).round()}%',
                                  style: AppType.tabular(
                                    (theme.textTheme.labelMedium ?? const TextStyle(fontSize: 12)).copyWith(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          key: const ValueKey('edu_pdf_preview_zoom_in'),
                          tooltip: '放大',
                          visualDensity: VisualDensity.compact,
                          onPressed: _currentScale < _kPreviewMaxZoom - 0.01
                              ? () => _zoomByFactor(_kPreviewZoomStep)
                              : null,
                          icon: Icon(
                            AppIcons.increment,
                            size: 16,
                            color: _currentScale < _kPreviewMaxZoom - 0.01 ? Colors.white : Colors.white38,
                          ),
                        ),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    key: const ValueKey('edu_pdf_preview_crop'),
                    onPressed: _loadingHd ? null : () => _closePreview(openCrop: true),
                    style: FilledButton.styleFrom(
                      backgroundColor: palette.accent,
                      foregroundColor: palette.onAccent,
                      disabledBackgroundColor: Colors.white12,
                      disabledForegroundColor: Colors.white70,
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: const Icon(AppIcons.fullscreen, size: 15),
                    label: const Text('框选裁题'),
                  ),
                  OutlinedButton(
                    key: const ValueKey('edu_pdf_preview_full_page'),
                    onPressed: _loadingHd ? null : () => _closePreview(openCrop: false),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      disabledForegroundColor: Colors.white70,
                      side: BorderSide(color: Colors.white.withValues(alpha: 0.45)),
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('整页使用'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
