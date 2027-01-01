// Handwritten whiteboard/chalkboard renderer for full LaTeX formulas on DSH-EDU.
//
// Keeps `val_latex` responsible for 100% of TeX parsing, macro expansion, and
// 2D OpenType `MATH` layout (nested fractions, roots, integrals, sums, limits,
// matrices, `cases`, accents, stretchy delimiters, and all Unicode math symbols),
// while rendering the laid-out `DisplayItem` tree in a unified handwritten style:
//
// 1. Common alphanumeric, Greek, punctuation, and operator glyphs (including
//    script/scriptscript `ssty` variants) are drawn with the exact clean-room
//    single-line handwritten strokes from `EduStrokeFormulaLayout`, aligned to
//    TeX's baseline or math axis inside each glyph's OpenType metrics box.
// 2. All other 2,000+ LaTeX symbols (`\sum`, `\int`, `\sqrt`, `\partial`,
//    `\nabla`, `\mathbb`, `\mathcal`, stretched delimiters, assembly parts,
//    accents) are painted from their OpenType outlines with rounded-cap
//    handwritten emboldening (plus a soft chalk halo on dark chalkboards) so
//    their stroke weight and texture harmonize seamlessly with the stroke glyphs.
// 3. Fraction bars, radical overbars, and rule lines use rounded chalk/marker
//    caps matching the stroke thickness.
// 4. `\text{...}` runs (including CJK) are shaped with `EduHandCn` (`LXGW WenKai`).

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:val_latex_flutter/val_latex_flutter.dart';

import '../theme/typography.dart';
import 'edu_board_stroke_font.dart';

/// Text fonts for `\text{...}` runs inside whiteboard formulas: bundled
/// handwritten Kai (`EduHandCn`) with system Kai/CJK fallbacks and `JetBrainsMono`
/// for `\texttt`.
const MathTextFonts boardHandMathTextFonts = MathTextFonts(
  roman: AppType.boardHandCnFamily,
  sans: AppType.boardHandCnFamily,
  mono: AppType.monoFamily,
  smallCaps: AppType.boardHandCnFamily,
  fallback: AppType.boardHandCnFallback,
);

/// Ambient scope enabling handwritten LaTeX rendering for `MathFormula` widgets
/// inside DSH-EDU whiteboard cards while leaving regular chat formulas untouched.
class EduBoardHandwrittenMathScope extends InheritedWidget {
  const EduBoardHandwrittenMathScope({
    super.key,
    required this.chalk,
    required super.child,
  });

  /// Whether the surrounding board surface is a dark chalkboard (`true`) or
  /// light whiteboard (`false`).
  final bool chalk;

  static EduBoardHandwrittenMathScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<EduBoardHandwrittenMathScope>();

  @override
  bool updateShouldNotify(EduBoardHandwrittenMathScope oldWidget) =>
      oldWidget.chalk != chalk;
}

/// Renders any LaTeX expression using `val_latex`'s OpenType `MATH` layout
/// engine painted in DSH-EDU's handwritten whiteboard / chalkboard style.
class EduBoardHandwrittenMathView extends StatefulWidget {
  const EduBoardHandwrittenMathView(
    this.tex, {
    super.key,
    this.displayMode = false,
    this.chalk = false,
    this.bold = false,
    this.textStyle,
    this.parseOptions = const ParseOptions(strict: Strict.ignore, streaming: false),
    this.layoutOptions,
    this.font,
    this.textFonts = boardHandMathTextFonts,
    this.onError,
    this.semanticsLabel,
    this.speechLanguage = SpeechLanguage.english,
    this.speechVerbosity = SpeechVerbosity.normal,
  });

  final String tex;
  final bool displayMode;
  final bool chalk;
  final bool bold;
  final TextStyle? textStyle;
  final ParseOptions parseOptions;
  final LayoutOptions? layoutOptions;
  final MathFont? font;
  final MathTextFonts textFonts;
  final Widget Function(BuildContext context, ParseResult result)? onError;
  final String? semanticsLabel;
  final SpeechLanguage speechLanguage;
  final SpeechVerbosity speechVerbosity;

  @override
  State<EduBoardHandwrittenMathView> createState() =>
      _EduBoardHandwrittenMathViewState();
}

