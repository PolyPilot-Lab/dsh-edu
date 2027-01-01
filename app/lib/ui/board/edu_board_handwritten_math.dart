// Handwritten whiteboard/chalkboard renderer for full LaTeX formulas on DSH-EDU.
//
// Keeps `val_latex` responsible for 100% of TeX parsing, macro expansion, and
// 2D OpenType `MATH` layout (nested fractions, roots, integrals, sums, limits,
// matrices, `cases`, accents, stretchy delimiters, and all Unicode math symbols),
// while rendering the laid-out `DisplayItem` tree in a unified handwritten style:
//
// 1. Common alphanumeric, Greek (upright, italic, bold, bold-italic),
//    punctuation, relation, logic/set, and operator glyphs (including
//    script/scriptscript `ssty` variants) are drawn with clean-room single-line
//    handwritten strokes aligned to TeX's baseline or math axis inside each
//    glyph's OpenType metrics box.
// 2. All other 2,000+ LaTeX symbols (`\sum`, `\int`, `\sqrt`, `\mathbb`,
//    `\mathcal`, `\mathsf`, `\mathfrak`, `\mathtt`, stretched delimiters,
//    assembly parts, accents) are painted from their OpenType outlines with
//    rounded-cap handwritten emboldening (plus a soft chalk halo on dark
//    chalkboards) so their stroke weight and texture harmonize seamlessly.
// 3. Fraction bars, radical overbars, and rule lines use rounded chalk/marker
//    caps scaled proportionally to rule thickness.
// 4. `\text{...}` runs (including CJK) are shaped with `EduHandCn` (`LXGW WenKai`).
// 5. Draw operations are compiled into pre-transformed path batches once per
//    `(layout, origin, fontSize, color, chalk, bold)` so 60fps writing reveals
//    and canvas zoom/pan replay with minimal allocations while preserving full
//    vector sharpness and accessible `mathParts` navigation.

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
  _CompileKey? _compileKey;
  _CompiledHandwrittenMath? _compiled;
  MathThemeData _theme = const MathThemeData();
  TextRunDirection _ambientDirection = TextRunDirection.auto;
  bool _dependenciesReady = false;

  void _disposeParagraphs() {
    for (final p in _paragraphs.values) {
      p.dispose();
    }
    _paragraphs.clear();
  }

  void _invalidateCompiled() {
    _compileKey = null;
    _compiled = null;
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
    _invalidateCompiled();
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

  _CompiledHandwrittenMath _resolveCompiled(_CompileKey key) {
    final existing = _compiled;
    if (existing != null && _compileKey == key) return existing;
    _compileKey = key;
    return _compiled = _CompiledHandwrittenMath.compile(
      layout: key.$1,
      origin: key.$2,
      size: key.$3,
      fontSize: key.$4,
      color: key.$5,
      chalk: key.$6,
      bold: key.$7,
      numbersLeft: key.$8,
      padX: key.$9,
    );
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
      _invalidateCompiled();
      _disposeParagraphs();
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
      _invalidateCompiled();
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

    final compiled = _resolveCompiled((
      layout,
      origin,
      size,
      fontSize,
      color,
      widget.chalk,
      effectiveBold,
      numbersLeft,
      padX,
    ));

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
            compiled: compiled,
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

typedef _CompileKey = (
  MathLayout,
  Offset,
  Size,
  double,
  Color,
  bool,
  bool,
  bool,
  double,
);

// ── Pre-compiled vector draw list for zero-allocation 60fps repaints ────────

sealed class _DrawOp {
  const _DrawOp();
}

final class _StrokeBatchOp extends _DrawOp {
  const _StrokeBatchOp(this.path, this.color, this.strokePx, this.chalk);

  final ui.Path path;
  final Color color;
  final double strokePx;
  final bool chalk;
}

final class _OpenTypeBatchOp extends _DrawOp {
  const _OpenTypeBatchOp(this.path, this.color, this.emboldenPx, this.haloPx);

  final ui.Path path;
  final Color color;
  final double emboldenPx;
  final double haloPx;
}

final class _RuleRRectOp extends _DrawOp {
  const _RuleRRectOp(this.rrect, this.haloRRect, this.color);

  final RRect rrect;
  final RRect? haloRRect;
  final Color color;
}

final class _SolidRectOp extends _DrawOp {
  const _SolidRectOp(this.rect, this.color);

  final Rect rect;
  final Color color;
}

final class _LineOp extends _DrawOp {
  const _LineOp(this.a, this.b, this.color, this.thickness, this.dashed, this.dashLen, this.chalk);

  final Offset a;
  final Offset b;
  final Color color;
  final double thickness;
  final bool dashed;
  final double dashLen;
  final bool chalk;
}

final class _PathOp extends _DrawOp {
  const _PathOp(this.path, this.color, this.fill, this.strokeWidth, this.chalk);

  final ui.Path path;
  final Color color;
  final bool fill;
  final double? strokeWidth;
  final bool chalk;
}

final class _TextOp extends _DrawOp {
  const _TextOp(this.item, this.baseOrigin, this.color, this.fontSize, this.bold);

  final TextItem item;
  final Offset baseOrigin;
  final Color color;
  final double fontSize;
  final bool bold;
}

final class _ReflectedSlantedGroupOp extends _DrawOp {
  const _ReflectedSlantedGroupOp(this.children, {this.reflectMidX, this.slantOrigin});

  final List<_DrawOp> children;
  final double? reflectMidX;
  final Offset? slantOrigin;
}

final class _FillOp extends _DrawOp {
  const _FillOp(this.item, this.baseOrigin, this.color, this.fontSize);

  final FillItem item;
  final Offset baseOrigin;
  final Color color;
  final double fontSize;
}

final class _CompositeOp extends _DrawOp {
  const _CompositeOp(this.backdrop, this.source, this.mode);

  final List<_DrawOp> backdrop;
  final List<_DrawOp> source;
  final BlendMode mode;
}

final class _ImagePlaceholderOp extends _DrawOp {
  const _ImagePlaceholderOp(this.rect, this.color);

  final Rect rect;
  final Color color;
}

/// Pre-baked canvas-space vector draw operations for a single formula state.
///
/// Rebuilt only when layout, size, color, chalk mode, or bold weight changes,
/// eliminating per-frame `MathFont.metrics()`, `Matrix4`, and `ui.Path`
/// allocations during 60fps writing reveals and interactive zoom/pan.
class _CompiledHandwrittenMath {
  const _CompiledHandwrittenMath(this.ops);

  final List<_DrawOp> ops;

  static _CompiledHandwrittenMath compile({
    required MathLayout layout,
    required Offset origin,
    required Size size,
    required double fontSize,
    required Color color,
    required bool chalk,
    required bool bold,
    required bool numbersLeft,
    required double padX,
  }) {
    final ops = <_DrawOp>[];
    _compileItems(
      ops,
      origin,
      layout.items,
      fontSize: fontSize,
      currentColor: color,
      chalk: chalk,
      bold: bold,
    );
    if (layout.equationNumbers.isNotEmpty) {
      for (final eq in layout.equationNumbers) {
        final numW = eq.box.width * fontSize;
        final x = numbersLeft ? padX : size.width - padX - numW;
        final y = origin.dy + eq.baseline * fontSize;
        _compileItems(
          ops,
          Offset(x, y),
          eq.box.items,
          fontSize: fontSize,
          currentColor: color,
          chalk: chalk,
          bold: bold,
        );
      }
    }
    return _CompiledHandwrittenMath(ops);
  }

  static void _compileItems(
    List<_DrawOp> out,
    Offset baseOrigin,
    List<DisplayItem> items, {
    required double fontSize,
    required Color currentColor,
    required bool chalk,
    required bool bold,
  }) {
    ui.Path? strokeBatch;
    (Color, int)? strokeBatchKey;
    double strokeBatchPx = 1.0;

    ui.Path? otBatch;
    (MathFont, Color, bool, int)? otBatchKey;
    double otBatchSize = 1.0;

    void flushStrokeBatch() {
      final path = strokeBatch;
      if (path == null) return;
      out.add(_StrokeBatchOp(path, strokeBatchKey!.$1, strokeBatchPx, chalk));
      strokeBatch = null;
      strokeBatchKey = null;
    }

    void flushOtBatch() {
      final path = otBatch;
      if (path == null) return;
      final sizeScale = math.pow(otBatchSize.clamp(0.25, 4.0), 0.72).toDouble();
      final emboldenPx =
          fontSize * (chalk ? 0.024 : 0.022) * (bold ? 1.50 : 1.0) * sizeScale;
      final haloPx = chalk ? emboldenPx + fontSize * 0.054 * sizeScale : 0.0;
      out.add(_OpenTypeBatchOp(path, otBatchKey!.$2, emboldenPx, haloPx));
      otBatch = null;
      otBatchKey = null;
    }

    void flushAll() {
      flushStrokeBatch();
      flushOtBatch();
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
          final glyphPx = item.size * fontSize;
          if (glyphPx <= 0.1) continue;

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
          final baseRatio = chalk ? 0.074 : 0.068;
          final baseStroke = math.max(0.75, fontSize * baseRatio * sizeScale);
          final strokePx = baseStroke * (bold ? 1.28 : 1.0) * (spec.bold ? 1.28 : 1.0);
          final strokeBucket = (strokePx * 20).round();
          final sKey = (c, strokeBucket);
          if (strokeBatchKey != sKey) {
            flushStrokeBatch();
            strokeBatchKey = sKey;
            strokeBatchPx = strokePx;
            strokeBatch = ui.Path();
          }

          final uniformScale = glyphPx / _refFontSize;
          final m = Float64List(16)
            ..[0] = uniformScale * scaleX
            ..[5] = uniformScale
            ..[10] = 1
            ..[12] = drawLeftPx
            ..[13] = drawTopPx
            ..[15] = 1;
          strokeBatch!.addPath(unit.combinedPath, Offset.zero, matrix4: m);
          continue;
        }

        flushStrokeBatch();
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

      flushAll();
      switch (item) {
        case GlyphItem():
          break;
        case RectItem():
          _compileRect(out, baseOrigin, item, c, fontSize: fontSize, chalk: chalk, bold: bold);
        case LineItem():
          _compileLine(out, baseOrigin, item, c, fontSize: fontSize, chalk: chalk, bold: bold);
        case PathItem():
          _compilePath(out, baseOrigin, item, c, fontSize: fontSize, chalk: chalk, bold: bold);
        case TextItem():
          _compileText(out, baseOrigin, item, c, fontSize: fontSize, chalk: chalk, bold: bold);
        case FillItem():
          out.add(_FillOp(item, baseOrigin, c, fontSize));
        case CompositeItem():
          final backdrop = <_DrawOp>[];
          final source = <_DrawOp>[];
          _compileItems(
            backdrop,
            baseOrigin,
            item.backdrop,
            fontSize: fontSize,
            currentColor: c,
            chalk: chalk,
            bold: bold,
          );
          _compileItems(
            source,
            baseOrigin,
            item.source,
            fontSize: fontSize,
            currentColor: c,
            chalk: chalk,
            bold: bold,
          );
          out.add(_CompositeOp(backdrop, source, _blendModes[item.mode.index]));
        case ImageItem():
          out.add(
            _ImagePlaceholderOp(
              Rect.fromLTWH(
                baseOrigin.dx + item.x * fontSize,
                baseOrigin.dy + item.y * fontSize,
                item.width * fontSize,
                item.height * fontSize,
              ),
              c,
            ),
          );
      }
    }

    flushAll();
  }

  static void _compileRect(
    List<_DrawOp> out,
    Offset baseOrigin,
    RectItem item,
    Color c, {
    required double fontSize,
    required bool chalk,
    required bool bold,
  }) {
    final left = baseOrigin.dx + item.x * fontSize;
    final top = baseOrigin.dy + item.y * fontSize;
    final w = item.width * fontSize;
    final h = item.height * fontSize;
    final boldMul = bold ? 1.22 : 1.0;

    // Horizontal rule (fraction bar, radical overbar, \overline, \underline).
    if (w > h * 1.8 && h < fontSize * 0.16) {
      final thick = math.max(
        h * 1.24,
        fontSize * (chalk ? 0.044 : 0.040) * boldMul,
      );
      final cy = top + h * 0.5;
      final rect = Rect.fromLTWH(left, cy - thick * 0.5, w, thick);
      final rrect = RRect.fromRectAndRadius(rect, Radius.circular(thick * 0.5));
      final halo = chalk
          ? RRect.fromRectAndRadius(
              rect.inflate(thick * 0.55),
              Radius.circular((thick + thick * 1.10) * 0.5),
            )
          : null;
      out.add(_RuleRRectOp(rrect, halo, c));
      return;
    }

    // Vertical rule (matrix divider, \boxed side).
    if (h > w * 1.8 && w < fontSize * 0.16) {
      final thick = math.max(
        w * 1.24,
        fontSize * (chalk ? 0.044 : 0.040) * boldMul,
      );
      final cx = left + w * 0.5;
      final rect = Rect.fromLTWH(cx - thick * 0.5, top, thick, h);
      final rrect = RRect.fromRectAndRadius(rect, Radius.circular(thick * 0.5));
      final halo = chalk
          ? RRect.fromRectAndRadius(
              rect.inflate(thick * 0.55),
              Radius.circular((thick + thick * 1.10) * 0.5),
            )
          : null;
      out.add(_RuleRRectOp(rrect, halo, c));
      return;
    }

    // Solid block rectangle (e.g., \colorbox background or thick \rule).
    out.add(_SolidRectOp(Rect.fromLTWH(left, top, w, h), c));
  }

  static void _compileLine(
    List<_DrawOp> out,
    Offset baseOrigin,
    LineItem item,
    Color c, {
    required double fontSize,
    required bool chalk,
    required bool bold,
  }) {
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
      fontSize * (chalk ? 0.050 : 0.044) * (bold ? 1.22 : 1.0),
    );
    final dashLen = math.max(2.0, item.thickness * fontSize * 4);
    out.add(_LineOp(a, b, c, thickness, item.dashed, dashLen, chalk));
  }

  static void _compilePath(
    List<_DrawOp> out,
    Offset baseOrigin,
    PathItem item,
    Color c, {
    required double fontSize,
    required bool chalk,
    required bool bold,
  }) {
    final path = MathPainter.toFlutterPath([
      for (final cmd in item.commands) _scaled(cmd, fontSize),
    ]).shift(baseOrigin);

    if (item.fill && item.source != null) {
      final emboldenPx = fontSize * (chalk ? 0.024 : 0.022) * (bold ? 1.50 : 1.0);
      final haloPx = chalk ? emboldenPx + fontSize * 0.054 : 0.0;
      out.add(_OpenTypeBatchOp(path, c, emboldenPx, haloPx));
      if (item.stroke == null) return;
    }

    final sw = item.stroke == null
        ? null
        : math.max(
            item.stroke! * fontSize,
            fontSize * (chalk ? 0.046 : 0.042) * (bold ? 1.2 : 1.0),
          );
    out.add(_PathOp(path, c, item.fill && item.source == null, sw, chalk));
  }

  static void _compileText(
    List<_DrawOp> out,
    Offset baseOrigin,
    TextItem item,
    Color c, {
    required double fontSize,
    required bool chalk,
    required bool bold,
  }) {
    final glyphs = item.glyphs;
    if (glyphs != null) {
      final childOps = <_DrawOp>[];
      _compileItems(
        childOps,
        baseOrigin + Offset(item.x * fontSize, item.y * fontSize),
        glyphs,
        fontSize: fontSize,
        currentColor: c,
        chalk: chalk,
        bold: bold,
      );
      if (item.reflected || item.font.slanted) {
        out.add(
          _ReflectedSlantedGroupOp(
            childOps,
            reflectMidX: item.reflected
                ? baseOrigin.dx + (item.x + item.width / 2) * fontSize
                : null,
            slantOrigin: item.font.slanted
                ? Offset(
                    baseOrigin.dx + item.x * fontSize,
                    baseOrigin.dy + item.y * fontSize,
                  )
                : null,
          ),
        );
      } else {
        out.addAll(childOps);
      }
      return;
    }
    out.add(_TextOp(item, baseOrigin, c, fontSize, bold));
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
}

class _HandwrittenMathPainter extends CustomPainter {
  const _HandwrittenMathPainter({
    required this.compiled,
    required this.shaper,
    required this.paragraphs,
  });

  final _CompiledHandwrittenMath compiled;
  final ParagraphTextShaper shaper;
  final Map<_ParagraphKey, ui.Paragraph> paragraphs;

  @override
  void paint(Canvas canvas, Size size) {
    final fillPaint = Paint()..isAntiAlias = true;
    final strokePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    _replay(canvas, compiled.ops, fillPaint, strokePaint);
  }

  void _replay(
    Canvas canvas,
    List<_DrawOp> ops,
    Paint fillPaint,
    Paint strokePaint,
  ) {
    for (final op in ops) {
      switch (op) {
        case _StrokeBatchOp():
          if (op.chalk) {
            strokePaint
              ..color = op.color.withValues(alpha: 0.20)
              ..strokeWidth = op.strokePx * 2.05;
            canvas.drawPath(op.path, strokePaint);
          }
          strokePaint
            ..color = op.color
            ..strokeWidth = op.strokePx;
          canvas.drawPath(op.path, strokePaint);

        case _OpenTypeBatchOp():
          if (op.haloPx > 0.0) {
            strokePaint
              ..color = op.color.withValues(alpha: 0.16)
              ..strokeWidth = op.haloPx;
            canvas.drawPath(op.path, strokePaint);
          }
          fillPaint.color = op.color;
          canvas.drawPath(op.path, fillPaint);
          if (op.emboldenPx > 0.05) {
            strokePaint
              ..color = op.color
              ..strokeWidth = op.emboldenPx;
            canvas.drawPath(op.path, strokePaint);
          }

        case _RuleRRectOp():
          if (op.haloRRect case final halo?) {
            fillPaint.color = op.color.withValues(alpha: 0.18);
            canvas.drawRRect(halo, fillPaint);
          }
          fillPaint.color = op.color;
          canvas.drawRRect(op.rrect, fillPaint);

        case _SolidRectOp():
          fillPaint.color = op.color;
          canvas.drawRect(op.rect, fillPaint);

        case _LineOp():
          if (!op.dashed) {
            if (op.chalk) {
              strokePaint
                ..color = op.color.withValues(alpha: 0.18)
                ..strokeWidth = op.thickness * 1.95;
              canvas.drawLine(op.a, op.b, strokePaint);
            }
            strokePaint
              ..color = op.color
              ..strokeWidth = op.thickness;
            canvas.drawLine(op.a, op.b, strokePaint);
          } else {
            final length = (op.b - op.a).distance;
            if (length <= 0.0) break;
            final dir = (op.b - op.a) / length;
            for (var d = 0.0; d < length; d += op.dashLen * 2) {
              final end = math.min(length, d + op.dashLen);
              final p1 = op.a + dir * d;
              final p2 = op.a + dir * end;
              if (op.chalk) {
                strokePaint
                  ..color = op.color.withValues(alpha: 0.18)
                  ..strokeWidth = op.thickness * 1.95;
                canvas.drawLine(p1, p2, strokePaint);
              }
              strokePaint
                ..color = op.color
                ..strokeWidth = op.thickness;
              canvas.drawLine(p1, p2, strokePaint);
            }
          }

        case _PathOp():
          if (op.fill) {
            fillPaint.color = op.color;
            canvas.drawPath(op.path, fillPaint);
          }
          if (op.strokeWidth case final sw?) {
            if (op.chalk) {
              strokePaint
                ..color = op.color.withValues(alpha: 0.18)
                ..strokeWidth = sw * 1.9;
              canvas.drawPath(op.path, strokePaint);
            }
            strokePaint
              ..color = op.color
              ..strokeWidth = sw;
            canvas.drawPath(op.path, strokePaint);
          }

        case _TextOp():
          _paintText(canvas, op);

        case _ReflectedSlantedGroupOp():
          if (op.reflectMidX case final mid?) {
            canvas
              ..save()
              ..translate(mid, 0)
              ..scale(-1, 1)
              ..translate(-mid, 0);
          }
          if (op.slantOrigin case final o?) {
            canvas
              ..save()
              ..translate(o.dx, o.dy)
              ..skew(-TextFont.slant, 0)
              ..translate(-o.dx, -o.dy);
          }
          _replay(canvas, op.children, fillPaint, strokePaint);
          if (op.slantOrigin != null) canvas.restore();
          if (op.reflectMidX != null) canvas.restore();

        case _FillOp():
          _paintFill(canvas, op.baseOrigin, op.item, op.color, op.fontSize);

        case _CompositeOp():
          canvas.saveLayer(null, Paint());
          _replay(canvas, op.backdrop, fillPaint, strokePaint);
          canvas.saveLayer(null, Paint()..blendMode = op.mode);
          _replay(canvas, op.source, fillPaint, strokePaint);
          canvas
            ..restore()
            ..restore();

        case _ImagePlaceholderOp():
          strokePaint
            ..color = op.color.withValues(alpha: 0.3)
            ..strokeWidth = 1.0;
          canvas.drawRect(op.rect, strokePaint);
      }
    }
  }

  void _paintText(Canvas canvas, _TextOp op) {
    final item = op.item;
    final fontSize = op.fontSize;
    final baseOrigin = op.baseOrigin;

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

    final sizePx = item.size * fontSize;
    final tf = op.bold && !item.font.bold
        ? item.font.copyWith(bold: true)
        : item.font;
    final key = (item.text, tf, sizePx, op.color.toARGB32(), item.rtl);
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
        op.color,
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

    if (slanted) canvas.restore();
    if (item.reflected) canvas.restore();
  }

  void _paintFill(
    Canvas canvas,
    Offset baseOrigin,
    FillItem item,
    Color currentColor,
    double fontSize,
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
          _CompiledHandwrittenMath._matrix(toPx.times(g.transform)),
        );
      case final RadialFill g:
        paint.shader = ui.Gradient.radial(
          Offset(g.x1, g.y1),
          g.r1,
          [for (final (_, c) in g.stops) resolveColor(c)],
          [for (final (o, _) in g.stops) o],
          tile(g.extend),
          _CompiledHandwrittenMath._matrix(toPx.times(g.transform)),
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
          _CompiledHandwrittenMath._matrix(toPx.times(g.transform)),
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

  @override
  bool shouldRepaint(_HandwrittenMathPainter old) =>
      !identical(old.compiled, compiled) || !identical(old.shaper, shaper);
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

bool _isAsciiLetter(String ch) {
  if (ch.length != 1) return false;
  final c = ch.codeUnitAt(0);
  return (c >= 65 && c <= 90) || (c >= 97 && c <= 122);
}

ui.Path _buildExtraStrokePath(List<List<Offset>> strokes, {required double slant}) {
  Offset map(Offset p) {
    final lean = (0.80 - p.dy) * slant;
    return Offset((p.dx + lean) * _refFontSize, p.dy * _refFontSize);
  }

  final combined = ui.Path();
  for (final pts in strokes) {
    if (pts.isEmpty) continue;
    final first = map(pts.first);
    if (pts.length == 1) {
      combined.addOval(
        Rect.fromCircle(center: first, radius: _refFontSize * 0.042),
      );
      continue;
    }
    combined.moveTo(first.dx, first.dy);
    if (pts.length == 2) {
      final second = map(pts[1]);
      combined.lineTo(second.dx, second.dy);
      continue;
    }
    for (var i = 1; i < pts.length - 1; i++) {
      final p0 = map(pts[i]);
      final p1 = map(pts[i + 1]);
      final mid = Offset((p0.dx + p1.dx) * 0.5, (p0.dy + p1.dy) * 0.5);
      combined.quadraticBezierTo(p0.dx, p0.dy, mid.dx, mid.dy);
    }
    final last = map(pts.last);
    combined.lineTo(last.dx, last.dy);
  }
  return combined;
}

_UnitStrokeGlyph _unitStrokeGlyph(String ch, {required bool italic}) {
  return _unitStrokeCache[(ch, italic)] ??= () {
    final extra = _extraHandGlyphs[ch];
    if (extra != null) {
      final slant = italic ? (_isAsciiLetter(ch) ? 0.11 : 0.15) : 0.0;
      return _UnitStrokeGlyph(
        _buildExtraStrokePath(extra.strokes, slant: slant),
        extra.advance,
      );
    }
    final layout = EduStrokeFormulaLayout.build(
      ch,
      fontSize: _refFontSize,
      letterSpacing: 0.0,
      italicSlant: italic ? 0.11 : 0.0,
    );
    var combined = ui.Path();
    for (final p in layout.paths) {
      combined.addPath(p, Offset.zero);
    }
    // `EduStrokeFormulaLayout` only slants ASCII A-Z/a-z. Apply a baseline-
    // anchored shear for italic Greek letters so upright vs italic math
    // alphabets stay unmistakably distinct in handwritten pen strokes.
    if (italic && !_isAsciiLetter(ch)) {
      const k = 0.15;
      final shear = Float64List(16)
        ..[0] = 1
        ..[4] = -k
        ..[5] = 1
        ..[10] = 1
        ..[12] = k * 0.80 * _refFontSize
        ..[15] = 1;
      combined = combined.transform(shear);
    }
    return _UnitStrokeGlyph(combined, layout.size.width / _refFontSize);
  }();
}

@immutable
class _ExtraStrokeGlyph {
  const _ExtraStrokeGlyph(this.advance, this.strokes);

  final double advance;
  final List<List<Offset>> strokes;
}

/// Clean-room handwritten stroke extensions for high-frequency STEM symbols
/// and Greek letters beyond `EduStrokeFormulaLayout`, plus crisp 90-degree
/// corners for `E`, `F`, `L`, `Z`, `z` so bold vectors (`\mathbf{F}`) read
/// unambiguously as handwritten capitals.
const Map<String, _ExtraStrokeGlyph> _extraHandGlyphs = {
  // Crisp corner capital/lowercase overrides
  'A': _ExtraStrokeGlyph(0.64, [
    [Offset(0.06, 0.80), Offset(0.32, 0.12)],
    [Offset(0.32, 0.12), Offset(0.58, 0.80)],
    [Offset(0.16, 0.56), Offset(0.48, 0.56)],
  ]),
  'E': _ExtraStrokeGlyph(0.54, [
    [Offset(0.10, 0.12), Offset(0.10, 0.80)],
    [Offset(0.10, 0.12), Offset(0.48, 0.12)],
    [Offset(0.10, 0.45), Offset(0.40, 0.45)],
    [Offset(0.10, 0.80), Offset(0.48, 0.80)],
  ]),
  'F': _ExtraStrokeGlyph(0.52, [
    [Offset(0.10, 0.12), Offset(0.10, 0.80)],
    [Offset(0.10, 0.12), Offset(0.46, 0.12)],
    [Offset(0.10, 0.45), Offset(0.38, 0.45)],
  ]),
  'L': _ExtraStrokeGlyph(0.50, [
    [Offset(0.10, 0.12), Offset(0.10, 0.80)],
    [Offset(0.10, 0.80), Offset(0.46, 0.80)],
  ]),
  'V': _ExtraStrokeGlyph(0.60, [
    [Offset(0.06, 0.12), Offset(0.30, 0.80)],
    [Offset(0.30, 0.80), Offset(0.54, 0.12)],
  ]),
  'v': _ExtraStrokeGlyph(0.48, [
    [Offset(0.06, 0.38), Offset(0.24, 0.80)],
    [Offset(0.24, 0.80), Offset(0.42, 0.38)],
  ]),
  'Z': _ExtraStrokeGlyph(0.54, [
    [Offset(0.08, 0.12), Offset(0.48, 0.12)],
    [Offset(0.48, 0.12), Offset(0.08, 0.80)],
    [Offset(0.08, 0.80), Offset(0.48, 0.80)],
  ]),
  'z': _ExtraStrokeGlyph(0.46, [
    [Offset(0.08, 0.38), Offset(0.40, 0.38)],
    [Offset(0.40, 0.38), Offset(0.08, 0.80)],
    [Offset(0.08, 0.80), Offset(0.40, 0.80)],
  ]),
  'Δ': _ExtraStrokeGlyph(0.64, [
    [Offset(0.32, 0.14), Offset(0.06, 0.80)],
    [Offset(0.06, 0.80), Offset(0.58, 0.80)],
    [Offset(0.58, 0.80), Offset(0.32, 0.14)],
  ]),

  // Math-axis-centered relations, operators, set ops & arrows (center y = 0.50)
  '<': _ExtraStrokeGlyph(0.54, [
    [Offset(0.46, 0.28), Offset(0.08, 0.50)],
    [Offset(0.08, 0.50), Offset(0.46, 0.72)],
  ]),
  '>': _ExtraStrokeGlyph(0.54, [
    [Offset(0.08, 0.28), Offset(0.46, 0.50)],
    [Offset(0.46, 0.50), Offset(0.08, 0.72)],
  ]),
  '±': _ExtraStrokeGlyph(0.56, [
    [Offset(0.28, 0.20), Offset(0.28, 0.60)],
    [Offset(0.08, 0.40), Offset(0.48, 0.40)],
    [Offset(0.08, 0.76), Offset(0.48, 0.76)],
  ]),
  '∓': _ExtraStrokeGlyph(0.56, [
    [Offset(0.08, 0.24), Offset(0.48, 0.24)],
    [Offset(0.28, 0.40), Offset(0.28, 0.80)],
    [Offset(0.08, 0.60), Offset(0.48, 0.60)],
  ]),
  '÷': _ExtraStrokeGlyph(0.56, [
    [Offset(0.08, 0.50), Offset(0.48, 0.50)],
    [Offset(0.28, 0.28)],
    [Offset(0.28, 0.72)],
  ]),
  '≡': _ExtraStrokeGlyph(0.56, [
    [Offset(0.08, 0.34), Offset(0.48, 0.34)],
    [Offset(0.08, 0.50), Offset(0.48, 0.50)],
    [Offset(0.08, 0.66), Offset(0.48, 0.66)],
  ]),
  '∼': _ExtraStrokeGlyph(0.58, [
    [Offset(0.06, 0.52), Offset(0.20, 0.40), Offset(0.36, 0.60), Offset(0.52, 0.48)],
  ]),
  '∝': _ExtraStrokeGlyph(0.64, [
    [
      Offset(0.58, 0.34),
      Offset(0.42, 0.48),
      Offset(0.26, 0.66),
      Offset(0.10, 0.62),
      Offset(0.08, 0.46),
      Offset(0.22, 0.36),
      Offset(0.42, 0.52),
      Offset(0.58, 0.66),
    ],
  ]),
  '∈': _ExtraStrokeGlyph(0.52, [
    [
      Offset(0.46, 0.26),
      Offset(0.24, 0.26),
      Offset(0.10, 0.36),
      Offset(0.08, 0.50),
      Offset(0.10, 0.64),
      Offset(0.24, 0.74),
      Offset(0.46, 0.74),
    ],
    [Offset(0.09, 0.50), Offset(0.44, 0.50)],
  ]),
  '∉': _ExtraStrokeGlyph(0.52, [
    [
      Offset(0.46, 0.26),
      Offset(0.24, 0.26),
      Offset(0.10, 0.36),
      Offset(0.08, 0.50),
      Offset(0.10, 0.64),
      Offset(0.24, 0.74),
      Offset(0.46, 0.74),
    ],
    [Offset(0.09, 0.50), Offset(0.44, 0.50)],
    [Offset(0.40, 0.18), Offset(0.14, 0.82)],
  ]),
  '⊂': _ExtraStrokeGlyph(0.54, [
    [
      Offset(0.48, 0.28),
      Offset(0.24, 0.28),
      Offset(0.10, 0.38),
      Offset(0.08, 0.50),
      Offset(0.10, 0.62),
      Offset(0.24, 0.72),
      Offset(0.48, 0.72),
    ],
  ]),
  '⊆': _ExtraStrokeGlyph(0.54, [
    [
      Offset(0.48, 0.22),
      Offset(0.24, 0.22),
      Offset(0.10, 0.32),
      Offset(0.08, 0.44),
      Offset(0.10, 0.56),
      Offset(0.24, 0.64),
      Offset(0.48, 0.64),
    ],
    [Offset(0.10, 0.78), Offset(0.48, 0.78)],
  ]),
  '∪': _ExtraStrokeGlyph(0.54, [
    [
      Offset(0.10, 0.26),
      Offset(0.10, 0.56),
      Offset(0.16, 0.70),
      Offset(0.27, 0.74),
      Offset(0.38, 0.70),
      Offset(0.44, 0.56),
      Offset(0.44, 0.26),
    ],
  ]),
  '∩': _ExtraStrokeGlyph(0.54, [
    [
      Offset(0.10, 0.74),
      Offset(0.10, 0.44),
      Offset(0.16, 0.30),
      Offset(0.27, 0.26),
      Offset(0.38, 0.30),
      Offset(0.44, 0.44),
      Offset(0.44, 0.74),
    ],
  ]),
  '←': _ExtraStrokeGlyph(0.70, [
    [Offset(0.64, 0.50), Offset(0.06, 0.50)],
    [Offset(0.24, 0.34), Offset(0.06, 0.50)],
    [Offset(0.06, 0.50), Offset(0.24, 0.66)],
  ]),
  '↔': _ExtraStrokeGlyph(0.76, [
    [Offset(0.08, 0.50), Offset(0.68, 0.50)],
    [Offset(0.24, 0.35), Offset(0.08, 0.50)],
    [Offset(0.08, 0.50), Offset(0.24, 0.65)],
    [Offset(0.52, 0.35), Offset(0.68, 0.50)],
    [Offset(0.68, 0.50), Offset(0.52, 0.65)],
  ]),
  '⇒': _ExtraStrokeGlyph(0.74, [
    [Offset(0.06, 0.41), Offset(0.58, 0.41)],
    [Offset(0.06, 0.59), Offset(0.58, 0.59)],
    [Offset(0.48, 0.28), Offset(0.68, 0.50)],
    [Offset(0.68, 0.50), Offset(0.48, 0.72)],
  ]),
  '⇔': _ExtraStrokeGlyph(0.80, [
    [Offset(0.18, 0.41), Offset(0.62, 0.41)],
    [Offset(0.18, 0.59), Offset(0.62, 0.59)],
    [Offset(0.28, 0.28), Offset(0.08, 0.50)],
    [Offset(0.08, 0.50), Offset(0.28, 0.72)],
    [Offset(0.52, 0.28), Offset(0.72, 0.50)],
    [Offset(0.72, 0.50), Offset(0.52, 0.72)],
  ]),
  '∘': _ExtraStrokeGlyph(0.36, [
    [
      Offset(0.18, 0.38),
      Offset(0.09, 0.42),
      Offset(0.07, 0.50),
      Offset(0.10, 0.59),
      Offset(0.18, 0.62),
      Offset(0.27, 0.58),
      Offset(0.29, 0.50),
      Offset(0.26, 0.41),
      Offset(0.18, 0.38),
    ],
  ]),
  '∴': _ExtraStrokeGlyph(0.52, [
    [Offset(0.26, 0.30)],
    [Offset(0.11, 0.68)],
    [Offset(0.41, 0.68)],
  ]),
  '∵': _ExtraStrokeGlyph(0.52, [
    [Offset(0.11, 0.32)],
    [Offset(0.41, 0.32)],
    [Offset(0.26, 0.70)],
  ]),
  '∥': _ExtraStrokeGlyph(0.36, [
    [Offset(0.11, 0.14), Offset(0.11, 0.86)],
    [Offset(0.25, 0.14), Offset(0.25, 0.86)],
  ]),

  // Baseline-aligned logic, geometry & calculus symbols (baseline y = 0.80)
  '∀': _ExtraStrokeGlyph(0.58, [
    [Offset(0.06, 0.14), Offset(0.29, 0.80)],
    [Offset(0.52, 0.14), Offset(0.29, 0.80)],
    [Offset(0.15, 0.44), Offset(0.43, 0.44)],
  ]),
  '∃': _ExtraStrokeGlyph(0.52, [
    [Offset(0.10, 0.14), Offset(0.44, 0.14)],
    [Offset(0.44, 0.14), Offset(0.44, 0.80)],
    [Offset(0.10, 0.80), Offset(0.44, 0.80)],
    [Offset(0.14, 0.47), Offset(0.44, 0.47)],
  ]),
  '∅': _ExtraStrokeGlyph(0.54, [
    [
      Offset(0.27, 0.18),
      Offset(0.11, 0.28),
      Offset(0.08, 0.48),
      Offset(0.13, 0.70),
      Offset(0.27, 0.78),
      Offset(0.43, 0.68),
      Offset(0.46, 0.48),
      Offset(0.41, 0.26),
      Offset(0.27, 0.18),
    ],
    [Offset(0.46, 0.14), Offset(0.08, 0.84)],
  ]),
  '⊥': _ExtraStrokeGlyph(0.58, [
    [Offset(0.29, 0.16), Offset(0.29, 0.80)],
    [Offset(0.06, 0.80), Offset(0.52, 0.80)],
  ]),
  '∠': _ExtraStrokeGlyph(0.62, [
    [Offset(0.52, 0.18), Offset(0.08, 0.80)],
    [Offset(0.08, 0.80), Offset(0.56, 0.80)],
  ]),
  '∂': _ExtraStrokeGlyph(0.52, [
    [
      Offset(0.16, 0.22),
      Offset(0.32, 0.12),
      Offset(0.45, 0.24),
      Offset(0.44, 0.56),
      Offset(0.34, 0.76),
      Offset(0.18, 0.80),
      Offset(0.08, 0.68),
      Offset(0.10, 0.50),
      Offset(0.26, 0.42),
      Offset(0.43, 0.52),
    ],
  ]),
  '∇': _ExtraStrokeGlyph(0.64, [
    [Offset(0.06, 0.16), Offset(0.58, 0.16)],
    [Offset(0.58, 0.16), Offset(0.32, 0.80)],
    [Offset(0.32, 0.80), Offset(0.06, 0.16)],
  ]),

  // Expanded high-frequency Greek letters (baseline y = 0.80)
  'γ': _ExtraStrokeGlyph(0.52, [
    [
      Offset(0.06, 0.44),
      Offset(0.16, 0.38),
      Offset(0.24, 0.56),
      Offset(0.26, 0.80),
      Offset(0.22, 0.98),
    ],
    [
      Offset(0.46, 0.38),
      Offset(0.36, 0.58),
      Offset(0.26, 0.80),
      Offset(0.22, 0.98),
    ],
  ]),
  'δ': _ExtraStrokeGlyph(0.50, [
    [
      Offset(0.42, 0.14),
      Offset(0.26, 0.12),
      Offset(0.16, 0.22),
      Offset(0.24, 0.36),
      Offset(0.42, 0.52),
      Offset(0.44, 0.70),
      Offset(0.28, 0.80),
      Offset(0.10, 0.72),
      Offset(0.10, 0.54),
      Offset(0.26, 0.42),
      Offset(0.40, 0.48),
    ],
  ]),
  // Lunate epsilon (\epsilon) has a continuous bowl and a straight bar.
  'ϵ': _ExtraStrokeGlyph(0.46, [
    [
      Offset(0.40, 0.38),
      Offset(0.24, 0.38),
      Offset(0.10, 0.44),
      Offset(0.09, 0.58),
      Offset(0.10, 0.72),
      Offset(0.24, 0.80),
      Offset(0.40, 0.80),
    ],
    [Offset(0.10, 0.59), Offset(0.36, 0.59)],
  ]),
  'ε': _ExtraStrokeGlyph(0.46, [
    [
      Offset(0.40, 0.40),
      Offset(0.24, 0.36),
      Offset(0.10, 0.44),
      Offset(0.14, 0.56),
      Offset(0.32, 0.56),
    ],
    [
      Offset(0.28, 0.56),
      Offset(0.10, 0.62),
      Offset(0.10, 0.76),
      Offset(0.26, 0.80),
      Offset(0.42, 0.74),
    ],
  ]),
  'μ': _ExtraStrokeGlyph(0.56, [
    [Offset(0.14, 0.38), Offset(0.08, 0.98)],
    [Offset(0.12, 0.64), Offset(0.22, 0.80), Offset(0.38, 0.76), Offset(0.46, 0.60)],
    [Offset(0.46, 0.38), Offset(0.46, 0.76), Offset(0.52, 0.80)],
  ]),
  'ρ': _ExtraStrokeGlyph(0.50, [
    [
      Offset(0.10, 0.98),
      Offset(0.14, 0.54),
      Offset(0.24, 0.38),
      Offset(0.40, 0.38),
      Offset(0.46, 0.54),
      Offset(0.40, 0.74),
      Offset(0.24, 0.80),
      Offset(0.12, 0.70),
    ],
  ]),
  'σ': _ExtraStrokeGlyph(0.56, [
    [
      Offset(0.52, 0.38),
      Offset(0.24, 0.38),
      Offset(0.10, 0.48),
      Offset(0.08, 0.66),
      Offset(0.18, 0.80),
      Offset(0.36, 0.78),
      Offset(0.44, 0.62),
      Offset(0.38, 0.44),
      Offset(0.24, 0.38),
    ],
  ]),
  'τ': _ExtraStrokeGlyph(0.48, [
    [Offset(0.06, 0.38), Offset(0.44, 0.38)],
    [Offset(0.26, 0.38), Offset(0.22, 0.74), Offset(0.28, 0.80), Offset(0.38, 0.76)],
  ]),
  // Stroked phi (\phi) has a full-height stem through a closed loop.
  'ϕ': _ExtraStrokeGlyph(0.58, [
    [
      Offset(0.29, 0.38),
      Offset(0.12, 0.39),
      Offset(0.07, 0.59),
      Offset(0.12, 0.78),
      Offset(0.29, 0.80),
      Offset(0.46, 0.78),
      Offset(0.51, 0.59),
      Offset(0.46, 0.39),
      Offset(0.29, 0.38),
    ],
    [Offset(0.29, 0.15), Offset(0.29, 0.98)],
  ]),
  'φ': _ExtraStrokeGlyph(0.58, [
    [
      Offset(0.22, 0.40),
      Offset(0.10, 0.52),
      Offset(0.10, 0.72),
      Offset(0.24, 0.80),
      Offset(0.44, 0.74),
      Offset(0.52, 0.54),
      Offset(0.44, 0.38),
      Offset(0.30, 0.42),
      Offset(0.22, 0.98),
    ],
  ]),
  'ψ': _ExtraStrokeGlyph(0.62, [
    [
      Offset(0.08, 0.40),
      Offset(0.14, 0.68),
      Offset(0.28, 0.78),
      Offset(0.44, 0.74),
      Offset(0.54, 0.54),
      Offset(0.54, 0.38),
    ],
    [Offset(0.32, 0.22), Offset(0.30, 0.98)],
  ]),
  'Φ': _ExtraStrokeGlyph(0.64, [
    [Offset(0.32, 0.12), Offset(0.32, 0.80)],
    [
      Offset(0.32, 0.24),
      Offset(0.14, 0.30),
      Offset(0.08, 0.46),
      Offset(0.14, 0.62),
      Offset(0.32, 0.68),
      Offset(0.50, 0.62),
      Offset(0.56, 0.46),
      Offset(0.50, 0.30),
      Offset(0.32, 0.24),
    ],
  ]),
  'Ω': _ExtraStrokeGlyph(0.66, [
    [Offset(0.06, 0.80), Offset(0.22, 0.80)],
    [
      Offset(0.22, 0.80),
      Offset(0.12, 0.60),
      Offset(0.10, 0.38),
      Offset(0.18, 0.18),
      Offset(0.33, 0.12),
      Offset(0.48, 0.18),
      Offset(0.56, 0.38),
      Offset(0.54, 0.60),
      Offset(0.44, 0.80),
    ],
    [Offset(0.44, 0.80), Offset(0.60, 0.80)],
  ]),
};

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
/// `\mathfrak`, `\mathsf`, `\mathtt`) so those retain OpenType geometry with
/// matched handwritten emboldening.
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

  // Only replace upright and bold digits. Sans, blackboard-bold, and monospace
  // digits keep their own OpenType outlines.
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

  // Greek & calculus symbols in upright, bold, italic (baseline-sheared),
  // and bold-italic forms. Keeping all 4 distinct preserves math alphabet
  // semantics (`\mathrm{\Delta}` vs `\mathit{\Delta}`, `\pi` vs `\mathbf{\pi}`).
  const greekEntries = <(String, int, int)>[
    ('Δ', 0x0394, 3),
    ('Φ', 0x03A6, 21),
    ('Ω', 0x03A9, 24),
    ('∇', 0x2207, 25),
    ('α', 0x03B1, 26),
    ('β', 0x03B2, 27),
    ('γ', 0x03B3, 28),
    ('δ', 0x03B4, 29),
    ('ε', 0x03B5, 30),
    ('θ', 0x03B8, 33),
    ('λ', 0x03BB, 36),
    ('μ', 0x03BC, 37),
    ('π', 0x03C0, 41),
    ('ρ', 0x03C1, 42),
    ('σ', 0x03C3, 44),
    ('τ', 0x03C4, 45),
    ('φ', 0x03C6, 47),
    ('ψ', 0x03C8, 49),
    ('ω', 0x03C9, 50),
    ('∂', 0x2202, 51),
    ('ϵ', 0x03F5, 52), // \epsilon
    ('ϕ', 0x03D5, 55), // \phi
  ];
  for (final (ch, baseCp, idx) in greekEntries) {
    register(baseCp, _HandGlyphSpec(ch));
    register(0x1D6A8 + idx, _HandGlyphSpec(ch, bold: true));
    register(0x1D6E2 + idx, _HandGlyphSpec(ch, italic: true));
    register(0x1D71C + idx, _HandGlyphSpec(ch, italic: true, bold: true));
  }

  // Math-axis-centered operators, relations, set ops & arrows.
  const axisOps = <(int, String)>[
    (0x002B, '+'),
    (0x002D, '-'),
    (0x2212, '−'), // TeX minus sign
    (0x003D, '='),
    (0x003C, '<'),
    (0x003E, '>'),
    (0x00B1, '±'),
    (0x2213, '∓'),
    (0x00D7, '×'),
    (0x00F7, '÷'),
    (0x00B7, '·'),
    (0x22C5, '·'), // TeX \cdot
    (0x2218, '∘'), // TeX \circ
    (0x2264, '≤'),
    (0x2265, '≥'),
    (0x2260, '≠'),
    (0x2261, '≡'),
    (0x2248, '≈'),
    (0x223C, '∼'),
    (0x221D, '∝'),
    (0x2208, '∈'),
    (0x2209, '∉'),
    (0x2282, '⊂'),
    (0x2286, '⊆'),
    (0x222A, '∪'),
    (0x2229, '∩'),
    (0x2190, '←'),
    (0x2192, '→'),
    (0x2194, '↔'),
    (0x21D2, '⇒'),
    (0x21D4, '⇔'),
    (0x221E, '∞'),
    (0x2234, '∴'),
    (0x2235, '∵'),
    (0x2225, '∥'),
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

  // Baseline-aligned punctuation, logic & geometry symbols.
  const baselinePunct = <(int, String)>[
    (0x002C, ','),
    (0x002E, '.'),
    (0x003A, ':'),
    (0x2236, ':'), // TeX math ratio colon
    (0x003B, ';'),
    (0x0021, '!'),
    (0x002F, '/'),
    (0x2200, '∀'),
    (0x2203, '∃'),
    (0x2205, '∅'), // U+2300 (\diameter) keeps its own OpenType outline.
    (0x22A5, '⊥'),
    (0x2220, '∠'),
  ];
  for (final (cp, ch) in baselinePunct) {
    register(cp, _HandGlyphSpec(ch));
  }

  _fontGlyphTables[font] = map;
  return map;
}
