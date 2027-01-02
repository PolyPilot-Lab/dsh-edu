// Printable Study-Sheet Exporter for DSH-EDU infinite whiteboards.
// Exports any [EduBoardDoc] + handwritten [EduInkStroke] annotations into:
//   1. Crisp Markdown study sheet (`exportBoardToMarkdown`)
//   2. Self-contained, zero-network, print-ready HTML with inline vector SVG
//      handwriting overlay (`exportBoardToHtml`)
// Pure Dart outside lib/ui/ to obey test/arch/import_direction_test.dart.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

import 'edu_board_cue.dart';
import 'edu_board_ink.dart';
import 'edu_board_layout.dart';
import 'edu_board_model.dart';
import 'edu_board_vision_payload.dart';
import 'edu_lab_humanities_spec.dart' show EduPredictChallenge;
import 'edu_lab_prob_matrix_spec.dart' show EduProbabilityMode;
import 'edu_lab_stem_v3_spec.dart';

/// Escapes untrusted text for safe insertion into HTML body text and quoted attributes.
String escapeBoardHtml(String input) {
  if (input.isEmpty) return '';
  final buf = StringBuffer();
  for (var i = 0; i < input.length; i++) {
    switch (input.codeUnitAt(i)) {
      case 0x26: // &
        buf.write('&amp;');
      case 0x3C: // <
        buf.write('&lt;');
      case 0x3E: // >
        buf.write('&gt;');
      case 0x22: // "
        buf.write('&quot;');
      case 0x27: // '
        buf.write('&#39;');
      default:
        buf.writeCharCode(input.codeUnitAt(i));
    }
  }
  return buf.toString();
}

/// Freeze the same visible cards and writing slices as the live board.
/// Archives have no prediction state. Only an explicit set (even an empty
/// one) applies live prediction gates and includes revealed quiz feedback.
/// Live callers pass the renderer’s [canRenderUi] predicate. Without it,
/// an unverified UI cannot make a protected body public.
EduBoardDoc visibleBoardForExport(
  EduBoardDoc doc,
  int revealedCount, {
  Map<String, double> stepWriteProgress = const {},
  EduBoardLiveReveal? liveReveal,
  Set<String>? unlockedPredictStepIds,
  bool Function(String json)? canRenderUi,
}) {
  return visibleBoardSnapshot(
    doc,
    revealedCount: revealedCount,
    stepWriteProgress: stepWriteProgress,
    liveReveal: liveReveal,
    unlockedPredictStepIds: unlockedPredictStepIds,
    canRenderUi: canRenderUi,
    forStudySheet: true,
    formatPredictionBody: unlockedPredictStepIds == null ? null : _visibleExportStep,
  );
}

String _visibleExportStep(String body, EduPredictChallenge predict) {
  if (!predict.hasCorrectAnswer && predict.revealExplanation.isEmpty) return body;
  return [
    if (body.isNotEmpty) body,
    '先猜后看 · ${predict.question}',
    if (predict.correctIndex case final index?) '正确选项：${String.fromCharCode(0x41 + index)}. ${predict.options[index]}',
    if (predict.revealExplanation.isNotEmpty) predict.revealExplanation,
  ].join('\n');
}

// A replay can temporarily hide an earlier step. Keep the original step
// numbers in the sheet and use their upper bound for layout and cues.
int _orderLimit(EduBoardDoc doc) => doc.steps.isEmpty ? 0 : doc.steps.last.order + 1;

EduBoardLayout _sheetLayout(EduBoardDoc doc) =>
    EduBoardLayout.compute(doc, visibleStepCount: _orderLimit(doc));

List<String> _visibleCueNotes(EduBoardDoc doc, EduBoardStep step) => [
  for (final cue in step.cues)
    if (cue.kind != EduCueKind.clear &&
        cue.note != null &&
        cue.note!.trim().isNotEmpty &&
        cue.targetsVisible(doc, _orderLimit(doc), owner: step))
      cue.note!.trim(),
];

/// Exports [doc] and optional student [strokes] into a clean, printable Markdown study sheet.
String exportBoardToMarkdown(
  EduBoardDoc doc, {
  List<EduInkStroke> strokes = const [],
  String? ledgerStatusBadge,
  String? studentNotes,
}) {
  final buf = StringBuffer();
  buf.writeln('# ${doc.title}');
  buf.writeln();

  // Metadata header block
  final metaLines = <String>[
    if (doc.subject != null && doc.subject!.trim().isNotEmpty) '- **学科：** ${doc.subject!.trim()}',
    if (ledgerStatusBadge != null && ledgerStatusBadge.trim().isNotEmpty)
      '- **掌握状态：** ${ledgerStatusBadge.trim()}',
    if (doc.ledgerKey != null && doc.ledgerKey!.trim().isNotEmpty)
      '- **知识点索引：** `${doc.ledgerKey!.trim()}`',
    '- **板书结构：** ${doc.columns.length} 栏 · ${doc.steps.length} 步'
        '${doc.labCount > 0 ? ' · ${doc.labCount} 个互动实验' : ''}'
        '${strokes.isNotEmpty ? ' · ${strokes.length} 笔手写批注' : ''}',
  ];
  for (final line in metaLines) {
    buf.writeln(line);
  }
  buf.writeln();
  buf.writeln('---');
  buf.writeln();

  // Columns and step-by-step derivations
  for (var cIdx = 0; cIdx < doc.columns.length; cIdx++) {
    final col = doc.columns[cIdx];
    buf.writeln('## ${col.title}');
    buf.writeln();

    for (final step in col.steps) {
      buf.writeln('### 第 ${step.order + 1} 步 · 【${step.kind.label}】${step.title}');
      buf.writeln();

      if (step.formula != null && step.formula!.trim().isNotEmpty) {
        buf.writeln(_formatDisplayFormulaMarkdown(step.formula!.trim()));
        buf.writeln();
      }

      if (step.body.trim().isNotEmpty) {
        buf.writeln(step.body.trim());
        buf.writeln();
      }

      if (step.why != null && step.why!.trim().isNotEmpty) {
        buf.writeln('> **易错点 / 为什么：** ${step.why!.trim()}');
        buf.writeln();
      }

      final labSummary = _describeLabForStudySheet(step.lab, step.uiJson);
      if (labSummary != null) {
        buf.writeln('- **互动实验摘要：** $labSummary');
        buf.writeln();
      }

      final cueNotes = _visibleCueNotes(doc, step);
      if (cueNotes.isNotEmpty) {
        buf.writeln('- **板书重点提示：** ${cueNotes.join('；')}');
        buf.writeln();
      }
    }
  }

  // Consolidated key pitfalls section (if any step has `why` or `kind == note`)
  final pitfalls = <({int stepNum, String title, String text})>[];
  for (final step in doc.steps) {
    if (step.why != null && step.why!.trim().isNotEmpty) {
      pitfalls.add((stepNum: step.order + 1, title: step.title, text: step.why!.trim()));
    } else if (step.kind == EduStepKind.note && step.body.trim().isNotEmpty) {
      pitfalls.add((stepNum: step.order + 1, title: step.title, text: step.body.trim()));
    }
  }
  if (pitfalls.isNotEmpty) {
    buf.writeln('## 易错点与关键提醒汇总');
    buf.writeln();
    for (final item in pitfalls) {
      buf.writeln('- **第 ${item.stepNum} 步（${item.title}）：** ${item.text}');
    }
    buf.writeln();
  }

  // Student notes section
  if (studentNotes != null && studentNotes.trim().isNotEmpty) {
    buf.writeln('## 我的学习笔记');
    buf.writeln();
    buf.writeln(studentNotes.trim());
    buf.writeln();
  }

  // Handwritten annotations summary
  if (strokes.isNotEmpty) {
    final summary = _summarizeStrokes(doc, strokes, _sheetLayout(doc));
    buf.writeln('## 手写批注摘要');
    buf.writeln();
    final counts = <String>[
      if (summary.blueCount > 0) '蓝笔 ${summary.blueCount} 笔',
      if (summary.redCount > 0) '红笔 ${summary.redCount} 笔',
      if (summary.highlighterCount > 0) '荧光笔 ${summary.highlighterCount} 笔',
      if (summary.arrowCount > 0) '箭头标注 ${summary.arrowCount} 处',
    ];
    buf.writeln('共记录 **${summary.totalStrokes} 笔**手写批注（${counts.join('，')}）。');
    buf.writeln();
    for (final stepSummary in summary.perStep) {
      buf.writeln(
        '- **第 ${stepSummary.step.order + 1} 步「${stepSummary.step.title}」：** '
        '${stepSummary.strokeCount} 笔（${stepSummary.gestures.join('、')}）',
      );
    }
    if (summary.unassignedCount > 0) {
      buf.writeln('- **空白草稿区：** ${summary.unassignedCount} 笔自由演算');
    }
    buf.writeln();
  }

  return '${buf.toString().trimRight()}\n';
}