class _EduBoardHandwrittenMathViewState
    extends State<EduBoardHandwrittenMathView> {
  static const _maxCacheEntries = 256;
  static final Map<MathTextFonts, ParagraphTextShaper> _shapers = {};
  static final Map<(String, ParseOptions), ParseResult> _parseCache = {};
  static final Map<Object, PreparedFormula> _preparedCache = {};
  static final Map<(ParseResult, SpeechLanguage, SpeechVerbosity), String>
      _speechCache = {};

  static ParagraphTextShaper _shaperFor(MathTextFonts fonts) =>
      _shapers[fonts] ??= ParagraphTextShaper(fonts);

  static V _lruGet<K, V>(Map<K, V> cache, K key, V Function() compute) {
    final hit = cache.remove(key);
    if (hit != null) return cache[key] = hit;
    final value = compute();
    cache[key] = value;
    while (cache.length > _maxCacheEntries) {
      cache.remove(cache.keys.first);
    }
    return value;
  }

  final Map<_ParagraphKey, ui.Paragraph> _paragraphs = {};
  ParseResult? _result;
  MathLayout? _layout;
  MathThemeData _theme = const MathThemeData();
  TextRunDirection _ambientDirection = TextRunDirection.auto;
  bool _dependenciesReady = false;

  void _disposeParagraphs() {
    for (final p in _paragraphs.values) {
      p.dispose();
    }
    _paragraphs.clear();
  }

  LayoutOptions _effectiveLayoutOptions() {
    final base = _theme.apply(widget.layoutOptions ?? const LayoutOptions());
    return base.copyWith(
      maxWidth: null,
      displayMode: widget.displayMode,
      textDirection:
          base.textDirection == TextRunDirection.auto &&
              base.mathDirection == MathDirection.ltr
          ? _ambientDirection
          : null,
    );
  }

  static String _spoken(_FormulaData data, [SourceSpan? span]) {
    var result = data.result;
    if (span != null) {
      final tex = span.textOf(result.source.text);
      result = _lruGet(_parseCache, (tex, const ParseOptions()), () => parseLatex(tex));
    }
    return _lruGet(_speechCache, (
      result,
      data.language,
      data.verbosity,
    ), () => toSpeech(result, language: data.language, verbosity: data.verbosity));
  }

  void _reparse() {
    _result = _lruGet(
      _parseCache,
      (widget.tex, widget.parseOptions),
      () => parseLatex(widget.tex, options: widget.parseOptions),
    );
    _layout = null;
  }

  MathLayout _resolveLayout() {
    final cached = _layout;
    if (cached != null) return cached;
    final options = _effectiveLayoutOptions();
    final font = widget.font ?? _theme.font;
    final fallbacks = _theme.fallbackFonts;
    final shaper = _shaperFor(widget.textFonts);
    final prepared = _lruGet(
      _preparedCache,
      (_result!, options, font, widget.textFonts, Object.hashAll(fallbacks)),
      () => prepareFormula(
        _result!,
        options: options,
        font: font,
        shaper: shaper,
        fallbackFonts: fallbacks,
      ),
    );
    return _layout = prepared.layoutAt(null);
  }

  @override
  void initState() {
    super.initState();
    _reparse();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final theme = MathTheme.of(context);
    final ambient = switch (Directionality.maybeOf(context)) {
      TextDirection.rtl => TextRunDirection.rtl,
      TextDirection.ltr => TextRunDirection.ltr,
      null => TextRunDirection.auto,
    };
    if (!_dependenciesReady ||
        theme != _theme ||
        ambient != _ambientDirection) {
      _theme = theme;
      _ambientDirection = ambient;
      _dependenciesReady = true;
      _layout = null;
    }
  }

  @override
  void didUpdateWidget(EduBoardHandwrittenMathView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tex != widget.tex ||
        oldWidget.parseOptions != widget.parseOptions) {
      _reparse();
      _disposeParagraphs();
    } else if (oldWidget.displayMode != widget.displayMode ||
        oldWidget.layoutOptions != widget.layoutOptions ||
        oldWidget.font != widget.font ||
        oldWidget.textFonts != widget.textFonts) {
      _layout = null;
      _disposeParagraphs();
    }
  }

  @override
  void dispose() {
    _disposeParagraphs();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final result = _result!;
    if (widget.onError != null && result.hasErrors) {
      return widget.onError!(context, result);
    }

    final mergedStyle = DefaultTextStyle.of(context).style.merge(widget.textStyle);
    final baseSize = mergedStyle.fontSize ?? 15.0;
    final fontSize = MediaQuery.textScalerOf(context).scale(baseSize);
    var color = _theme.color ?? mergedStyle.color ?? const Color(0xFF000000);
    if (MediaQuery.highContrastOf(context)) {
      color = color.withValues(alpha: 1.0);
    }
    final effectiveBold = widget.bold || MediaQuery.boldTextOf(context);
    final layout = _resolveLayout();

    final ascent = RenderMath.baselineOf(layout, fontSize);
    var descent = layout.depth * fontSize;
    for (final n in layout.equationNumbers) {
      descent = math.max(descent, (n.box.depth + n.baseline) * fontSize);
    }
    final numbersWidth = layout.equationNumbers.isEmpty
        ? 0.0
        : layout.equationNumbers.map((n) => n.box.width).reduce(math.max) *
            fontSize;
    final naturalWidth = numbersWidth == 0.0
        ? layout.width * fontSize
        : layout.width * fontSize +
            RenderMath.numberGap * fontSize +
            numbersWidth;
    final naturalHeight = ascent + descent;

    if (naturalWidth <= 0.0 && naturalHeight <= 0.0) {
      return const SizedBox.shrink();
    }

    // Small breathing margin prevents rounded chalk/marker stroke caps and
    // halos from being clipped by tight wrappers (`SingleChildScrollView`,
    // `FittedBox`, or reveal clips), while `MathBaseline` preserves exact
    // alphabetic alignment for inline formulas.
    final padX = math.max(1.5, fontSize * 0.06);
    final padY = math.max(1.0, fontSize * 0.04);
    final size = Size(naturalWidth + padX * 2, naturalHeight + padY * 2);

    final options = _effectiveLayoutOptions();
    final numbersLeft = (options.leqno || layout.leqno) != layout.rtl;
    final formulaOriginX =
        padX + (numbersWidth > 0 && numbersLeft ? numbersWidth + RenderMath.numberGap * fontSize : 0.0);
    final origin = Offset(formulaOriginX, padY + ascent);

    return _FormulaSemantics(
      data: (
        result: result,
        label: widget.semanticsLabel,
        language: widget.speechLanguage,
        verbosity: widget.speechVerbosity,
        layout: layout,
        origin: origin,
        fontSize: fontSize,
      ),
      child: MathBaseline(
        baseline: padY + ascent,
        child: CustomPaint(
          size: size,
          painter: _HandwrittenMathPainter(
            layout: layout,
            origin: origin,
            fontSize: fontSize,
            color: color,
            chalk: widget.chalk,
            bold: effectiveBold,
            numbersLeft: numbersLeft,
            padX: padX,
            shaper: _shaperFor(widget.textFonts),
            paragraphs: _paragraphs,
          ),
        ),
      ),
    );
  }
}

