// Clean-room lightweight single-line stroke-order math font renderer for DSH-EDU.
// Designed from scratch using normalized 0..1 handwriting stroke tables and
// Flutter PathMetrics.extractPath so short formulas on the hero tile and
// board cards are drawn stroke-by-stroke with a live moving chalk/marker nib.

import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Normalized stroke definition for one glyph in a `(0..1, 0..1)` box:
/// - `y = 0.08`: ascender / cap top
/// - `y = 0.36`: x-height
/// - `y = 0.80`: baseline
/// - `y = 0.98`: descender
@immutable
class _StrokeGlyph {
  const _StrokeGlyph(this.advance, this.strokes);

  /// Proportional horizontal advance in em units.
  final double advance;

  /// Ordered pen strokes; each stroke is a sequence of normalized `(x, y)` control points.
  final List<List<Offset>> strokes;
}

/// Converts simple single-line LaTeX into a stroke-font string, or returns `null`
/// when the formula requires full TeX layout (fractions, matrices, nested scripts,
/// CJK labels, or long multi-term expressions).
String? normalizeTexForStrokeFont(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.contains('\n') ||
      trimmed.contains(r'\frac') ||
      trimmed.contains(r'\dfrac') ||
      trimmed.contains(r'\tfrac') ||
      trimmed.contains(r'\begin') ||
      trimmed.contains(r'\end') ||
      trimmed.contains(r'\sum') ||
      trimmed.contains(r'\lim') ||
      trimmed.contains(r'\int_') ||
      trimmed.contains(r'\sqrt{') ||
      trimmed.contains(r'\left') ||
      trimmed.contains(r'\right') ||
      trimmed.contains(r'\overline') ||
      trimmed.contains(r'\vec') ||
      trimmed.contains(r'\hat') ||
      trimmed.contains('_')) {
    return null;
  }

  var s = trimmed;
  const replacements = <String, String>{
    r'\quad': '  ',
    r'\qquad': '  ',
    r'\,': ' ',
    r'\;': ' ',
    r'\:': ' ',
    r'\cdot': '·',
    r'\times': '×',
    r'\to': '→',
    r'\rightarrow': '→',
    r'\pi': 'π',
    r'\Delta': 'Δ',
    r'\theta': 'θ',
    r'\alpha': 'α',
    r'\beta': 'β',
    r'\lambda': 'λ',
    r'\omega': 'ω',
    r'\le': '≤',
    r'\leq': '≤',
    r'\ge': '≥',
    r'\geq': '≥',
    r'\neq': '≠',
    r'\ne': '≠',
    r'\approx': '≈',
    r'\infty': '∞',
    r'\int': '∫',
    r'\prime': '′',
    '^2': '²',
    '^{2}': '²',
    '^3': '³',
    '^{3}': '³',
  };
  for (final entry in replacements.entries) {
    s = s.replaceAll(entry.key, entry.value);
  }
  // Reject any remaining backslash commands or grouping braces.
  if (s.contains(r'\') || s.contains('{') || s.contains('}')) {
    return null;
  }
  s = s.replaceAll(RegExp(r' {3,}'), '  ').trim();
  if (s.isEmpty || s.length > 34) return null;
  return canRenderEduStrokeFormula(s) ? s : null;
}

/// Returns true when every rune in [text] is present in the clean-room stroke table.
bool canRenderEduStrokeFormula(String text) {
  if (text.isEmpty) return false;
  for (final rune in text.runes) {
    final ch = String.fromCharCode(rune);
    if (ch == ' ') continue;
    if (!_glyphs.containsKey(ch)) return false;
  }
  return true;
}

/// Pre-laid-out stroke paths for a single-line mathematical expression.
class EduStrokeFormulaLayout {
  EduStrokeFormulaLayout._(this.text, this.paths, this.lengths, this.totalLength, this.size);

  final String text;
  final List<Path> paths;
  final List<double> lengths;
  final double totalLength;
  final Size size;

  static EduStrokeFormulaLayout build(
    String text, {
    required double fontSize,
    double letterSpacing = 0.08,
    double italicSlant = 0.10,
  }) {
    final paths = <Path>[];
    final lengths = <double>[];
    var cursorX = 0.0;
    var totalLen = 0.0;

    for (final rune in text.runes) {
      final ch = String.fromCharCode(rune);
      if (ch == ' ') {
        cursorX += fontSize * 0.34;
        continue;
      }
      final glyph = _glyphs[ch];
      if (glyph == null) {
        cursorX += fontSize * 0.45;
        continue;
      }
      final slant = _isMathVariable(ch) ? italicSlant : 0.0;
      for (final pts in glyph.strokes) {
        if (pts.isEmpty) continue;
        final path = _buildSmoothStroke(
          pts,
          offsetX: cursorX,
          fontSize: fontSize,
          slant: slant,
        );
        var strokeLen = 0.0;
        for (final m in path.computeMetrics()) {
          strokeLen += m.length;
        }
        paths.add(path);
        lengths.add(strokeLen);
        totalLen += strokeLen;
      }
      cursorX += fontSize * (glyph.advance + letterSpacing);
    }

    final width = math.max(0.0, cursorX - (cursorX > 0 ? fontSize * letterSpacing : 0.0));
    return EduStrokeFormulaLayout._(text, paths, lengths, totalLen, Size(width, fontSize * 1.04));
  }