/// Exports [doc] and optional student [strokes] into a self-contained, zero-network,
/// print-ready HTML study sheet with an inline vector `<svg>` rendering all student
/// ink strokes (blue/red calligraphy, highlighter, and arrowheads).
String exportBoardToHtml(
  EduBoardDoc doc, {
  List<EduInkStroke> strokes = const [],
  EduBoardSurface surface = EduBoardSurface.whiteboard,
  String? ledgerStatusBadge,
  String? studentNotes,
}) {
  final palette = _SurfacePalette.forSurface(surface);
  final layout = _sheetLayout(doc);
  strokes = [
    for (final stroke in strokes) stroke.atCardOrigin(layout.steps[stroke.cardId]?.rect.topLeft),
  ];
  final strokeSummary = strokes.isNotEmpty ? _summarizeStrokes(doc, strokes, layout) : null;

  final escapedTitle = escapeBoardHtml(doc.title);
  final escapedSubject = doc.subject != null && doc.subject!.trim().isNotEmpty
      ? escapeBoardHtml(doc.subject!.trim())
      : null;
  final escapedBadge = ledgerStatusBadge != null && ledgerStatusBadge.trim().isNotEmpty
      ? escapeBoardHtml(ledgerStatusBadge.trim())
      : null;
  final escapedLedgerKey = doc.ledgerKey != null && doc.ledgerKey!.trim().isNotEmpty
      ? escapeBoardHtml(doc.ledgerKey!.trim())
      : null;

  final buf = StringBuffer();
  buf.writeln('<!DOCTYPE html>');
  buf.writeln('<html lang="zh-CN">');
  buf.writeln('<head>');
  buf.writeln('  <meta charset="UTF-8">');
  buf.writeln('  <meta name="viewport" content="width=device-width, initial-scale=1.0">');
  buf.writeln(
    '  <meta http-equiv="Content-Security-Policy" '
    'content="default-src \'none\'; style-src \'unsafe-inline\'; img-src data:; '
    'font-src \'none\'; script-src \'none\'; connect-src \'none\';">',
  );
  buf.writeln('  <title>$escapedTitle — DSH-EDU 学习板书</title>');
  buf.writeln('  <style>');
  buf.writeln(_buildInlineCss(palette, surface));
  buf.writeln('  </style>');
  buf.writeln('</head>');
  buf.writeln('<body class="surface-${surface.name}">');
  buf.writeln('  <main class="sheet">');

  // Academic header
  buf.writeln('    <header class="sheet-header">');
  buf.writeln('      <div class="header-top">');
  buf.writeln('        <span class="kicker">DSH-EDU 互动白板学习单</span>');
  buf.writeln('        <div class="badges">');
  if (escapedSubject != null) {
    buf.writeln('          <span class="badge badge-subject">$escapedSubject</span>');
  }
  if (escapedBadge != null) {
    buf.writeln('          <span class="badge badge-ledger">$escapedBadge</span>');
  }
  buf.writeln('          <span class="badge badge-surface">${escapeBoardHtml(surface.label)}</span>');
  buf.writeln('        </div>');
  buf.writeln('      </div>');
  buf.writeln('      <h1 class="sheet-title">$escapedTitle</h1>');
  buf.writeln('      <div class="sheet-meta">');
  buf.writeln('        <span>${doc.columns.length} 栏板书</span>');
  buf.writeln('        <span>${doc.steps.length} 个步骤</span>');
  if (doc.labCount > 0) {
    buf.writeln('        <span>${doc.labCount} 个可动实验</span>');
  }
  if (strokes.isNotEmpty) {
    buf.writeln('        <span>${strokes.length} 笔手写批注</span>');
  }
  if (escapedLedgerKey != null) {
    buf.writeln('        <span class="mono">知识点: $escapedLedgerKey</span>');
  }
  buf.writeln('      </div>');
  buf.writeln('    </header>');

  // Columns and step cards
  buf.writeln('    <section class="board-columns" aria-label="白板推导步骤">');
  for (final col in doc.columns) {
    buf.writeln('      <div class="board-column">');
    buf.writeln('        <h2 class="column-title">${escapeBoardHtml(col.title)}</h2>');
    buf.writeln('        <div class="column-steps">');
    for (final step in col.steps) {
      final kindClass = 'kind-${step.kind.name}';
      buf.writeln('          <article class="step-card $kindClass" data-step-id="${escapeBoardHtml(step.id)}">');
      buf.writeln('            <header class="step-header">');
      buf.writeln('              <span class="step-order">第 ${step.order + 1} 步</span>');
      buf.writeln('              <span class="step-kind">${escapeBoardHtml(step.kind.label)}</span>');
      buf.writeln('              <h3 class="step-title">${escapeBoardHtml(step.title)}</h3>');
      buf.writeln('            </header>');

      if (step.formula != null && step.formula!.trim().isNotEmpty) {
        buf.writeln(
          '            <div class="step-formula"><code>${escapeBoardHtml(step.formula!.trim())}</code></div>',
        );
      }

      if (step.body.trim().isNotEmpty) {
        buf.writeln('            <p class="step-body">${_formatSafeInlineBodyHtml(step.body.trim())}</p>');
      }

      if (step.why != null && step.why!.trim().isNotEmpty) {
        buf.writeln('            <aside class="step-why">');
        buf.writeln('              <strong>易错点 / 为什么：</strong>${_formatSafeInlineBodyHtml(step.why!.trim())}');
        buf.writeln('            </aside>');
      }

      final labSummary = _describeLabForStudySheet(step.lab, step.uiJson);
      if (labSummary != null) {
        buf.writeln(
          '            <div class="step-lab"><span class="lab-tag">互动实验</span> ${escapeBoardHtml(labSummary)}</div>',
        );
      }

      final cueNotes = _visibleCueNotes(doc, step);
      if (cueNotes.isNotEmpty) {
        buf.writeln(
          '            <div class="step-cues"><strong>重点提示：</strong>${escapeBoardHtml(cueNotes.join('；'))}</div>',
        );
      }

      buf.writeln('          </article>');
    }
    buf.writeln('        </div>');
    buf.writeln('      </div>');
  }
  buf.writeln('    </section>');

  // Vector SVG Handwritten Ink Overlay section
  if (strokes.isNotEmpty) {
    buf.writeln('    <section class="ink-section" aria-label="学生手写板书矢量图">');
    buf.writeln('      <div class="section-head">');
    buf.writeln('        <h2>手写批注矢量还原</h2>');
    buf.writeln('        <div class="ink-legend">');
    if (strokeSummary!.blueCount > 0) {
      buf.writeln(
        '          <span><i class="swatch" style="background:${palette.blueInk}"></i>蓝笔 ${strokeSummary.blueCount}</span>',
      );
    }
    if (strokeSummary.redCount > 0) {
      buf.writeln(
        '          <span><i class="swatch" style="background:${palette.redInk}"></i>红笔 ${strokeSummary.redCount}</span>',
      );
    }
    if (strokeSummary.highlighterCount > 0) {
      buf.writeln(
        '          <span><i class="swatch" style="background:${palette.highlighterInk}"></i>荧光笔 ${strokeSummary.highlighterCount}</span>',
      );
    }
    if (strokeSummary.arrowCount > 0) {
      buf.writeln('          <span>箭头标注 ${strokeSummary.arrowCount}</span>');
    }
    buf.writeln('        </div>');
    buf.writeln('      </div>');
    buf.writeln('      <div class="ink-canvas-frame">');
    buf.writeln(_buildInkOverlaySvg(doc: doc, layout: layout, strokes: strokes, palette: palette, surface: surface));
    buf.writeln('      </div>');

    if (strokeSummary.perStep.isNotEmpty || strokeSummary.unassignedCount > 0) {
      buf.writeln('      <ul class="ink-summary-list">');
      for (final item in strokeSummary.perStep) {
        buf.writeln(
          '        <li><strong>第 ${item.step.order + 1} 步「${escapeBoardHtml(item.step.title)}」：</strong>'
          '${item.strokeCount} 笔（${escapeBoardHtml(item.gestures.join('、'))}）</li>',
        );
      }
      if (strokeSummary.unassignedCount > 0) {
        buf.writeln('        <li><strong>空白草稿区：</strong>${strokeSummary.unassignedCount} 笔自由演算</li>');
      }
      buf.writeln('      </ul>');
    }
    buf.writeln('    </section>');
  }

  // Student notes section
  if (studentNotes != null && studentNotes.trim().isNotEmpty) {
    buf.writeln('    <section class="notes-section" aria-label="学生笔记">');
    buf.writeln('      <h2>我的学习笔记</h2>');
    buf.writeln('      <div class="notes-body">${_formatSafeInlineBodyHtml(studentNotes.trim())}</div>');
    buf.writeln('    </section>');
  }

  buf.writeln('    <footer class="sheet-footer">');
  buf.writeln('      <span>由 DSH-EDU 离线生成 · 支持直接打印或导出 PDF</span>');
  buf.writeln('    </footer>');
  buf.writeln('  </main>');
  buf.writeln('</body>');
  buf.writeln('</html>');
  return buf.toString();
}