typedef _FormulaData = ({
  ParseResult result,
  String? label,
  SpeechLanguage language,
  SpeechVerbosity verbosity,
  MathLayout layout,
  Offset origin,
  double fontSize,
});

/// Keep the same navigable parts as RenderMath, using the handwritten
/// painter's actual origin and layout. No second formula is laid out or drawn.
class _FormulaSemantics extends SingleChildRenderObjectWidget {
  const _FormulaSemantics({required this.data, required super.child});

  final _FormulaData data;

  @override
  _RenderFormulaSemantics createRenderObject(BuildContext context) => _RenderFormulaSemantics(data);

  @override
  void updateRenderObject(BuildContext context, _RenderFormulaSemantics renderObject) {
    renderObject.data = data;
  }
}

class _RenderFormulaSemantics extends RenderProxyBox {
  _RenderFormulaSemantics(this._data);

  _FormulaData _data;
  List<SemanticsNode>? _parts;

  set data(_FormulaData value) {
    if (value == _data) return;
    _data = value;
    _parts = null;
    markNeedsSemanticsUpdate();
  }

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config
      ..isSemanticBoundary = true
      ..explicitChildNodes = true
      ..isReadOnly = true
      ..textDirection = TextDirection.ltr
      ..label = _data.label ?? _EduBoardHandwrittenMathViewState._spoken(_data);
  }

  Rect? _bounds(SourceSpan span) {
    EmRect? bounds;
    for (final item in _data.layout.items) {
      final source = item.info.span;
      if (source == null || source.isEmpty || source.start < span.start || source.end > span.end) {
        continue;
      }
      final box = itemBounds(item);
      bounds = bounds == null ? box : bounds.union(box);
    }
    if (bounds == null) return null;
    final scale = _data.fontSize;
    final rect = Rect.fromLTRB(
      bounds.left * scale,
      bounds.top * scale,
      bounds.right * scale,
      bounds.bottom * scale,
    ).shift(_data.origin);
    return rect.isEmpty ? null : rect;
  }

  List<SemanticsNode> _nodes(List<MathPart> parts, int depth) {
    if (depth > 6 || parts.isEmpty) return const [];
    final visible = [
      for (final part in parts)
        if (_bounds(part.span) case final rect?) (part, rect),
    ];
    // For a standalone fraction, expose numerator and denominator directly.
    if (depth == 0 && visible.length == 1) {
      return _nodes(visible.single.$1.children, 1);
    }
    if (visible.length < 2) return const [];
    return [
      for (final (part, rect) in visible)
        SemanticsNode()
          ..rect = rect
          ..updateWith(
            config: SemanticsConfiguration()
              ..textDirection = TextDirection.ltr
              ..label = _EduBoardHandwrittenMathViewState._spoken(_data, part.span),
            childrenInInversePaintOrder: _nodes(part.children, depth + 1),
          ),
    ];
  }

  @override
  void assembleSemanticsNode(SemanticsNode node, SemanticsConfiguration config, Iterable<SemanticsNode> children) {
    // Build only for active semantics. Reuse nodes so a repaint does not
    // move the screen reader away from the term currently being read.
    final parts = _parts ??= _nodes(mathParts(_data.result), 0);
    node.updateWith(config: config, childrenInInversePaintOrder: parts);
  }

  @override
  void clearSemantics() {
    _parts = null;
    super.clearSemantics();
  }
}

typedef _ParagraphKey = (String, TextFont, double, int, bool?);

class _HandwrittenMathPainter extends CustomPainter {
  const _HandwrittenMathPainter({
    required this.layout,
    required this.origin,
    required this.fontSize,
    required this.color,
    required this.chalk,
    required this.bold,
    required this.numbersLeft,
    required this.padX,
    required this.shaper,
    required this.paragraphs,
  });