  static bool _isMathVariable(String ch) {
    if (ch.length != 1) return false;
    final code = ch.codeUnitAt(0);
    return (code >= 65 && code <= 90) || (code >= 97 && code <= 122);
  }

  static Path _buildSmoothStroke(
    List<Offset> pts, {
    required double offsetX,
    required double fontSize,
    required double slant,
  }) {
    Offset map(Offset p) {
      // Subtle right-leaning slant around the baseline for algebraic variables.
      final lean = (0.80 - p.dy) * slant;
      return Offset(offsetX + (p.dx + lean) * fontSize, p.dy * fontSize);
    }

    final path = Path();
    final first = map(pts.first);
    if (pts.length == 1) {
      path.addOval(Rect.fromCircle(center: first, radius: math.max(0.9, fontSize * 0.042)));
      return path;
    }
    path.moveTo(first.dx, first.dy);
    if (pts.length == 2) {
      final second = map(pts[1]);
      path.lineTo(second.dx, second.dy);
      return path;
    }
    for (var i = 1; i < pts.length - 1; i++) {
      final p0 = map(pts[i]);
      final p1 = map(pts[i + 1]);
      final mid = Offset((p0.dx + p1.dx) * 0.5, (p0.dy + p1.dy) * 0.5);
      path.quadraticBezierTo(p0.dx, p0.dy, mid.dx, mid.dy);
    }
    final last = map(pts.last);
    path.lineTo(last.dx, last.dy);
    return path;
  }

  /// Paints this expression progressively according to [progress] (`0.0..1.0`).
  /// Returns the bounding rectangle in canvas coordinates.
  Rect paint(
    Canvas canvas,
    Offset origin, {
    required double progress,
    required Color color,
    required double strokeWidth,
    bool chalk = false,
    Color? nibColor,
    bool showNib = true,
  }) {
    final rect = origin & size;
    final p = progress.clamp(0.0, 1.0);
    if (p <= 0.001 || paths.isEmpty) return rect;

    canvas.save();
    canvas.translate(origin.dx, origin.dy);

    final inkPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final haloPaint = Paint()
      ..color = color.withValues(alpha: chalk ? 0.22 : 0.11)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth * 2.15
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    if (p >= 0.999 || totalLength <= 0.001) {
      for (final path in paths) {
        if (chalk) canvas.drawPath(path, haloPaint);
        canvas.drawPath(path, inkPaint);
      }
      canvas.restore();
      return rect;
    }

    var remaining = totalLength * p;
    Offset? activeTip;
    final accent = nibColor ?? color;

    for (var i = 0; i < paths.length; i++) {
      final strokeLen = lengths[i];
      if (remaining <= 0.0) break;
      final path = paths[i];
      if (remaining >= strokeLen) {
        if (chalk) canvas.drawPath(path, haloPaint);
        canvas.drawPath(path, inkPaint);
        remaining -= strokeLen;
      } else {
        // Partially extract active stroke and place the moving chalk/marker nib at its tip.
        var localRem = remaining;
        for (final metric in path.computeMetrics()) {
          if (localRem <= 0.0) break;
          if (localRem >= metric.length) {
            final full = metric.extractPath(0, metric.length);
            if (chalk) canvas.drawPath(full, haloPaint);
            canvas.drawPath(full, inkPaint);
            localRem -= metric.length;
          } else {
            final sub = metric.extractPath(0, localRem);
            if (chalk) canvas.drawPath(sub, haloPaint);
            canvas.drawPath(sub, inkPaint);
            // Soft luminous freshly-written tail just behind the pen tip.
            final tailStart = math.max(0.0, localRem - math.max(10.0, strokeWidth * 4.5));
            final freshTail = metric.extractPath(tailStart, localRem);
            canvas.drawPath(
              freshTail,
              Paint()
                ..color = accent.withValues(alpha: chalk ? 0.34 : 0.24)
                ..style = PaintingStyle.stroke
                ..strokeWidth = strokeWidth * 2.4
                ..strokeCap = StrokeCap.round,
            );
            activeTip = metric.getTangentForOffset(localRem)?.position;
            localRem = 0.0;
          }
        }
        remaining = 0.0;
      }
    }

    if (showNib && activeTip != null) {
      canvas.drawCircle(activeTip, strokeWidth * 3.0, Paint()..color = accent.withValues(alpha: chalk ? 0.26 : 0.20));
      canvas.drawCircle(activeTip, strokeWidth * 1.45, Paint()..color = accent.withValues(alpha: 0.92));
      canvas.drawCircle(activeTip, strokeWidth * 0.62, Paint()..color = Colors.white);
    }

    canvas.restore();
    return rect;
  }
}

/// Widget wrapper that draws a single-line formula stroke-by-stroke at [progress].
class EduStrokeFormulaView extends StatelessWidget {
  const EduStrokeFormulaView({
    super.key,
    required this.text,
    required this.progress,
    required this.color,
    this.fontSize = 20.0,
    this.strokeWidth = 2.1,
    this.chalk = false,
    this.nibColor,
    this.showNib = true,
    this.formulaKey,
    this.semanticsLabel,
  });

  final String text;
  final double progress;
  final Color color;
  final double fontSize;
  final double strokeWidth;
  final bool chalk;
  final Color? nibColor;
  final bool showNib;