// -----------------------------------------------------------------------------
// Inline SVG ink renderer
// -----------------------------------------------------------------------------

String _buildInkOverlaySvg({
  required EduBoardDoc doc,
  required EduBoardLayout layout,
  required List<EduInkStroke> strokes,
  required _SurfacePalette palette,
  required EduBoardSurface surface,
}) {
  Rect? worldBounds;
  if (layout.steps.isNotEmpty) {
    worldBounds = layout.bounds;
  }
  for (final stroke in strokes) {
    final sBounds = _finiteStrokeBounds(stroke);
    if (sBounds == null) continue;
    worldBounds = worldBounds == null ? sBounds : worldBounds.expandToInclude(sBounds);
  }
  final padded = (worldBounds ?? const Rect.fromLTWH(0, 0, 420, 260)).inflate(28.0);
  final vbX = _fmtNum(padded.left);
  final vbY = _fmtNum(padded.top);
  final vbW = _fmtNum(math.max(120.0, padded.width));
  final vbH = _fmtNum(math.max(100.0, padded.height));

  final buf = StringBuffer();
  buf.writeln(
    '        <svg class="ink-overlay-svg" '
    'viewBox="$vbX $vbY $vbW $vbH" preserveAspectRatio="xMidYMid meet" '
    'role="img" aria-label="白板手写笔迹矢量图（共 ${strokes.length} 笔）">',
  );

  // Subtle background reference rectangles for board step cards so student ink has spatial context.
  if (layout.steps.isNotEmpty) {
    buf.writeln('          <g class="svg-board-guides" aria-hidden="true">');
    for (final col in layout.columns) {
      buf.writeln(
        '            <text x="${_fmtNum(col.left + 4)}" y="${_fmtNum(EduBoardMetrics.boardOriginY + 18)}" '
        'fill="${palette.svgGuideText}" font-size="13" font-weight="700">'
        '${escapeBoardHtml(col.title)}</text>',
      );
    }
    for (final placed in layout.steps.values) {
      final r = placed.rect;
      buf.writeln(
        '            <rect x="${_fmtNum(r.left)}" y="${_fmtNum(r.top)}" '
        'width="${_fmtNum(r.width)}" height="${_fmtNum(r.height)}" rx="10" '
        'fill="${palette.svgCardFill}" stroke="${palette.svgCardStroke}" stroke-width="1.2" '
        'stroke-dasharray="5 4" />',
      );
      buf.writeln(
        '            <text x="${_fmtNum(r.left + 12)}" y="${_fmtNum(r.top + 22)}" '
        'fill="${palette.svgGuideText}" font-size="11.5" font-weight="600">'
        'S${placed.step.order + 1} · ${escapeBoardHtml(_truncate(placed.step.title, 22))}</text>',
      );
    }
    buf.writeln('          </g>');
  }

  // Render highlighter strokes first (underneath), then pen strokes & arrow wings on top.
  final highlighters = [for (final s in strokes) if (s.kind == EduInkKind.highlighter) s];
  final pens = [for (final s in strokes) if (s.kind != EduInkKind.highlighter) s];

  if (highlighters.isNotEmpty) {
    final blendStyle = surface.isDarkBoard ? '' : ' style="mix-blend-mode:multiply"';
    buf.writeln('          <g class="svg-ink-highlighters"$blendStyle>');
    for (final stroke in highlighters) {
      _writeHighlighterSvg(buf, stroke, palette);
    }
    buf.writeln('          </g>');
  }

  if (pens.isNotEmpty) {
    buf.writeln('          <g class="svg-ink-pens">');
    for (final stroke in pens) {
      _writePenSvg(buf, stroke, palette);
    }
    buf.writeln('          </g>');
  }

  buf.write('        </svg>');
  return buf.toString();
}