  final MathLayout layout;
  final Offset origin;
  final double fontSize;
  final Color color;
  final bool chalk;
  final bool bold;
  final bool numbersLeft;
  final double padX;
  final ParagraphTextShaper shaper;
  final Map<_ParagraphKey, ui.Paragraph> paragraphs;

  @override
  void paint(Canvas canvas, Size size) {
    _paintItems(canvas, origin, layout.items, color);
    if (layout.equationNumbers.isNotEmpty) {
      for (final eq in layout.equationNumbers) {
        final numW = eq.box.width * fontSize;
        final x = numbersLeft ? padX : size.width - padX - numW;
        final y = origin.dy + eq.baseline * fontSize;
        _paintItems(canvas, Offset(x, y), eq.box.items, color);
      }
    }
  }

  void _paintItems(
    Canvas canvas,
    Offset baseOrigin,
    List<DisplayItem> items,
    Color currentColor,
  ) {
    ui.Path? otBatch;
    (MathFont, Color, bool, int)? otBatchKey;
    double otBatchSize = 1.0;

    void flushOtBatch() {
      final path = otBatch;
      if (path == null) return;
      final c = otBatchKey!.$2;
      _paintOpenTypePath(canvas, path, c, otBatchSize);
      otBatch = null;
      otBatchKey = null;
    }

    bool isAssemblyPart(int i) {
      final g = items[i] as GlyphItem;
      if (!g.mirrorable) return false;
      bool joins(int j) =>
          j >= 0 &&
          j < items.length &&
          items[j] is GlyphItem &&
          (items[j] as GlyphItem).mirrorable &&
          identical(items[j].info, g.info);
      return joins(i - 1) || joins(i + 1);
    }

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final c = item.color == null ? currentColor : Color(item.color!.argb);

      if (item is GlyphItem) {
        final spec = (!item.flipped && !isAssemblyPart(i))
            ? _handGlyphTable(item.font)[item.glyph]
            : null;
        if (spec != null) {
          flushOtBatch();
          _paintStrokeGlyph(canvas, baseOrigin, item, spec, c);
          continue;
        }
        final sizeBucket = (item.size * 20).round();
        final key = (item.font, c, item.flipped, sizeBucket);
        if (otBatchKey != key) {
          flushOtBatch();
          otBatchKey = key;
          otBatchSize = item.size;
          otBatch = ui.Path();
        }
        otBatch!.addPath(
          MathPainter.glyphPath(item.font, item.glyph),
          Offset.zero,
          matrix4: _matrix(_placement(item, fontSize, baseOrigin)),
        );
        continue;
      }

      flushOtBatch();
      switch (item) {
        case GlyphItem():
          break;
        case RectItem():
          _paintRect(canvas, baseOrigin, item, c);
        case LineItem():
          _paintLine(canvas, baseOrigin, item, c);
        case PathItem():
          _paintPath(canvas, baseOrigin, item, c);
        case TextItem():
          _paintText(canvas, baseOrigin, item, c);
        case FillItem():
          _paintFill(canvas, baseOrigin, item, c);
        case CompositeItem():
          canvas.saveLayer(null, Paint());
          _paintItems(canvas, baseOrigin, item.backdrop, c);
          canvas.saveLayer(
            null,
            Paint()..blendMode = _blendModes[item.mode.index],
          );
          _paintItems(canvas, baseOrigin, item.source, c);
          canvas
            ..restore()
            ..restore();
        case ImageItem():
          canvas.drawRect(
            Rect.fromLTWH(
              baseOrigin.dx + item.x * fontSize,
              baseOrigin.dy + item.y * fontSize,
              item.width * fontSize,
              item.height * fontSize,
            ),
            Paint()
              ..color = c.withValues(alpha: 0.3)
              ..style = PaintingStyle.stroke,
          );
      }
    }