  /// Optional key attached to the tight [FittedBox] for anchor measurement.
  final Key? formulaKey;

  /// Accessible label exposed to screen readers; defaults to [text].
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final effectiveProgress = disableAnim ? 1.0 : progress.clamp(0.0, 1.0);
    final layout = EduStrokeFormulaLayout.build(text, fontSize: fontSize);
    return Semantics(
      container: true,
      label: semanticsLabel ?? text,
      readOnly: true,
      child: FittedBox(
        key: formulaKey,
        fit: BoxFit.scaleDown,
        alignment: Alignment.center,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: CustomPaint(
            size: Size(math.max(8.0, layout.size.width + 8), math.max(12.0, layout.size.height + 4)),
            painter: EduStrokeFormulaPainter(
              layout: layout,
              progress: effectiveProgress,
              color: color,
              strokeWidth: strokeWidth,
              chalk: chalk,
              nibColor: nibColor,
              showNib: showNib && !disableAnim,
            ),
          ),
        ),
      ),
    );
  }
}

class EduStrokeFormulaPainter extends CustomPainter {
  const EduStrokeFormulaPainter({
    required this.layout,
    required this.progress,
    required this.color,
    required this.strokeWidth,
    this.chalk = false,
    this.nibColor,
    this.showNib = true,
  });

  final EduStrokeFormulaLayout layout;
  final double progress;
  final Color color;
  final double strokeWidth;
  final bool chalk;
  final Color? nibColor;
  final bool showNib;

  @override
  void paint(Canvas canvas, Size size) {
    final dx = math.max(0.0, (size.width - layout.size.width) * 0.5);
    final dy = math.max(0.0, (size.height - layout.size.height) * 0.5);
    layout.paint(
      canvas,
      Offset(dx, dy),
      progress: progress,
      color: color,
      strokeWidth: strokeWidth,
      chalk: chalk,
      nibColor: nibColor,
      showNib: showNib,
    );
  }

  @override
  bool shouldRepaint(EduStrokeFormulaPainter old) =>
      old.progress != progress ||
      old.color != color ||
      old.strokeWidth != strokeWidth ||
      old.chalk != chalk ||
      old.nibColor != nibColor ||
      old.showNib != showNib ||
      old.layout.text != layout.text ||
      old.layout.size != layout.size ||
      old.layout.totalLength != layout.totalLength;
}

// ── Clean-room single-line handwriting stroke table ──────────────────────────