void _writeHighlighterSvg(StringBuffer buf, EduInkStroke stroke, _SurfacePalette palette) {
  final pts = _finitePoints(stroke.points);
  if (pts.isEmpty) return;
  final w = _safeStrokeWidth(stroke.width);
  if (pts.length == 1) {
    buf.writeln(
      '            <circle cx="${_fmtNum(pts.first.dx)}" cy="${_fmtNum(pts.first.dy)}" '
      'r="${_fmtNum(w / 2)}" fill="${palette.highlighterInk}" fill-opacity="${palette.highlighterOpacity}" '
      'data-ink-kind="highlighter" />',
    );
    return;
  }
  final d = _buildSmoothCenterlinePath(pts);
  buf.writeln(
    '            <path d="$d" fill="none" stroke="${palette.highlighterInk}" '
    'stroke-opacity="${palette.highlighterOpacity}" stroke-width="${_fmtNum(w)}" '
    'stroke-linecap="square" stroke-linejoin="round" data-ink-kind="highlighter" />',
  );
}

void _writePenSvg(StringBuffer buf, EduInkStroke stroke, _SurfacePalette palette) {
  final pts = _finitePoints(stroke.points);
  if (pts.isEmpty) return;
  final color = stroke.kind == EduInkKind.red ? palette.redInk : palette.blueInk;
  final kindName = stroke.kind.name;
  final w = _safeStrokeWidth(stroke.width);

  if (pts.length == 1) {
    buf.writeln(
      '            <circle cx="${_fmtNum(pts.first.dx)}" cy="${_fmtNum(pts.first.dy)}" '
      'r="${_fmtNum(math.max(0.8, w * 0.48))}" fill="$color" data-ink-kind="$kindName" />',
    );
  } else {
    final pressures = _alignedPressures(pts.length, stroke.pressures);
    final outline = buildTaperedStrokeOutline(pts, pressures, w);
    if (outline.length >= 3) {
      final d = _buildClosedSmoothPolygonPath(outline);
      buf.writeln('            <path d="$d" fill="$color" data-ink-kind="$kindName" />');
    } else {
      final d = _buildSmoothCenterlinePath(pts);
      buf.writeln(
        '            <path d="$d" fill="none" stroke="$color" stroke-width="${_fmtNum(w)}" '
        'stroke-linecap="round" stroke-linejoin="round" data-ink-kind="$kindName" />',
      );
    }
  }

  // Render hand-drawn arrow wings when present.
  for (final rawWing in stroke.extras) {
    final wing = _finitePoints(rawWing);
    if (wing.length < 2) continue;
    final wingOutline = buildTaperedStrokeOutline(
      wing,
      List<double>.filled(wing.length, 0.92),
      w * 0.92,
    );
    if (wingOutline.length >= 3) {
      final d = _buildClosedSmoothPolygonPath(wingOutline);
      buf.writeln(
        '            <path d="$d" fill="$color" data-ink-kind="$kindName" data-ink-role="arrow-wing" />',
      );
    } else {
      final d = _buildSmoothCenterlinePath(wing);
      buf.writeln(
        '            <path d="$d" fill="none" stroke="$color" stroke-width="${_fmtNum(w * 0.92)}" '
        'stroke-linecap="round" stroke-linejoin="round" data-ink-kind="$kindName" data-ink-role="arrow-wing" />',
      );
    }
  }
}

String _buildSmoothCenterlinePath(List<Offset> pts) {
  final buf = StringBuffer('M${_fmtNum(pts.first.dx)},${_fmtNum(pts.first.dy)}');
  for (var i = 1; i < pts.length - 1; i++) {
    final midX = (pts[i].dx + pts[i + 1].dx) / 2;
    final midY = (pts[i].dy + pts[i + 1].dy) / 2;
    buf.write(' Q${_fmtNum(pts[i].dx)},${_fmtNum(pts[i].dy)} ${_fmtNum(midX)},${_fmtNum(midY)}');
  }
  buf.write(' L${_fmtNum(pts.last.dx)},${_fmtNum(pts.last.dy)}');
  return buf.toString();
}

String _buildClosedSmoothPolygonPath(List<Offset> outline) {
  final buf = StringBuffer('M${_fmtNum(outline.first.dx)},${_fmtNum(outline.first.dy)}');
  for (var i = 1; i < outline.length; i++) {
    final prev = outline[i - 1];
    final curr = outline[i];
    final midX = (prev.dx + curr.dx) / 2;
    final midY = (prev.dy + curr.dy) / 2;
    buf.write(' Q${_fmtNum(prev.dx)},${_fmtNum(prev.dy)} ${_fmtNum(midX)},${_fmtNum(midY)}');
  }
  buf.write(' Z');
  return buf.toString();
}