    flushOtBatch();
  }

  void _paintStrokeGlyph(
    Canvas canvas,
    Offset baseOrigin,
    GlyphItem item,
    _HandGlyphSpec spec,
    Color c,
  ) {
    final glyphPx = item.size * fontSize;
    if (glyphPx <= 0.1) return;

    final unit = _unitStrokeGlyph(spec.ch, italic: spec.italic);
    final metrics = item.font.metrics(item.glyph);
    final hasInk = metrics.right > metrics.left;
    final boxCenterEm =
        hasInk ? (metrics.left + metrics.right) * 0.5 : metrics.advance * 0.5;
    final boxWidthEm = math.max(
      metrics.advance,
      hasInk ? (metrics.right - metrics.left) : 0.0,
    );

    final scaleX =
        (unit.advanceEm > 0.001 &&
                boxWidthEm > 0.001 &&
                unit.advanceEm > boxWidthEm * 0.98)
            ? ((boxWidthEm * 0.98) / unit.advanceEm).clamp(0.72, 1.0)
            : 1.0;

    final xPx = baseOrigin.dx + item.x * fontSize;
    final yPx = baseOrigin.dy + item.y * fontSize;
    final drawLeftPx = xPx + (boxCenterEm - unit.advanceEm * scaleX * 0.5) * glyphPx;
    final drawTopPx = spec.mathAxisCentered
        ? yPx - (item.font.constant('axisHeight') + 0.50) * glyphPx
        : yPx - 0.80 * glyphPx;

    final sizeScale = math.pow(item.size.clamp(0.25, 4.0), 0.72).toDouble();
    // Accessibility weight applies to the whole expression. A mathematical
    // bold glyph must remain distinct even at the minimum stroke width.
    final baseRatio = chalk ? 0.076 : 0.070;
    final baseStroke = math.max(0.75, fontSize * baseRatio * sizeScale);
    final strokePx = baseStroke * (bold ? 1.28 : 1.0) * (spec.bold ? 1.28 : 1.0);
    final uniformScale = glyphPx / _refFontSize;
    final localStrokeW = strokePx / uniformScale;

    canvas
      ..save()
      ..translate(drawLeftPx, drawTopPx)
      ..scale(uniformScale * scaleX, uniformScale);

    if (chalk) {
      canvas.drawPath(
        unit.combinedPath,
        Paint()
          ..color = c.withValues(alpha: 0.20)
          ..style = PaintingStyle.stroke
          ..strokeWidth = localStrokeW * 2.05
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..isAntiAlias = true,
      );
    }

    canvas.drawPath(
      unit.combinedPath,
      Paint()
        ..color = c
        ..style = PaintingStyle.stroke
        ..strokeWidth = localStrokeW
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true,
    );

    canvas.restore();
  }

  void _paintOpenTypePath(
    Canvas canvas,
    ui.Path path,
    Color c,
    double itemSize,
  ) {
    final sizeScale = math.pow(itemSize.clamp(0.25, 4.0), 0.72).toDouble();
    final emboldenPx =
        fontSize *
        (chalk ? 0.024 : 0.022) *
        (bold ? 1.50 : 1.0) *
        sizeScale;

    if (chalk) {
      canvas.drawPath(
        path,
        Paint()
          ..color = c.withValues(alpha: 0.16)
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = emboldenPx + fontSize * 0.055 * sizeScale
          ..isAntiAlias = true,
      );
    }

    canvas.drawPath(
      path,
      Paint()
        ..color = c
        ..isAntiAlias = true,
    );

    if (emboldenPx > 0.05) {
      canvas.drawPath(
        path,
        Paint()
          ..color = c
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = emboldenPx
          ..isAntiAlias = true,
      );
    }
  }

  void _paintRect(
    Canvas canvas,
    Offset baseOrigin,
    RectItem item,
    Color c,
  ) {
    final left = baseOrigin.dx + item.x * fontSize;
    final top = baseOrigin.dy + item.y * fontSize;
    final w = item.width * fontSize;
    final h = item.height * fontSize;
    final boldMul = bold ? 1.22 : 1.0;

    // Horizontal rule (fraction bar, radical overbar, \overline, \underline).
    if (w > h * 1.8 && h < fontSize * 0.16) {
      final thick = math.max(
        h * 1.26,
        fontSize * (chalk ? 0.048 : 0.044) * boldMul,
      );
      final cy = top + h * 0.5;
      final rect = Rect.fromLTWH(left, cy - thick * 0.5, w, thick);
      final rrect = RRect.fromRectAndRadius(rect, Radius.circular(thick * 0.5));
      if (chalk) {
        final haloPad = thick * 0.55;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            rect.inflate(haloPad),
            Radius.circular((thick + haloPad * 2) * 0.5),
          ),
          Paint()
            ..color = c.withValues(alpha: 0.18)
            ..isAntiAlias = true,
        );
      }
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = c
          ..isAntiAlias = true,
      );
      return;
    }

    // Vertical rule (matrix divider, \boxed side).
    if (h > w * 1.8 && w < fontSize * 0.16) {
      final thick = math.max(
        w * 1.26,
        fontSize * (chalk ? 0.048 : 0.044) * boldMul,
      );
      final cx = left + w * 0.5;
      final rect = Rect.fromLTWH(cx - thick * 0.5, top, thick, h);
      final rrect = RRect.fromRectAndRadius(rect, Radius.circular(thick * 0.5));
      if (chalk) {
        final haloPad = thick * 0.55;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            rect.inflate(haloPad),
            Radius.circular((thick + haloPad * 2) * 0.5),
          ),
          Paint()
            ..color = c.withValues(alpha: 0.18)
            ..isAntiAlias = true,
        );
      }
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = c
          ..isAntiAlias = true,
      );
      return;
    }

    // Solid block rectangle (e.g., \colorbox background or thick \rule).
    canvas.drawRect(
      Rect.fromLTWH(left, top, w, h),
      Paint()
        ..color = c
        ..isAntiAlias = true,
    );
  }

  void _paintLine(
    Canvas canvas,
    Offset baseOrigin,
    LineItem item,
    Color c,
  ) {
    final a = Offset(
      baseOrigin.dx + item.x1 * fontSize,
      baseOrigin.dy + item.y1 * fontSize,
    );
    final b = Offset(
      baseOrigin.dx + item.x2 * fontSize,
      baseOrigin.dy + item.y2 * fontSize,
    );
    final thickness = math.max(
      item.thickness * fontSize,
      fontSize * (chalk ? 0.052 : 0.046) * (bold ? 1.22 : 1.0),
    );
    final stroke = Paint()
      ..color = c
      ..strokeWidth = thickness
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true;
    final halo = chalk
        ? (Paint()
          ..color = c.withValues(alpha: 0.18)
          ..strokeWidth = thickness * 1.95
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke
          ..isAntiAlias = true)
        : null;

    if (!item.dashed) {
      if (halo != null) canvas.drawLine(a, b, halo);
      canvas.drawLine(a, b, stroke);
      return;
    }

    final length = (b - a).distance;
    if (length <= 0.0) return;
    final dash = math.max(2.0, item.thickness * fontSize * 4);
    final dir = (b - a) / length;
    for (var d = 0.0; d < length; d += dash * 2) {
      final end = math.min(length, d + dash);
      final p1 = a + dir * d;
      final p2 = a + dir * end;
      if (halo != null) canvas.drawLine(p1, p2, halo);
      canvas.drawLine(p1, p2, stroke);
    }
  }

  void _paintPath(
    Canvas canvas,
    Offset baseOrigin,
    PathItem item,
    Color c,
  ) {
    final path = MathPainter.toFlutterPath([
      for (final cmd in item.commands) _scaled(cmd, fontSize),
    ]).shift(baseOrigin);

    if (item.fill) {
      if (item.source != null) {
        _paintOpenTypePath(canvas, path, c, 1.0);
      } else {
        canvas.drawPath(
          path,
          Paint()
            ..color = c
            ..isAntiAlias = true,
        );
      }
    }
    if (item.stroke != null) {
      final sw = math.max(
        item.stroke! * fontSize,
        fontSize * (chalk ? 0.048 : 0.044) * (bold ? 1.2 : 1.0),
      );
      if (chalk) {
        canvas.drawPath(
          path,
          Paint()
            ..color = c.withValues(alpha: 0.18)
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = sw * 1.9
            ..isAntiAlias = true,
        );
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = c
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = sw
          ..isAntiAlias = true,
      );
    }
  }

  void _paintText(
    Canvas canvas,
    Offset baseOrigin,
    TextItem item,
    Color c,
  ) {
    if (item.reflected) {
      final mid = baseOrigin.dx + (item.x + item.width / 2) * fontSize;
      canvas
        ..save()
        ..translate(mid, 0)
        ..scale(-1, 1)
        ..translate(-mid, 0);
    }
    final slanted = item.font.slanted;
    if (slanted) {
      final bx = baseOrigin.dx + item.x * fontSize;
      final by = baseOrigin.dy + item.y * fontSize;
      canvas
        ..save()
        ..translate(bx, by)
        ..skew(-TextFont.slant, 0)
        ..translate(-bx, -by);
    }

    final glyphs = item.glyphs;
    if (glyphs != null) {
      _paintItems(
        canvas,
        baseOrigin + Offset(item.x * fontSize, item.y * fontSize),
        glyphs,
        c,
      );
    } else {
      final sizePx = item.size * fontSize;
      final tf = bold && !item.font.bold
          ? item.font.copyWith(bold: true)
          : item.font;
      final key = (item.text, tf, sizePx, c.toARGB32(), item.rtl);
      var p = paragraphs[key];
      if (p == null) {
        if (paragraphs.length >= 64) {
          final oldest = paragraphs.keys.first;
          paragraphs.remove(oldest)?.dispose();
        }
        p = shaper.buildParagraph(
          item.text,
          tf,
          sizePx,
          c,
          direction: item.rtl == null
              ? null
              : (item.rtl! ? TextDirection.rtl : TextDirection.ltr),
        );
        paragraphs[key] = p;
      }
      canvas.drawParagraph(
        p,
        Offset(
          baseOrigin.dx + item.x * fontSize,
          baseOrigin.dy + item.y * fontSize - p.alphabeticBaseline,
        ),
      );
    }

    if (slanted) canvas.restore();
    if (item.reflected) canvas.restore();
  }

  void _paintFill(
    Canvas canvas,
    Offset baseOrigin,
    FillItem item,
    Color currentColor,
  ) {
    final toPx = Affine(fontSize, 0, 0, fontSize, baseOrigin.dx, baseOrigin.dy);
    Color resolveColor(LatexColor? lc) =>
        lc == null ? currentColor : Color(lc.argb);
    TileMode tile(GradientExtend e) => switch (e) {
      GradientExtend.pad => TileMode.clamp,
      GradientExtend.repeat => TileMode.repeated,
      GradientExtend.reflect => TileMode.mirror,
    };
    final paint = Paint()..isAntiAlias = true;
    switch (item.fill) {
      case SolidFill(color: final c):
        paint.color = resolveColor(c ?? item.color);
      case final LinearFill g:
        paint.shader = ui.Gradient.linear(
          Offset(g.x0, g.y0),
          Offset(g.x1, g.y1),
          [for (final (_, c) in g.stops) resolveColor(c)],
          [for (final (o, _) in g.stops) o],
          tile(g.extend),
          _matrix(toPx.times(g.transform)),
        );
      case final RadialFill g:
        paint.shader = ui.Gradient.radial(
          Offset(g.x1, g.y1),
          g.r1,
          [for (final (_, c) in g.stops) resolveColor(c)],
          [for (final (o, _) in g.stops) o],
          tile(g.extend),
          _matrix(toPx.times(g.transform)),
          Offset(g.x0, g.y0),
          g.r0,
        );
      case final SweepFill g:
        paint.shader = ui.Gradient.sweep(
          Offset(g.cx, g.cy),
          [for (final (_, c) in g.stops) resolveColor(c)],
          [for (final (o, _) in g.stops) o],
          tile(g.extend),
          g.startAngle,
          g.endAngle,
          _matrix(toPx.times(g.transform)),
        );
    }
    final clip = item.clip;
    if (clip != null) {
      canvas
        ..save()
        ..clipPath(MathPainter.toFlutterPath(toPx.path(clip)));
    }
    canvas.drawPath(MathPainter.toFlutterPath(toPx.path(item.commands)), paint);
    if (clip != null) canvas.restore();
  }

  static Affine _placement(GlyphItem g, double fontSize, Offset origin) {
    final scale = g.size * fontSize / g.font.unitsPerEm;
    final x = origin.dx + g.x * fontSize;
    final y = origin.dy + g.y * fontSize;
    return g.flipped
        ? Affine(-scale, 0, 0, -scale, x + g.advance * fontSize, y)
        : Affine(scale, 0, 0, -scale, x, y);
  }

  static Float64List _matrix(Affine m) => Float64List(16)
    ..[0] = m.a
    ..[1] = m.b
    ..[4] = m.c
    ..[5] = m.d
    ..[10] = 1
    ..[12] = m.e
    ..[13] = m.f
    ..[15] = 1;

  static PathCommand _scaled(PathCommand c, double s) => switch (c) {
    MoveTo(:final x, :final y) => MoveTo(x * s, y * s),
    LineTo(:final x, :final y) => LineTo(x * s, y * s),
    QuadTo() => QuadTo(c.cx * s, c.cy * s, c.x * s, c.y * s),
    CubicTo() => CubicTo(
      c.c1x * s,
      c.c1y * s,
      c.c2x * s,
      c.c2y * s,
      c.x * s,
      c.y * s,
    ),
    ClosePath() => c,
  };

  static const _blendModes = [
    BlendMode.clear,
    BlendMode.src,
    BlendMode.dst,
    BlendMode.srcOver,
    BlendMode.dstOver,
    BlendMode.srcIn,
    BlendMode.dstIn,
    BlendMode.srcOut,
    BlendMode.dstOut,
    BlendMode.srcATop,
    BlendMode.dstATop,
    BlendMode.xor,
    BlendMode.plus,
    BlendMode.screen,
    BlendMode.overlay,
    BlendMode.darken,
    BlendMode.lighten,
    BlendMode.colorDodge,
    BlendMode.colorBurn,
    BlendMode.hardLight,
    BlendMode.softLight,
    BlendMode.difference,
    BlendMode.exclusion,
    BlendMode.multiply,
    BlendMode.hue,
    BlendMode.saturation,
    BlendMode.color,
    BlendMode.luminosity,
  ];

  @override
  bool shouldRepaint(_HandwrittenMathPainter old) =>
      !identical(old.layout, layout) ||
      old.origin != origin ||
      old.fontSize != fontSize ||
      old.color != color ||
      old.chalk != chalk ||
      old.bold != bold ||
      old.numbersLeft != numbersLeft ||
      old.padX != padX ||
      !identical(old.shaper, shaper);
}