const Map<String, _StrokeGlyph> _glyphs = {
  // Digits 0-9
  '0': _StrokeGlyph(0.56, [
    [
      Offset(0.28, 0.14),
      Offset(0.10, 0.24),
      Offset(0.06, 0.48),
      Offset(0.12, 0.72),
      Offset(0.28, 0.80),
      Offset(0.45, 0.70),
      Offset(0.50, 0.46),
      Offset(0.44, 0.22),
      Offset(0.28, 0.14),
    ],
  ]),
  '1': _StrokeGlyph(0.42, [
    [Offset(0.10, 0.28), Offset(0.24, 0.14), Offset(0.24, 0.80)],
    [Offset(0.10, 0.80), Offset(0.38, 0.80)],
  ]),
  '2': _StrokeGlyph(0.54, [
    [
      Offset(0.08, 0.28),
      Offset(0.18, 0.14),
      Offset(0.38, 0.14),
      Offset(0.48, 0.26),
      Offset(0.44, 0.42),
      Offset(0.24, 0.60),
      Offset(0.07, 0.80),
      Offset(0.50, 0.80),
    ],
  ]),
  '3': _StrokeGlyph(0.54, [
    [
      Offset(0.10, 0.22),
      Offset(0.26, 0.14),
      Offset(0.44, 0.20),
      Offset(0.46, 0.34),
      Offset(0.24, 0.46),
      Offset(0.46, 0.54),
      Offset(0.48, 0.70),
      Offset(0.30, 0.80),
      Offset(0.10, 0.74),
    ],
  ]),
  '4': _StrokeGlyph(0.56, [
    [Offset(0.38, 0.14), Offset(0.07, 0.58), Offset(0.52, 0.58)],
    [Offset(0.38, 0.14), Offset(0.38, 0.80)],
  ]),
  '5': _StrokeGlyph(0.54, [
    [Offset(0.46, 0.15), Offset(0.14, 0.15), Offset(0.12, 0.44)],
    [
      Offset(0.12, 0.44),
      Offset(0.32, 0.38),
      Offset(0.48, 0.50),
      Offset(0.46, 0.70),
      Offset(0.28, 0.80),
      Offset(0.10, 0.74),
    ],
  ]),
  '6': _StrokeGlyph(0.54, [
    [
      Offset(0.42, 0.16),
      Offset(0.22, 0.20),
      Offset(0.09, 0.44),
      Offset(0.09, 0.68),
      Offset(0.26, 0.80),
      Offset(0.46, 0.70),
      Offset(0.46, 0.52),
      Offset(0.28, 0.44),
      Offset(0.10, 0.54),
    ],
  ]),
  '7': _StrokeGlyph(0.52, [
    [Offset(0.08, 0.16), Offset(0.48, 0.16), Offset(0.22, 0.80)],
  ]),
  '8': _StrokeGlyph(0.54, [
    [
      Offset(0.28, 0.45),
      Offset(0.12, 0.36),
      Offset(0.14, 0.20),
      Offset(0.28, 0.14),
      Offset(0.44, 0.20),
      Offset(0.44, 0.36),
      Offset(0.28, 0.45),
      Offset(0.09, 0.56),
      Offset(0.10, 0.72),
      Offset(0.28, 0.80),
      Offset(0.46, 0.72),
      Offset(0.47, 0.56),
      Offset(0.28, 0.45),
    ],
  ]),
  '9': _StrokeGlyph(0.54, [
    [
      Offset(0.45, 0.36),
      Offset(0.32, 0.48),
      Offset(0.12, 0.42),
      Offset(0.10, 0.24),
      Offset(0.28, 0.14),
      Offset(0.46, 0.24),
      Offset(0.45, 0.52),
      Offset(0.34, 0.74),
      Offset(0.14, 0.80),
    ],
  ]),

  // Superscripts & prime
  '²': _StrokeGlyph(0.36, [
    [
      Offset(0.04, 0.16),
      Offset(0.12, 0.06),
      Offset(0.26, 0.06),
      Offset(0.32, 0.15),
      Offset(0.28, 0.24),
      Offset(0.06, 0.42),
      Offset(0.34, 0.42),
    ],
  ]),
  '³': _StrokeGlyph(0.36, [
    [
      Offset(0.06, 0.10),
      Offset(0.20, 0.05),
      Offset(0.31, 0.11),
      Offset(0.29, 0.20),
      Offset(0.15, 0.24),
      Offset(0.32, 0.30),
      Offset(0.31, 0.39),
      Offset(0.18, 0.43),
      Offset(0.06, 0.39),
    ],
  ]),
  '\'': _StrokeGlyph(0.22, [
    [Offset(0.14, 0.08), Offset(0.08, 0.30)],
  ]),
  '′': _StrokeGlyph(0.22, [
    [Offset(0.16, 0.08), Offset(0.07, 0.32)],
  ]),

  // Lowercase a-z
  'a': _StrokeGlyph(0.54, [
    [
      Offset(0.44, 0.42),
      Offset(0.30, 0.36),
      Offset(0.12, 0.44),
      Offset(0.08, 0.62),
      Offset(0.16, 0.78),
      Offset(0.34, 0.78),
      Offset(0.44, 0.64),
    ],
    [Offset(0.44, 0.38), Offset(0.44, 0.76), Offset(0.50, 0.80)],
  ]),
  'b': _StrokeGlyph(0.54, [
    [Offset(0.10, 0.08), Offset(0.10, 0.80)],
    [
      Offset(0.10, 0.48),
      Offset(0.24, 0.36),
      Offset(0.42, 0.42),
      Offset(0.48, 0.58),
      Offset(0.42, 0.76),
      Offset(0.24, 0.80),
      Offset(0.10, 0.70),
    ],
  ]),
  'c': _StrokeGlyph(0.48, [
    [
      Offset(0.44, 0.44),
      Offset(0.30, 0.36),
      Offset(0.12, 0.44),
      Offset(0.08, 0.60),
      Offset(0.14, 0.76),
      Offset(0.32, 0.80),
      Offset(0.44, 0.72),
    ],
  ]),
  'd': _StrokeGlyph(0.54, [
    [
      Offset(0.44, 0.46),
      Offset(0.30, 0.36),
      Offset(0.12, 0.44),
      Offset(0.08, 0.60),
      Offset(0.14, 0.76),
      Offset(0.32, 0.80),
      Offset(0.44, 0.68),
    ],
    [Offset(0.44, 0.08), Offset(0.44, 0.80)],
  ]),
  'e': _StrokeGlyph(0.50, [
    [
      Offset(0.09, 0.56),
      Offset(0.46, 0.54),
      Offset(0.44, 0.42),
      Offset(0.28, 0.36),
      Offset(0.11, 0.44),
      Offset(0.08, 0.62),
      Offset(0.16, 0.77),
      Offset(0.34, 0.80),
      Offset(0.45, 0.74),
    ],
  ]),
  'f': _StrokeGlyph(0.42, [
    [
      Offset(0.38, 0.14),
      Offset(0.28, 0.08),
      Offset(0.20, 0.18),
      Offset(0.18, 0.52),
      Offset(0.14, 0.86),
      Offset(0.06, 0.94),
    ],
    [Offset(0.06, 0.40), Offset(0.36, 0.40)],
  ]),
  'g': _StrokeGlyph(0.52, [
    [
      Offset(0.44, 0.44),
      Offset(0.30, 0.36),
      Offset(0.12, 0.44),
      Offset(0.09, 0.60),
      Offset(0.18, 0.76),
      Offset(0.34, 0.76),
      Offset(0.44, 0.64),
    ],
    [Offset(0.44, 0.38), Offset(0.44, 0.84), Offset(0.32, 0.98), Offset(0.12, 0.94)],
  ]),
  'h': _StrokeGlyph(0.52, [
    [Offset(0.10, 0.08), Offset(0.10, 0.80)],
    [Offset(0.10, 0.50), Offset(0.24, 0.36), Offset(0.40, 0.40), Offset(0.44, 0.56), Offset(0.44, 0.80)],
  ]),
  'i': _StrokeGlyph(0.24, [
    [Offset(0.12, 0.38), Offset(0.12, 0.80)],
    [Offset(0.12, 0.20)],
  ]),
  'j': _StrokeGlyph(0.28, [
    [Offset(0.18, 0.38), Offset(0.18, 0.86), Offset(0.10, 0.98), Offset(0.02, 0.94)],
    [Offset(0.18, 0.20)],
  ]),
  'k': _StrokeGlyph(0.48, [
    [Offset(0.10, 0.08), Offset(0.10, 0.80)],
    [Offset(0.42, 0.38), Offset(0.12, 0.60), Offset(0.44, 0.80)],
  ]),
  'l': _StrokeGlyph(0.24, [
    [Offset(0.12, 0.08), Offset(0.12, 0.74), Offset(0.18, 0.80)],
  ]),
  'm': _StrokeGlyph(0.74, [
    [Offset(0.08, 0.38), Offset(0.08, 0.80)],
    [Offset(0.08, 0.48), Offset(0.20, 0.36), Offset(0.34, 0.42), Offset(0.37, 0.58), Offset(0.37, 0.80)],
    [Offset(0.37, 0.48), Offset(0.50, 0.36), Offset(0.64, 0.42), Offset(0.66, 0.58), Offset(0.66, 0.80)],
  ]),
  'n': _StrokeGlyph(0.52, [
    [Offset(0.10, 0.38), Offset(0.10, 0.80)],
    [Offset(0.10, 0.50), Offset(0.24, 0.36), Offset(0.40, 0.40), Offset(0.44, 0.56), Offset(0.44, 0.80)],
  ]),
  'o': _StrokeGlyph(0.52, [
    [
      Offset(0.26, 0.36),
      Offset(0.10, 0.44),
      Offset(0.07, 0.60),
      Offset(0.14, 0.76),
      Offset(0.28, 0.80),
      Offset(0.44, 0.74),
      Offset(0.46, 0.56),
      Offset(0.40, 0.42),
      Offset(0.26, 0.36),
    ],
  ]),
  'p': _StrokeGlyph(0.54, [
    [Offset(0.10, 0.38), Offset(0.10, 0.98)],
    [
      Offset(0.10, 0.48),
      Offset(0.24, 0.36),
      Offset(0.42, 0.42),
      Offset(0.48, 0.58),
      Offset(0.42, 0.76),
      Offset(0.24, 0.80),
      Offset(0.10, 0.70),
    ],
  ]),
  'q': _StrokeGlyph(0.54, [
    [
      Offset(0.44, 0.46),
      Offset(0.30, 0.36),
      Offset(0.12, 0.44),
      Offset(0.08, 0.60),
      Offset(0.16, 0.76),
      Offset(0.34, 0.78),
      Offset(0.44, 0.66),
    ],
    [Offset(0.44, 0.38), Offset(0.44, 0.98)],
  ]),
  'r': _StrokeGlyph(0.38, [
    [Offset(0.10, 0.38), Offset(0.10, 0.80)],
    [Offset(0.10, 0.52), Offset(0.20, 0.38), Offset(0.34, 0.38)],
  ]),
  's': _StrokeGlyph(0.46, [
    [
      Offset(0.40, 0.42),
      Offset(0.26, 0.36),
      Offset(0.10, 0.42),
      Offset(0.12, 0.52),
      Offset(0.36, 0.60),
      Offset(0.40, 0.72),
      Offset(0.26, 0.80),
      Offset(0.08, 0.74),
    ],
  ]),
  't': _StrokeGlyph(0.36, [
    [Offset(0.18, 0.14), Offset(0.18, 0.72), Offset(0.24, 0.80), Offset(0.32, 0.78)],
    [Offset(0.06, 0.38), Offset(0.32, 0.38)],
  ]),
  'u': _StrokeGlyph(0.52, [
    [Offset(0.10, 0.38), Offset(0.10, 0.68), Offset(0.20, 0.80), Offset(0.36, 0.76), Offset(0.44, 0.64)],
    [Offset(0.44, 0.38), Offset(0.44, 0.80)],
  ]),
  'v': _StrokeGlyph(0.48, [
    [Offset(0.06, 0.38), Offset(0.24, 0.80), Offset(0.42, 0.38)],
  ]),
  'w': _StrokeGlyph(0.68, [
    [Offset(0.06, 0.38), Offset(0.18, 0.80), Offset(0.34, 0.48), Offset(0.50, 0.80), Offset(0.62, 0.38)],
  ]),
  'x': _StrokeGlyph(0.50, [
    [Offset(0.08, 0.38), Offset(0.44, 0.80)],
    [Offset(0.44, 0.38), Offset(0.08, 0.80)],
  ]),
  'y': _StrokeGlyph(0.50, [
    [Offset(0.08, 0.38), Offset(0.24, 0.78)],
    [Offset(0.44, 0.38), Offset(0.20, 0.90), Offset(0.10, 0.98)],
  ]),
  'z': _StrokeGlyph(0.46, [
    [Offset(0.08, 0.38), Offset(0.42, 0.38), Offset(0.08, 0.80), Offset(0.42, 0.80)],
  ]),

  // Uppercase A-Z
  'A': _StrokeGlyph(0.64, [
    [Offset(0.06, 0.80), Offset(0.32, 0.12), Offset(0.58, 0.80)],
    [Offset(0.16, 0.56), Offset(0.48, 0.56)],
  ]),
  'B': _StrokeGlyph(0.58, [
    [Offset(0.10, 0.12), Offset(0.10, 0.80)],
    [
      Offset(0.10, 0.12),
      Offset(0.38, 0.12),
      Offset(0.50, 0.22),
      Offset(0.48, 0.38),
      Offset(0.34, 0.45),
      Offset(0.10, 0.45),
    ],
    [
      Offset(0.10, 0.45),
      Offset(0.40, 0.45),
      Offset(0.52, 0.56),
      Offset(0.50, 0.72),
      Offset(0.36, 0.80),
      Offset(0.10, 0.80),
    ],
  ]),
  'C': _StrokeGlyph(0.58, [
    [
      Offset(0.52, 0.24),
      Offset(0.36, 0.12),
      Offset(0.16, 0.20),
      Offset(0.08, 0.46),
      Offset(0.16, 0.72),
      Offset(0.36, 0.80),
      Offset(0.52, 0.70),
    ],
  ]),
  'D': _StrokeGlyph(0.60, [
    [Offset(0.10, 0.12), Offset(0.10, 0.80)],
    [
      Offset(0.10, 0.12),
      Offset(0.36, 0.14),
      Offset(0.52, 0.28),
      Offset(0.54, 0.46),
      Offset(0.50, 0.66),
      Offset(0.34, 0.80),
      Offset(0.10, 0.80),
    ],
  ]),
  'E': _StrokeGlyph(0.54, [
    [Offset(0.48, 0.12), Offset(0.10, 0.12), Offset(0.10, 0.80), Offset(0.48, 0.80)],
    [Offset(0.10, 0.45), Offset(0.40, 0.45)],
  ]),
  'F': _StrokeGlyph(0.52, [
    [Offset(0.46, 0.12), Offset(0.10, 0.12), Offset(0.10, 0.80)],
    [Offset(0.10, 0.46), Offset(0.38, 0.46)],
  ]),
  'G': _StrokeGlyph(0.62, [
    [
      Offset(0.54, 0.24),
      Offset(0.36, 0.12),
      Offset(0.14, 0.22),
      Offset(0.08, 0.48),
      Offset(0.16, 0.74),
      Offset(0.38, 0.80),
      Offset(0.54, 0.68),
      Offset(0.54, 0.48),
      Offset(0.34, 0.48),
    ],
  ]),
  'H': _StrokeGlyph(0.60, [
    [Offset(0.10, 0.12), Offset(0.10, 0.80)],
    [Offset(0.50, 0.12), Offset(0.50, 0.80)],
    [Offset(0.10, 0.46), Offset(0.50, 0.46)],
  ]),
  'I': _StrokeGlyph(0.34, [
    [Offset(0.08, 0.12), Offset(0.28, 0.12)],
    [Offset(0.18, 0.12), Offset(0.18, 0.80)],
    [Offset(0.08, 0.80), Offset(0.28, 0.80)],
  ]),
  'J': _StrokeGlyph(0.48, [
    [Offset(0.38, 0.12), Offset(0.38, 0.64), Offset(0.26, 0.80), Offset(0.10, 0.74)],
  ]),
  'K': _StrokeGlyph(0.58, [
    [Offset(0.10, 0.12), Offset(0.10, 0.80)],
    [Offset(0.52, 0.12), Offset(0.12, 0.50), Offset(0.52, 0.80)],
  ]),
  'L': _StrokeGlyph(0.50, [
    [Offset(0.10, 0.12), Offset(0.10, 0.80), Offset(0.46, 0.80)],
  ]),
  'M': _StrokeGlyph(0.72, [
    [Offset(0.08, 0.80), Offset(0.08, 0.12), Offset(0.36, 0.56), Offset(0.64, 0.12), Offset(0.64, 0.80)],
  ]),
  'N': _StrokeGlyph(0.60, [
    [Offset(0.10, 0.80), Offset(0.10, 0.12), Offset(0.50, 0.80), Offset(0.50, 0.12)],
  ]),
  'O': _StrokeGlyph(0.64, [
    [
      Offset(0.32, 0.12),
      Offset(0.12, 0.22),
      Offset(0.08, 0.46),
      Offset(0.14, 0.72),
      Offset(0.32, 0.80),
      Offset(0.52, 0.70),
      Offset(0.56, 0.46),
      Offset(0.50, 0.22),
      Offset(0.32, 0.12),
    ],
  ]),
  'P': _StrokeGlyph(0.56, [
    [Offset(0.10, 0.12), Offset(0.10, 0.80)],
    [
      Offset(0.10, 0.12),
      Offset(0.38, 0.12),
      Offset(0.50, 0.24),
      Offset(0.48, 0.40),
      Offset(0.34, 0.48),
      Offset(0.10, 0.48),
    ],
  ]),
  'Q': _StrokeGlyph(0.64, [
    [
      Offset(0.32, 0.12),
      Offset(0.12, 0.22),
      Offset(0.08, 0.46),
      Offset(0.14, 0.72),
      Offset(0.32, 0.80),
      Offset(0.52, 0.70),
      Offset(0.56, 0.46),
      Offset(0.50, 0.22),
      Offset(0.32, 0.12),
    ],
    [Offset(0.38, 0.62), Offset(0.58, 0.86)],
  ]),
  'R': _StrokeGlyph(0.58, [
    [Offset(0.10, 0.12), Offset(0.10, 0.80)],
    [
      Offset(0.10, 0.12),
      Offset(0.38, 0.12),
      Offset(0.50, 0.24),
      Offset(0.48, 0.40),
      Offset(0.34, 0.48),
      Offset(0.10, 0.48),
    ],
    [Offset(0.30, 0.48), Offset(0.52, 0.80)],
  ]),
  'S': _StrokeGlyph(0.54, [
    [
      Offset(0.46, 0.22),
      Offset(0.30, 0.12),
      Offset(0.12, 0.20),
      Offset(0.12, 0.36),
      Offset(0.42, 0.50),
      Offset(0.48, 0.68),
      Offset(0.30, 0.80),
      Offset(0.10, 0.72),
    ],
  ]),
  'T': _StrokeGlyph(0.56, [
    [Offset(0.06, 0.12), Offset(0.50, 0.12)],
    [Offset(0.28, 0.12), Offset(0.28, 0.80)],
  ]),
  'U': _StrokeGlyph(0.60, [
    [Offset(0.10, 0.12), Offset(0.10, 0.62), Offset(0.22, 0.80), Offset(0.40, 0.80), Offset(0.50, 0.62), Offset(0.50, 0.12)],
  ]),
  'V': _StrokeGlyph(0.60, [
    [Offset(0.06, 0.12), Offset(0.30, 0.80), Offset(0.54, 0.12)],
  ]),
  'W': _StrokeGlyph(0.78, [
    [Offset(0.06, 0.12), Offset(0.20, 0.80), Offset(0.39, 0.36), Offset(0.58, 0.80), Offset(0.72, 0.12)],
  ]),
  'X': _StrokeGlyph(0.58, [
    [Offset(0.08, 0.12), Offset(0.50, 0.80)],
    [Offset(0.50, 0.12), Offset(0.08, 0.80)],
  ]),
  'Y': _StrokeGlyph(0.58, [
    [Offset(0.06, 0.12), Offset(0.29, 0.48), Offset(0.52, 0.12)],
    [Offset(0.29, 0.48), Offset(0.29, 0.80)],
  ]),
  'Z': _StrokeGlyph(0.54, [
    [Offset(0.08, 0.12), Offset(0.48, 0.12), Offset(0.08, 0.80), Offset(0.48, 0.80)],
  ]),

  // Operators, punctuation & math symbols
  '+': _StrokeGlyph(0.56, [
    [Offset(0.28, 0.28), Offset(0.28, 0.72)],
    [Offset(0.06, 0.50), Offset(0.50, 0.50)],
  ]),
  '-': _StrokeGlyph(0.52, [
    [Offset(0.08, 0.50), Offset(0.44, 0.50)],
  ]),
  '−': _StrokeGlyph(0.52, [
    [Offset(0.08, 0.50), Offset(0.44, 0.50)],
  ]),
  '=': _StrokeGlyph(0.56, [
    [Offset(0.08, 0.40), Offset(0.48, 0.40)],
    [Offset(0.08, 0.60), Offset(0.48, 0.60)],
  ]),
  '×': _StrokeGlyph(0.52, [
    [Offset(0.10, 0.34), Offset(0.42, 0.66)],
    [Offset(0.42, 0.34), Offset(0.10, 0.66)],
  ]),
  '*': _StrokeGlyph(0.48, [
    [Offset(0.24, 0.22), Offset(0.24, 0.56)],
    [Offset(0.09, 0.30), Offset(0.39, 0.48)],
    [Offset(0.39, 0.30), Offset(0.09, 0.48)],
  ]),
  '·': _StrokeGlyph(0.28, [
    [Offset(0.14, 0.50)],
  ]),
  '/': _StrokeGlyph(0.42, [
    [Offset(0.36, 0.12), Offset(0.08, 0.84)],
  ]),
  '(': _StrokeGlyph(0.32, [
    [Offset(0.26, 0.10), Offset(0.12, 0.32), Offset(0.10, 0.52), Offset(0.14, 0.72), Offset(0.26, 0.90)],
  ]),
  ')': _StrokeGlyph(0.32, [
    [Offset(0.06, 0.10), Offset(0.20, 0.32), Offset(0.22, 0.52), Offset(0.18, 0.72), Offset(0.06, 0.90)],
  ]),
  '[': _StrokeGlyph(0.32, [
    [Offset(0.26, 0.10), Offset(0.10, 0.10), Offset(0.10, 0.90), Offset(0.26, 0.90)],
  ]),
  ']': _StrokeGlyph(0.32, [
    [Offset(0.06, 0.10), Offset(0.22, 0.10), Offset(0.22, 0.90), Offset(0.06, 0.90)],
  ]),
  '^': _StrokeGlyph(0.42, [
    [Offset(0.08, 0.36), Offset(0.21, 0.12), Offset(0.34, 0.36)],
  ]),
  ',': _StrokeGlyph(0.24, [
    [Offset(0.13, 0.76), Offset(0.08, 0.92)],
  ]),
  '.': _StrokeGlyph(0.22, [
    [Offset(0.11, 0.78)],
  ]),
  ':': _StrokeGlyph(0.24, [
    [Offset(0.12, 0.42)],
    [Offset(0.12, 0.76)],
  ]),
  ';': _StrokeGlyph(0.24, [
    [Offset(0.12, 0.42)],
    [Offset(0.13, 0.76), Offset(0.08, 0.92)],
  ]),
  '!': _StrokeGlyph(0.24, [
    [Offset(0.12, 0.12), Offset(0.12, 0.62)],
    [Offset(0.12, 0.78)],
  ]),
  '|': _StrokeGlyph(0.22, [
    [Offset(0.11, 0.10), Offset(0.11, 0.90)],
  ]),
  '∫': _StrokeGlyph(0.44, [
    [
      Offset(0.38, 0.12),
      Offset(0.28, 0.04),
      Offset(0.22, 0.22),
      Offset(0.20, 0.52),
      Offset(0.18, 0.84),
      Offset(0.12, 0.98),
      Offset(0.04, 0.92),
    ],
  ]),
  '√': _StrokeGlyph(0.62, [
    [Offset(0.04, 0.56), Offset(0.16, 0.52), Offset(0.26, 0.82), Offset(0.42, 0.14), Offset(0.60, 0.14)],
  ]),
  'π': _StrokeGlyph(0.60, [
    [Offset(0.06, 0.38), Offset(0.56, 0.38)],
    [Offset(0.20, 0.38), Offset(0.16, 0.80)],
    [Offset(0.42, 0.38), Offset(0.42, 0.74), Offset(0.50, 0.80)],
  ]),
  'Δ': _StrokeGlyph(0.64, [
    [Offset(0.32, 0.14), Offset(0.06, 0.80), Offset(0.58, 0.80), Offset(0.32, 0.14)],
  ]),
  'θ': _StrokeGlyph(0.52, [
    [
      Offset(0.28, 0.14),
      Offset(0.12, 0.28),
      Offset(0.08, 0.56),
      Offset(0.18, 0.78),
      Offset(0.36, 0.76),
      Offset(0.46, 0.52),
      Offset(0.42, 0.24),
      Offset(0.28, 0.14),
    ],
    [Offset(0.10, 0.48), Offset(0.44, 0.46)],
  ]),
  'α': _StrokeGlyph(0.56, [
    [
      Offset(0.48, 0.40),
      Offset(0.34, 0.68),
      Offset(0.18, 0.80),
      Offset(0.08, 0.66),
      Offset(0.10, 0.46),
      Offset(0.24, 0.38),
      Offset(0.38, 0.56),
      Offset(0.50, 0.80),
    ],
  ]),
  'β': _StrokeGlyph(0.52, [
    [
      Offset(0.10, 0.96),
      Offset(0.14, 0.22),
      Offset(0.28, 0.12),
      Offset(0.44, 0.20),
      Offset(0.40, 0.38),
      Offset(0.22, 0.46),
      Offset(0.44, 0.56),
      Offset(0.44, 0.74),
      Offset(0.26, 0.80),
      Offset(0.14, 0.74),
    ],
  ]),
  'λ': _StrokeGlyph(0.54, [
    [Offset(0.14, 0.14), Offset(0.26, 0.24), Offset(0.48, 0.80)],
    [Offset(0.31, 0.44), Offset(0.10, 0.80)],
  ]),
  'ω': _StrokeGlyph(0.66, [
    [
      Offset(0.14, 0.38),
      Offset(0.08, 0.64),
      Offset(0.18, 0.80),
      Offset(0.33, 0.64),
      Offset(0.33, 0.50),
      Offset(0.34, 0.66),
      Offset(0.48, 0.80),
      Offset(0.58, 0.64),
      Offset(0.52, 0.38),
    ],
  ]),
  '→': _StrokeGlyph(0.70, [
    [Offset(0.06, 0.50), Offset(0.64, 0.50)],
    [Offset(0.46, 0.34), Offset(0.64, 0.50), Offset(0.46, 0.66)],
  ]),
  '≤': _StrokeGlyph(0.56, [
    [Offset(0.48, 0.24), Offset(0.10, 0.44), Offset(0.48, 0.62)],
    [Offset(0.10, 0.76), Offset(0.48, 0.76)],
  ]),
  '≥': _StrokeGlyph(0.56, [
    [Offset(0.10, 0.24), Offset(0.48, 0.44), Offset(0.10, 0.62)],
    [Offset(0.10, 0.76), Offset(0.48, 0.76)],
  ]),
  '≠': _StrokeGlyph(0.56, [
    [Offset(0.08, 0.40), Offset(0.48, 0.40)],
    [Offset(0.08, 0.60), Offset(0.48, 0.60)],
    [Offset(0.40, 0.22), Offset(0.16, 0.78)],
  ]),
  '≈': _StrokeGlyph(0.58, [
    [Offset(0.06, 0.42), Offset(0.20, 0.32), Offset(0.36, 0.46), Offset(0.52, 0.36)],
    [Offset(0.06, 0.62), Offset(0.20, 0.52), Offset(0.36, 0.66), Offset(0.52, 0.56)],
  ]),
  '∞': _StrokeGlyph(0.76, [
    [
      Offset(0.38, 0.52),
      Offset(0.24, 0.36),
      Offset(0.10, 0.42),
      Offset(0.08, 0.58),
      Offset(0.22, 0.66),
      Offset(0.38, 0.52),
      Offset(0.54, 0.36),
      Offset(0.68, 0.44),
      Offset(0.68, 0.60),
      Offset(0.54, 0.66),
      Offset(0.38, 0.52),
    ],
  ]),
};