// -----------------------------------------------------------------------------
// Stroke analysis & lab description helpers
// -----------------------------------------------------------------------------

final class _StepInkSummary {
  const _StepInkSummary({
    required this.step,
    required this.strokeCount,
    required this.gestures,
  });

  final EduBoardStep step;
  final int strokeCount;
  final List<String> gestures;
}

final class _BoardInkSummary {
  const _BoardInkSummary({
    required this.totalStrokes,
    required this.blueCount,
    required this.redCount,
    required this.highlighterCount,
    required this.arrowCount,
    required this.perStep,
    required this.unassignedCount,
  });

  final int totalStrokes;
  final int blueCount;
  final int redCount;
  final int highlighterCount;
  final int arrowCount;
  final List<_StepInkSummary> perStep;
  final int unassignedCount;
}

_BoardInkSummary _summarizeStrokes(EduBoardDoc doc, List<EduInkStroke> strokes, EduBoardLayout layout) {
  var blueCount = 0;
  var redCount = 0;
  var highlighterCount = 0;
  var arrowCount = 0;

  final cardRects = {for (final entry in layout.steps.entries) entry.key: entry.value.rect};
  final stepById = {for (final s in doc.steps) s.id: s};
  final perStepCounts = <String, int>{};
  final perStepGestures = <String, Set<String>>{};
  var unassignedCount = 0;

  for (final stroke in strokes) {
    switch (stroke.kind) {
      case EduInkKind.blue:
        blueCount++;
      case EduInkKind.red:
        redCount++;
      case EduInkKind.highlighter:
        highlighterCount++;
    }
    if (stroke.extras.isNotEmpty) arrowCount++;

    final bounds = _finiteStrokeBounds(stroke);
    if (bounds == null || cardRects.isEmpty) {
      unassignedCount++;
      continue;
    }
    final nearId = stroke.cardId ?? nearestStepIdForPoint(bounds.center, cardRects);
    final nearStep = nearId == null ? null : stepById[nearId];
    final nearRect = nearId == null ? null : cardRects[nearId];
    if (nearStep == null || nearRect == null) {
      unassignedCount++;
      continue;
    }
    perStepCounts[nearStep.id] = (perStepCounts[nearStep.id] ?? 0) + 1;
    final gesture = describeInkGesture(
      stroke.atCardOrigin(nearRect.topLeft),
      nearRect,
      hasLab: nearStep.lab != null || nearStep.uiJson != null,
    );
    (perStepGestures[nearStep.id] ??= <String>{}).add(gesture);
  }

  final perStep = <_StepInkSummary>[
    for (final step in doc.steps)
      if ((perStepCounts[step.id] ?? 0) > 0)
        _StepInkSummary(
          step: step,
          strokeCount: perStepCounts[step.id]!,
          gestures: perStepGestures[step.id]!.toList(growable: false),
        ),
  ];

  return _BoardInkSummary(
    totalStrokes: strokes.length,
    blueCount: blueCount,
    redCount: redCount,
    highlighterCount: highlighterCount,
    arrowCount: arrowCount,
    perStep: perStep,
    unassignedCount: unassignedCount,
  );
}

String? _describeLabForStudySheet(EduLabSpec? lab, String? uiJson) {
  if (lab != null) {
    return switch (lab) {
      EduLabTangent() =>
        '${lab.typeLabel}：y = ${_fmtNum(lab.coefficient)}·x^${lab.power}，'
            'x₀ = ${_fmtNum(lab.at)}，y(x₀) = ${_fmtNum(lab.evalY(lab.at))}，'
            '切线斜率 k = ${_fmtNum(lab.evalSlope(lab.at))}'
            '${lab.label != null ? '（${lab.label}）' : ''}',
      EduLabIntegral() =>
        '${lab.typeLabel}：∫[${_fmtNum(lab.lower)}, ${_fmtNum(lab.upper)}] '
            '${_fmtNum(lab.coefficient)}·x^${lab.power} dx，'
            '精确值 = ${_fmtNum(lab.exactIntegral())}，'
            'n=${lab.initialDivisions} 中点估计 = ${_fmtNum(lab.midpointEstimate(lab.initialDivisions))}'
            '${lab.label != null ? '（${lab.label}）' : ''}',
      EduLabVectorPlane() => _describeVectorPlane(lab),
      EduLabExprCalculus(:final spec) =>
        '${spec.typeLabel}：f(x) = ${spec.expr}，区间 [${_fmtNum(spec.xMin)}, ${_fmtNum(spec.xMax)}]'
            '${spec.label != null ? '（${spec.label}）' : ''}',
      EduLabSignalWave(:final spec) =>
        '${spec.typeLabel}（${spec.mode.label}）${spec.label != null ? '：${spec.label}' : ''}',
      EduLabProbability(:final spec) =>
        spec.mode == EduProbabilityMode.bayes
            ? '${spec.typeLabel}：P(${spec.eventALabel})=${_fmtNum(spec.pA)}，'
                'P(${spec.eventALabel}|${spec.eventBLabel})=${_fmtNum(spec.pAGivenB * 100)}%'
            : '${spec.typeLabel}：E[X]=${_fmtNum(spec.expectedValue)}，'
                'P(${_fmtNum(spec.intervalLow)}≤X≤${_fmtNum(spec.intervalHigh)})=${_fmtNum(spec.intervalProbability() * 100)}%',
      EduLabMatrixSteps(:final spec) =>
        '${spec.typeLabel}：${spec.rowCount}×${spec.colCount}，秩=${spec.rank}'
            '${spec.determinant != null ? '，det=${_fmtNum(spec.determinant!)}' : ''}',
      EduLabConceptMap() => _describeConceptMap(lab),
      EduLabClozeRecall(:final spec) =>
        '${spec.typeLabel}：${spec.prompt}（${spec.blankCount} 处主动回忆空）',
      EduLabStemV3(:final spec) =>
        '${lab.typeLabel}：${_describeStemLab(spec)}${spec.label != null ? '（${spec.label}）' : ''}',
    };
  }
  if (uiJson != null && uiJson.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(uiJson);
      if (decoded is Map && decoded['title'] is String && (decoded['title'] as String).trim().isNotEmpty) {
        return '交互组件（dsh-ui）：${(decoded['title'] as String).trim()}';
      }
    } catch (_) {}
    return '嵌入交互组件（dsh-ui）';
  }
  return null;
}