// ── Cached stroke glyph paths & per-MathFont reverse glyph map ──────────────

/// Reference font size used when extracting normalized stroke paths from
/// `EduStrokeFormulaLayout.build` (large enough that single-point dot radii
/// remain proportional rather than hitting the 0.9px floor).
const double _refFontSize = 100.0;

class _UnitStrokeGlyph {
  const _UnitStrokeGlyph(this.combinedPath, this.advanceEm);

  final ui.Path combinedPath;
  final double advanceEm;
}

final Map<(String, bool), _UnitStrokeGlyph> _unitStrokeCache = {};

_UnitStrokeGlyph _unitStrokeGlyph(String ch, {required bool italic}) {
  return _unitStrokeCache[(ch, italic)] ??= () {
    final layout = EduStrokeFormulaLayout.build(
      ch,
      fontSize: _refFontSize,
      letterSpacing: 0.0,
      italicSlant: italic ? 0.11 : 0.0,
    );
    final combined = ui.Path();
    for (final p in layout.paths) {
      combined.addPath(p, Offset.zero);
    }
    return _UnitStrokeGlyph(combined, layout.size.width / _refFontSize);
  }();
}

class _HandGlyphSpec {
  const _HandGlyphSpec(
    this.ch, {
    this.italic = false,
    this.bold = false,
    this.mathAxisCentered = false,
  });

  final String ch;
  final bool italic;
  final bool bold;
  final bool mathAxisCentered;
}

final Expando<Map<int, _HandGlyphSpec>> _fontGlyphTables = Expando();

/// Builds (lazily, once per [MathFont]) a reverse lookup from OpenType glyph id
/// (including `ssty` script & scriptscript variants) to our clean-room stroke
/// glyph spec.
///
/// Intentionally EXCLUDES stretchy/tall operators (`\int`, `\sqrt`, `\sum`,
/// `\prod`), tall delimiter size variants, primes (`′`), dotless `\imath`/
/// `\jmath`, and distinctive math alphabets (`\mathbb`, `\mathcal`, `\mathscr`,
/// `\mathfrak`, `\mathsf`, `\mathtt`) so those retain OpenType geometry with matched
/// handwritten emboldening.
Map<int, _HandGlyphSpec> _handGlyphTable(MathFont font) {
  final existing = _fontGlyphTables[font];
  if (existing != null) return existing;

  final map = <int, _HandGlyphSpec>{};

  void register(int codePoint, _HandGlyphSpec spec) {
    final gid = font.glyph(codePoint);
    if (gid == 0) return;
    map.putIfAbsent(gid, () => spec);
    for (final level in const [1, 2]) {
      final sg = font.scriptVariant(gid, level);
      if (sg != 0 && sg != gid) {
        map.putIfAbsent(sg, () => spec);
      }
    }
  }

  // Only replace upright and bold digits. Sans letters and digits must keep
  // their own outlines, including bold, italic and script-size variants.
  for (var d = 0; d <= 9; d++) {
    final ch = String.fromCharCode(0x30 + d);
    register(0x30 + d, _HandGlyphSpec(ch));
    register(0x1D7CE + d, _HandGlyphSpec(ch, bold: true));
  }

  // Uppercase Latin A-Z: normal, bold, italic, bold italic.
  for (var i = 0; i < 26; i++) {
    final ch = String.fromCharCode(0x41 + i);
    register(0x41 + i, _HandGlyphSpec(ch));
    register(0x1D400 + i, _HandGlyphSpec(ch, bold: true));
    register(0x1D434 + i, _HandGlyphSpec(ch, italic: true));
    register(0x1D468 + i, _HandGlyphSpec(ch, italic: true, bold: true));
  }

  // Lowercase Latin a-z (including Unicode math italic 'h' hole at U+210E).
  for (var i = 0; i < 26; i++) {
    final ch = String.fromCharCode(0x61 + i);
    register(0x61 + i, _HandGlyphSpec(ch));
    register(0x1D400 + 26 + i, _HandGlyphSpec(ch, bold: true));
    register(
      ch == 'h' ? 0x210E : 0x1D434 + 26 + i,
      _HandGlyphSpec(ch, italic: true),
    );
    register(0x1D468 + 26 + i, _HandGlyphSpec(ch, italic: true, bold: true));
  }

  // The pen font slants Latin letters only. Leave italic and bold-italic
  // Greek in the OpenType font so a change of math alphabet stays visible.
  const greekEntries = <(String, int, int)>[
    ('Δ', 0x0394, 3),
    ('α', 0x03B1, 26),
    ('β', 0x03B2, 27),
    ('θ', 0x03B8, 33),
    ('λ', 0x03BB, 36),
    ('π', 0x03C0, 41),
    ('ω', 0x03C9, 50),
  ];
  for (final (ch, baseCp, idx) in greekEntries) {
    register(baseCp, _HandGlyphSpec(ch));
    register(0x1D6A8 + idx, _HandGlyphSpec(ch, bold: true));
  }

  // Math-axis-centered operators & relations.
  const axisOps = <(int, String)>[
    (0x002B, '+'),
    (0x002D, '-'),
    (0x2212, '−'), // TeX minus sign
    (0x003D, '='),
    (0x00D7, '×'),
    (0x00B7, '·'),
    (0x22C5, '·'), // TeX \cdot
    (0x2264, '≤'),
    (0x2265, '≥'),
    (0x2260, '≠'),
    (0x2248, '≈'),
    (0x2192, '→'),
    (0x221E, '∞'),
    // Normal-size delimiters (stretched variants use distinct glyph ids and
    // automatically stay on OpenType outlines).
    (0x0028, '('),
    (0x0029, ')'),
    (0x005B, '['),
    (0x005D, ']'),
    (0x007C, '|'),
  ];
  for (final (cp, ch) in axisOps) {
    register(cp, _HandGlyphSpec(ch, mathAxisCentered: true));
  }

  // Baseline-aligned punctuation & slash.
  const baselinePunct = <(int, String)>[
    (0x002C, ','),
    (0x002E, '.'),
    (0x003A, ':'),
    (0x2236, ':'), // TeX math ratio colon
    (0x003B, ';'),
    (0x0021, '!'),
    (0x002F, '/'),
  ];
  for (final (cp, ch) in baselinePunct) {
    register(cp, _HandGlyphSpec(ch));
  }

  _fontGlyphTables[font] = map;
  return map;
}