String _describeConceptMap(EduLabConceptMap lab) {
  final spec = lab.spec;
  // Node order is for layout. Only the graph's edges establish a direction.
  final labels = {for (final node in spec.nodes) node.id: node.label};
  final connected = {
    for (final edge in spec.edges) ...[edge.from, edge.to],
  };
  final parts = [
    for (final edge in spec.edges)
      '${labels[edge.from]} → ${labels[edge.to]}${edge.label.isEmpty ? '' : '（${edge.label}）'}',
    for (final node in spec.nodes)
      if (!connected.contains(node.id)) node.label,
  ];
  return '${spec.typeLabel}：${parts.join('；')}';
}

String _describeStemLab(EduStemV3LabSpec spec) {
  // Preserve supplied precision, especially small Ka values and near-coincident vertices.
  String number(double value) {
    final text = value.toString();
    return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
  }

  String point(EduGeoPoint p) => '(${number(p.x)}, ${number(p.y)})';

  return switch (spec) {
    EduAlgorithmLabSpec() when spec.kind == EduAlgorithmKind.bfsGrid =>
      '${spec.gridRows}×${spec.gridCols} 网格，起点 ${spec.start}，终点 ${spec.goal}，'
          '障碍 ${spec.walls.isEmpty ? '无' : spec.walls.join('、')}',
    EduAlgorithmLabSpec() when spec.kind == EduAlgorithmKind.binarySearch =>
      '输入 ${spec.initialArray}，升序排列后查找目标 ${spec.target}',
    EduAlgorithmLabSpec() => '初始数组 ${spec.initialArray}',
    EduPhysicsCircuitLabSpec() when spec.mode == EduPhysicsCircuitMode.inclinedPlane =>
      '质量 ${number(spec.massKg)} kg，倾角 ${number(spec.angleDeg)}°，摩擦系数 ${number(spec.frictionMu)}，'
          '斜面长 ${number(spec.slopeLengthM)} m，g = ${number(spec.gravity)} m/s²',
    EduPhysicsCircuitLabSpec() when spec.topology == EduCircuitTopology.rcCharging =>
      '电源 ${number(spec.voltageV)} V，R = ${number(spec.r1Ohm)} Ω，C = ${number(spec.capacitanceUf)} μF，'
          't = ${number(spec.timeMs)} ms，电容电压 ≈ ${_fmtNum(spec.solveCircuit().capacitorVoltageV)} V',
    EduPhysicsCircuitLabSpec() =>
      '电源 ${number(spec.voltageV)} V，R₁ = ${number(spec.r1Ohm)} Ω，R₂ = ${number(spec.r2Ohm)} Ω，'
          '等效电阻 ≈ ${_fmtNum(spec.solveCircuit().equivalentResistanceOhm)} Ω',
    EduChemistryLabSpec() when spec.mode == EduChemistryMode.equilibrium =>
      '${spec.reactionEquation}，ΔH = ${number(spec.deltaHKj)} kJ/mol，'
          '温度 ${number(spec.temperatureK)} K，压强 ${number(spec.pressureAtm)} atm，'
          '反应物浓度倍数 ${number(spec.reactantFactor)}',
    EduChemistryLabSpec() =>
      '${spec.acidStrength == EduAcidStrength.strong ? '强酸' : '弱酸（Ka = ${number(spec.acidKa)}）'} '
          '${number(spec.acidVolumeMl)} mL（${number(spec.acidMolarity)} mol/L），'
          '加入强碱 ${number(spec.titrantVolumeMl)} mL（${number(spec.baseMolarity)} mol/L），'
          'pH ≈ ${_fmtNum(spec.solveTitration().pH)}',
    EduGeometryLabSpec() =>
      '三角形 A${point(spec.a)}，B${point(spec.b)}，C${point(spec.c)}，面积 ${number(spec.analyze().area)}',
  };
}

String _describeVectorPlane(EduLabVectorPlane lab) {
  final parts = <String>[];
  if (lab.vectors.isNotEmpty) {
    final vecStr = [
      for (final v in lab.vectors) '${v.name}=(${_fmtNum(v.x)}, ${_fmtNum(v.y)})',
    ].join('，');
    parts.add('向量 $vecStr');
  }
  if (lab.matrix != null && lab.matrix!.length == 4) {
    final m = lab.matrix!;
    final det = lab.determinant;
    parts.add(
      '矩阵 [[${_fmtNum(m[0])}, ${_fmtNum(m[1])}], [${_fmtNum(m[2])}, ${_fmtNum(m[3])}]]'
      '${det != null ? '（det = ${_fmtNum(det)}）' : ''}',
    );
  }
  return '${lab.typeLabel}${parts.isEmpty ? '' : '：${parts.join('；')}'}';
}

// -----------------------------------------------------------------------------
// Formatting & palette helpers
// -----------------------------------------------------------------------------

String _formatDisplayFormulaMarkdown(String formula) {
  if (formula.startsWith(r'$$') && formula.endsWith(r'$$') && formula.length > 4) {
    return formula;
  }
  return '\$\$\n$formula\n\$\$';
}

/// HTML-escapes [raw] first, then applies strictly safe inline formatting
/// (`**bold**`, `` `code` ``, and line breaks) so untrusted markup can never inject tags.
String _formatSafeInlineBodyHtml(String raw) {
  var safe = escapeBoardHtml(raw);
  safe = safe.replaceAllMapped(RegExp(r'\*\*([^*\n]+)\*\*'), (m) => '<strong>${m.group(1)}</strong>');
  safe = safe.replaceAllMapped(RegExp(r'`([^`\n]+)`'), (m) => '<code class="inline-code">${m.group(1)}</code>');
  safe = safe.replaceAll('\r\n', '\n').replaceAll('\n', '<br>');
  return safe;
}

List<Offset> _finitePoints(List<Offset> pts) => [
  for (final p in pts)
    if (p.dx.isFinite && p.dy.isFinite) p,
];

List<double> _alignedPressures(int count, List<double> source) {
  if (source.length == count && source.every((v) => v.isFinite)) {
    return source;
  }
  return List<double>.filled(count, 0.9);
}

double _safeStrokeWidth(double w) => (w.isFinite && w > 0) ? w.clamp(0.6, EduInkController.maxStrokeWidth) : 3.0;

Rect? _finiteStrokeBounds(EduInkStroke stroke) {
  final pts = _finitePoints(stroke.points);
  final extraPts = [for (final wing in stroke.extras) ..._finitePoints(wing)];
  if (pts.isEmpty && extraPts.isEmpty) return null;
  final r = _safeStrokeWidth(stroke.width) * 0.85;
  final first = pts.isNotEmpty ? pts.first : extraPts.first;
  var left = first.dx - r;
  var top = first.dy - r;
  var right = first.dx + r;
  var bottom = first.dy + r;
  for (final p in [...pts, ...extraPts]) {
    if (p.dx - r < left) left = p.dx - r;
    if (p.dy - r < top) top = p.dy - r;
    if (p.dx + r > right) right = p.dx + r;
    if (p.dy + r > bottom) bottom = p.dy + r;
  }
  return Rect.fromLTRB(left, top, right, bottom);
}

String _fmtNum(double v) {
  if (!v.isFinite) return '0';
  final rounded = (v * 100).roundToDouble() / 100;
  if (!rounded.isFinite || rounded.abs() > 1e15) {
    return v.toStringAsPrecision(6);
  }
  if (rounded == rounded.truncateToDouble()) {
    return rounded.toInt().toString();
  }
  final s = rounded.toStringAsFixed(2);
  if (s.endsWith('0')) return s.substring(0, s.length - 1);
  return s;
}

String _truncate(String s, int maxChars) => s.length <= maxChars ? s : '${s.substring(0, maxChars - 1)}…';

final class _SurfacePalette {
  const _SurfacePalette({
    required this.pageBg,
    required this.sheetBg,
    required this.cardBg,
    required this.cardBorder,
    required this.formulaBg,
    required this.formulaBorder,
    required this.whyBg,
    required this.whyBorder,
    required this.textPrimary,
    required this.textMuted,
    required this.accent,
    required this.badgeBg,
    required this.badgeText,
    required this.blueInk,
    required this.redInk,
    required this.highlighterInk,
    required this.highlighterOpacity,
    required this.svgCardFill,
    required this.svgCardStroke,
    required this.svgGuideText,
    required this.backgroundPatternCss,
  });

  final String pageBg;
  final String sheetBg;
  final String cardBg;
  final String cardBorder;
  final String formulaBg;
  final String formulaBorder;
  final String whyBg;
  final String whyBorder;
  final String textPrimary;
  final String textMuted;
  final String accent;
  final String badgeBg;
  final String badgeText;
  final String blueInk;
  final String redInk;
  final String highlighterInk;
  final String highlighterOpacity;
  final String svgCardFill;
  final String svgCardStroke;
  final String svgGuideText;
  final String backgroundPatternCss;

  static _SurfacePalette forSurface(EduBoardSurface surface) => switch (surface) {
    EduBoardSurface.chalkboard => const _SurfacePalette(
      pageBg: '#12201B',
      sheetBg: '#182822',
      cardBg: 'rgba(255, 255, 255, 0.045)',
      cardBorder: '#345247',
      formulaBg: 'rgba(12, 22, 18, 0.72)',
      formulaBorder: '#446A5B',
      whyBg: 'rgba(252, 211, 77, 0.11)',
      whyBorder: '#F59E0B',
      textPrimary: '#EAF4EE',
      textMuted: '#A7C3B5',
      accent: '#7FD0FF',
      badgeBg: 'rgba(127, 208, 255, 0.16)',
      badgeText: '#BCE7FF',
      blueInk: '#7FD0FF',
      redInk: '#FF9080',
      highlighterInk: '#FFDF59',
      highlighterOpacity: '0.32',
      svgCardFill: 'rgba(255, 255, 255, 0.04)',
      svgCardStroke: '#486B5E',
      svgGuideText: '#9DB8AA',
      backgroundPatternCss: 'radial-gradient(#2E473E 1px, transparent 1px); background-size: 22px 22px',
    ),
    EduBoardSurface.gridPaper => const _SurfacePalette(
      pageBg: '#EBF1F8',
      sheetBg: '#F6F9FC',
      cardBg: 'rgba(255, 255, 255, 0.88)',
      cardBorder: '#C8D9EC',
      formulaBg: '#EDF4FC',
      formulaBorder: '#B7CFE8',
      whyBg: '#FFF7ED',
      whyBorder: '#D97706',
      textPrimary: '#172536',
      textMuted: '#4C627A',
      accent: '#1F4EC4',
      badgeBg: '#E3EEFD',
      badgeText: '#1A40A3',
      blueInk: '#1F4EC4',
      redInk: '#D9402B',
      highlighterInk: '#FFDF59',
      highlighterOpacity: '0.44',
      svgCardFill: 'rgba(255, 255, 255, 0.72)',
      svgCardStroke: '#B8CCE2',
      svgGuideText: '#5C748E',
      backgroundPatternCss:
          'linear-gradient(to right, rgba(200, 217, 236, 0.45) 1px, transparent 1px), '
          'linear-gradient(to bottom, rgba(200, 217, 236, 0.45) 1px, transparent 1px); '
          'background-size: 22px 22px',
    ),
    EduBoardSurface.whiteboard => const _SurfacePalette(
      pageBg: '#EFECE3',
      sheetBg: '#FAF9F5',
      cardBg: 'rgba(255, 255, 255, 0.86)',
      cardBorder: '#DFDACB',
      formulaBg: '#F3EFE4',
      formulaBorder: '#D7CEBA',
      whyBg: '#FEF3E2',
      whyBorder: '#C96A1B',
      textPrimary: '#1F242B',
      textMuted: '#5B626E',
      accent: '#1F4EC4',
      badgeBg: '#EAE4D5',
      badgeText: '#3A3224',
      blueInk: '#1F4EC4',
      redInk: '#D9402B',
      highlighterInk: '#FFDF59',
      highlighterOpacity: '0.44',
      svgCardFill: 'rgba(255, 255, 255, 0.74)',
      svgCardStroke: '#D0C8B6',
      svgGuideText: '#6F6A5E',
      backgroundPatternCss: 'radial-gradient(#D5DCE5 1px, transparent 1px); background-size: 22px 22px',
    ),
  };
}

String _buildInlineCss(_SurfacePalette p, EduBoardSurface surface) {
  final marginRule = surface == EduBoardSurface.gridPaper
      ? 'border-left: 3px solid rgba(224, 109, 109, 0.45);'
      : '';
  return '''
    :root {
      color-scheme: ${surface.isDarkBoard ? 'dark' : 'light'};
    }
    * { box-sizing: border-box; }
    body {
      margin: 0;
      padding: 24px 16px 48px;
      background-color: ${p.pageBg};
      color: ${p.textPrimary};
      font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", "Noto Serif SC", "Songti SC", "Hiragino Sans GB", "Microsoft YaHei", Georgia, serif;
      line-height: 1.65;
      -webkit-print-color-adjust: exact;
      print-color-adjust: exact;
    }
    .sheet {
      max-width: 1080px;
      margin: 0 auto;
      padding: 32px 36px 28px;
      background-color: ${p.sheetBg};
      background-image: ${p.backgroundPatternCss};
      border: 1px solid ${p.cardBorder};
      border-radius: 16px;
      box-shadow: 0 12px 32px rgba(0, 0, 0, ${surface.isDarkBoard ? '0.35' : '0.07'});
      $marginRule
    }
    .sheet-header {
      padding-bottom: 18px;
      margin-bottom: 24px;
      border-bottom: 2px solid ${p.cardBorder};
    }
    .header-top {
      display: flex;
      flex-wrap: wrap;
      justify-content: space-between;
      align-items: center;
      gap: 10px;
      margin-bottom: 8px;
    }
    .kicker {
      font-size: 12px;
      font-weight: 700;
      letter-spacing: 0.12em;
      text-transform: uppercase;
      color: ${p.accent};
    }
    .badges {
      display: flex;
      flex-wrap: wrap;
      gap: 8px;
    }
    .badge {
      display: inline-block;
      padding: 2px 10px;
      border-radius: 999px;
      font-size: 12px;
      font-weight: 600;
      background: ${p.badgeBg};
      color: ${p.badgeText};
    }
    .badge-ledger {
      border: 1px solid ${p.accent};
    }
    .sheet-title {
      margin: 4px 0 10px;
      font-size: 26px;
      line-height: 1.3;
      letter-spacing: -0.01em;
    }
    .sheet-meta {
      display: flex;
      flex-wrap: wrap;
      gap: 14px;
      font-size: 13px;
      color: ${p.textMuted};
    }
    .mono {
      font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
    }
    .board-columns {
      display: grid;
      grid-template-columns: repeat(auto-fit, minmax(300px, 1fr));
      gap: 22px;
      align-items: start;
    }
    .board-column {
      min-width: 0;
    }
    .column-title {
      margin: 0 0 12px;
      padding-bottom: 6px;
      font-size: 16px;
      font-weight: 700;
      border-bottom: 2px dashed ${p.cardBorder};
      color: ${p.textPrimary};
    }
    .column-steps {
      display: flex;
      flex-direction: column;
      gap: 14px;
    }
    .step-card {
      padding: 14px 16px;
      background: ${p.cardBg};
      border: 1px solid ${p.cardBorder};
      border-left: 4px solid ${p.accent};
      border-radius: 10px;
      break-inside: avoid;
      page-break-inside: avoid;
    }
    .step-card.kind-problem { border-left-color: #2563EB; }
    .step-card.kind-concept { border-left-color: #0D9488; }
    .step-card.kind-hint { border-left-color: #D97706; }
    .step-card.kind-result { border-left-color: #16A34A; }
    .step-card.kind-check { border-left-color: #7C3AED; }
    .step-card.kind-note { border-left-color: #DC2626; }
    .step-header {
      display: flex;
      flex-wrap: wrap;
      align-items: baseline;
      gap: 8px;
      margin-bottom: 8px;
    }
    .step-order {
      font-size: 12px;
      font-weight: 700;
      color: ${p.textMuted};
    }
    .step-kind {
      font-size: 11px;
      font-weight: 700;
      padding: 1px 7px;
      border-radius: 4px;
      background: ${p.badgeBg};
      color: ${p.badgeText};
    }
    .step-title {
      margin: 0;
      font-size: 15px;
      font-weight: 700;
      flex: 1 1 180px;
    }
    .step-formula {
      margin: 8px 0 10px;
      padding: 10px 12px;
      background: ${p.formulaBg};
      border: 1px solid ${p.formulaBorder};
      border-radius: 8px;
      overflow-x: auto;
      font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
      font-size: 13.5px;
      line-height: 1.5;
    }
    .step-body {
      margin: 0 0 8px;
      font-size: 14px;
    }
    .inline-code {
      padding: 1px 5px;
      border-radius: 4px;
      background: ${p.formulaBg};
      font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;
      font-size: 0.92em;
    }
    .step-why {
      margin: 8px 0 0;
      padding: 8px 11px;
      background: ${p.whyBg};
      border-left: 3px solid ${p.whyBorder};
      border-radius: 6px;
      font-size: 13px;
    }
    .step-lab, .step-cues {
      margin-top: 8px;
      font-size: 12.5px;
      color: ${p.textMuted};
    }
    .lab-tag {
      display: inline-block;
      padding: 1px 6px;
      border-radius: 4px;
      background: ${p.badgeBg};
      color: ${p.badgeText};
      font-weight: 600;
      margin-right: 4px;
    }
    .ink-section, .notes-section {
      margin-top: 28px;
      padding-top: 20px;
      border-top: 2px solid ${p.cardBorder};
      break-inside: avoid;
    }
    .section-head {
      display: flex;
      flex-wrap: wrap;
      justify-content: space-between;
      align-items: center;
      gap: 10px;
      margin-bottom: 12px;
    }
    .ink-section h2, .notes-section h2 {
      margin: 0;
      font-size: 17px;
    }
    .ink-legend {
      display: flex;
      flex-wrap: wrap;
      gap: 12px;
      font-size: 12.5px;
      color: ${p.textMuted};
    }
    .swatch {
      display: inline-block;
      width: 10px;
      height: 10px;
      border-radius: 2px;
      margin-right: 5px;
      vertical-align: middle;
    }
    .ink-canvas-frame {
      background: ${p.sheetBg};
      border: 1px solid ${p.cardBorder};
      border-radius: 12px;
      padding: 10px;
      overflow: hidden;
    }
    .ink-overlay-svg {
      display: block;
      width: 100%;
      height: auto;
      max-height: 540px;
    }
    .ink-summary-list {
      margin: 12px 0 0;
      padding-left: 20px;
      font-size: 13px;
      color: ${p.textMuted};
    }
    .notes-body {
      margin-top: 10px;
      padding: 14px 16px;
      background: ${p.cardBg};
      border: 1px solid ${p.cardBorder};
      border-radius: 10px;
      font-size: 14px;
    }
    .sheet-footer {
      margin-top: 26px;
      padding-top: 12px;
      border-top: 1px dashed ${p.cardBorder};
      font-size: 12px;
      color: ${p.textMuted};
      text-align: right;
    }
    @media print {
      @page { margin: 12mm; }
      body { padding: 0; background: ${p.sheetBg}; }
      .sheet {
        max-width: none;
        padding: 12px 14px;
        border: none;
        border-radius: 0;
        box-shadow: none;
      }
      .board-columns { grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 14px; }
    }
''';
}
