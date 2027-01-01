// Interactive 10-second live studio sandbox shown during DSH-EDU onboarding.
//
// Lets students experience DSH-EDU's core superpowers offline in seconds before
// any API key or runtime setup completes:
// 1. Live scrubbable equation (powered by [EduLiveEquationEvaluator])
// 2. Freehand Hold-to-Snap shape recognition on procedural paper
//    (powered by [EduShapeRecognizer] & [EduPaperBackground])
// 3. Sub-5ms offline step-by-step derivation check catching lost roots
//    (powered by [EduDerivationChecker])

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../board/edu_derivation_checker.dart';
import '../../board/edu_live_equation_model.dart';
import '../../board/edu_shape_recognizer.dart';
import '../board/edu_paper_background.dart';
import '../edu/edu_studio_tokens.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// Which interactive micro-demo is active inside [EduOnboardingSandbox].
enum EduSandboxToy {
  equation('equation', '活体公式', 'Live Formula'),
  ink('ink', '笔迹规整', 'Shape Snap'),
  derivation('derivation', '逐行查错', 'Step Check');

  const EduSandboxToy(this.id, this.labelZh, this.labelEn);

  final String id;
  final String labelZh;
  final String labelEn;

  String label({required bool english}) => english ? labelEn : labelZh;
}

/// Computes exact real roots for the sandbox parabola `y = a*(x - h)^2 + c`,
/// including roots that fall outside the visible plot interval `[xMin, xMax]`.
List<double> computeSandboxParabolaRoots({
  required double a,
  required double h,
  double c = -2.0,
}) {
  if (!a.isFinite || !h.isFinite || !c.isFinite || a.abs() < 1e-9) {
    return const [];
  }
  final rhs = -c / a;
  if (rhs < -1e-12) return const [];
  if (rhs.abs() <= 1e-12) return [h];
  final delta = math.sqrt(rhs);
  final r1 = h - delta;
  final r2 = h + delta;
  return r1 <= r2 ? [r1, r2] : [r2, r1];
}

/// Formats `y = a*(x - h)^2 - 2` cleanly without double minus signs (`x - -2.5`).
String formatSandboxParabolaFormula({required double a, required double h}) {
  final aStr = a.toStringAsFixed(1);
  if (h.abs() < 0.05) {
    return 'y = ${aStr}x² - 2';
  }
  final sign = h > 0 ? '-' : '+';
  return 'y = $aStr(x $sign ${h.abs().toStringAsFixed(1)})² - 2';
}

/// Formats real roots of the sandbox parabola, flagging any real root located
/// outside `[xMin, xMax]` so narrow plot viewports never hide valid solutions.
String formatSandboxParabolaRoots({
  required double a,
  required double h,
  required double xMin,
  required double xMax,
  required bool english,
}) {
  final roots = computeSandboxParabolaRoots(a: a, h: h);
  if (roots.isEmpty) {
    return english ? 'No real roots' : '无实根';
  }
  return roots
      .map((r) {
        final value = r.abs() < 0.05 ? '0.0' : r.toStringAsFixed(1);
        final outside = r < xMin || r > xMax;
        if (!outside) return value;
        return english ? '$value (off-plot)' : '$value（窗外）';
      })
      .join(', ');
}

/// Self-contained 10-second interactive playground for DSH-EDU first run.
class EduOnboardingSandbox extends StatefulWidget {
  const EduOnboardingSandbox({
    super.key,
    this.initialToy = EduSandboxToy.equation,
    this.initialPaperStyle = EduPaperStyle.dotGrid,
    this.compact = false,
    this.english = false,
    this.onInteracted,
  });

  final EduSandboxToy initialToy;
  final EduPaperStyle initialPaperStyle;

  /// Reduces canvas height and stacks dense rows cleanly for narrow phones
  /// or large accessibility text scales.
  final bool compact;
  final bool english;

  /// Fires at most once per toy (`'equation'`, `'ink'`, or `'derivation'`) when
  /// the student interacts with that live micro-demo.
  final ValueChanged<String>? onInteracted;

  @override
  State<EduOnboardingSandbox> createState() => _EduOnboardingSandboxState();
}

class _EduOnboardingSandboxState extends State<EduOnboardingSandbox> {
  late EduSandboxToy _activeToy = widget.initialToy;
  final Set<String> _tried = <String>{};

  // Toy 1: Live scrubbable parabola y = a*(x - h)^2 - 2.
  late EduLiveEquationSpec _eqSpec = _buildEquationSpec(a: 1.0, h: 1.0);
  late EduLiveEquationAnalysis _eqAnalysis = EduLiveEquationEvaluator.analyze(_eqSpec, sampleCount: 140);

  // Toy 2: Mini Hold-to-Snap ink canvas on procedural vector paper.
  late EduPaperStyle _paperStyle = widget.initialPaperStyle;
  List<Offset> _rawStroke = const [];
  EduShapeRecognitionResult? _snappedResult;
  bool _sketchAttemptedWithoutMatch = false;

  // Toy 3: Sub-5ms offline derivation check for x^2 = x.
  String _selectedStep2 = '';
  EduDerivationReport? _derivationReport;

  static EduLiveEquationSpec _buildEquationSpec({required double a, required double h}) => EduLiveEquationSpec(
    title: '二次函数顶点与实根',
    lhs: 'y',
    expression: 'a*(x - h)^2 - 2',
    independentVar: 'x',
    params: [
      EduScrubParam(
        name: 'a',
        label: 'a',
        value: a,
        min: -2.0,
        max: 2.5,
        step: 0.1,
        defaultValue: 1.0,
      ),
      EduScrubParam(
        name: 'h',
        label: 'h',
        value: h,
        min: -2.5,
        max: 2.5,
        step: 0.1,
        defaultValue: 1.0,
      ),
    ],
    xMin: -4.5,
    xMax: 5.5,
    yMin: -4.5,
    yMax: 5.5,
    probeX: h + 1.0,
  );

  void _markTried(EduSandboxToy toy) {
    if (!_tried.add(toy.id)) return;
    HapticFeedback.selectionClick();
    widget.onInteracted?.call(toy.id);
  }

  void _updateEquationParam(String name, double value) {
    final safeValue = name == 'a' && value.abs() < 0.2 ? (value >= 0 ? 0.2 : -0.2) : value;
    final next = _eqSpec.withParamValue(name, safeValue);
    setState(() {
      _eqSpec = next;
      _eqAnalysis = EduLiveEquationEvaluator.analyze(next, sampleCount: 140);
    });
    _markTried(EduSandboxToy.equation);
  }

  void _onInkStart(Offset pos) {
    setState(() {
      _rawStroke = [pos];
      _snappedResult = null;
      _sketchAttemptedWithoutMatch = false;
    });
  }

  void _onInkUpdate(Offset pos) {
    if (_rawStroke.isEmpty) return;
    if ((_rawStroke.last - pos).distance < 1.5) return;
    setState(() {
      _rawStroke = [..._rawStroke, pos];
    });
  }

  void _onInkEnd() {
    if (_rawStroke.length < 4) return;
    final result = EduShapeRecognizer.recognize(_rawStroke, minConfidence: 0.65);
    setState(() {
      _snappedResult = result;
      _sketchAttemptedWithoutMatch = result == null;
    });
    if (result != null) {
      _markTried(EduSandboxToy.ink);
    }
  }

  void _onInkCancel() {
    if (_rawStroke.isEmpty && _snappedResult == null && !_sketchAttemptedWithoutMatch) return;
    setState(() {
      _rawStroke = const [];
      _snappedResult = null;
      _sketchAttemptedWithoutMatch = false;
    });
  }

  void _runSampleWobblyCircle(Size canvasSize) {
    final cx = canvasSize.width * 0.5;
    final cy = canvasSize.height * 0.5;
    final r = math.min(canvasSize.width, canvasSize.height) * 0.32;
    final pts = <Offset>[];
    for (var i = 0; i <= 40; i++) {
      final t = (i / 40) * math.pi * 2;
      final jitter = math.sin(t * 5) * (r * 0.055);
      pts.add(Offset(cx + (r + jitter) * math.cos(t), cy + (r - jitter * 0.8) * math.sin(t)));
    }
    final result = EduShapeRecognizer.recognize(pts, minConfidence: 0.65);
    setState(() {
      _rawStroke = pts;
      _snappedResult = result;
      _sketchAttemptedWithoutMatch = result == null;
    });
    _markTried(EduSandboxToy.ink);
  }

  void _checkDerivationChoice(String line2) {
    final report = EduDerivationChecker.check([line2], initialExpression: 'x^2 = x');
    setState(() {
      _selectedStep2 = line2;
      _derivationReport = report;
    });
    _markTried(EduSandboxToy.derivation);
  }

  String _paperChipLabel(EduPaperStyle style, {required bool english}) {
    if (!english) return style.label;
    return switch (style) {
      EduPaperStyle.plain => 'Plain',
      EduPaperStyle.dotGrid => 'Dot',
      EduPaperStyle.graphGrid => 'Graph',
      EduPaperStyle.cornell => 'Cornell',
      EduPaperStyle.chalkboard => 'Chalk',
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = EduStudioPalette.of(context);
    final english = widget.english;

    return DecoratedBox(
      key: const ValueKey('edu-onboarding-sandbox'),
      decoration: ShapeDecoration(
        color: palette.card,
        shape: Squircle.border(
          AppShape.lg,
          side: BorderSide(color: palette.hairline, width: 0.8),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.all(widget.compact ? 12 : 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildHeader(theme, palette, english),
            SizedBox(height: widget.compact ? 10 : 12),
            _buildToySelector(theme, palette, english),
            SizedBox(height: widget.compact ? 10 : 14),
            AnimatedSwitcher(
              duration: AppMotion.reduced(context) ? Duration.zero : const Duration(milliseconds: 180),
              child: switch (_activeToy) {
                EduSandboxToy.equation => _buildEquationToy(theme, palette, english),
                EduSandboxToy.ink => _buildInkToy(theme, palette, english),
                EduSandboxToy.derivation => _buildDerivationToy(theme, palette, english),
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(ThemeData theme, EduStudioPalette palette, bool english) {
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 6,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(AppIcons.write, size: 15, color: palette.accent),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                english ? '10s live preview · offline' : '10 秒先上手体验 · 无需联网与密钥',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: palette.ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        DecoratedBox(
          decoration: ShapeDecoration(
            color: _tried.isNotEmpty ? palette.masteryContainer : palette.surfaceLow,
            shape: const StadiumBorder(),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            child: Text(
              english ? '${_tried.length}/3 tried' : '已试 ${_tried.length}/3',
              key: const ValueKey('edu-sandbox-tried-counter'),
              style: theme.textTheme.labelSmall?.copyWith(
                color: _tried.isNotEmpty ? palette.onMasteryContainer : palette.inkSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildToySelector(ThemeData theme, EduStudioPalette palette, bool english) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final toy in EduSandboxToy.values)
          _SandboxTabChip(
            key: ValueKey('edu-sandbox-tab-${toy.id}'),
            label: toy.label(english: english),
            selected: _activeToy == toy,
            completed: _tried.contains(toy.id),
            palette: palette,
            onTap: () => setState(() => _activeToy = toy),
          ),
      ],
    );
  }

  Widget _buildEquationToy(ThemeData theme, EduStudioPalette palette, bool english) {
    final aParam = _eqSpec.paramByName('a')!;
    final hParam = _eqSpec.paramByName('h')!;
    final exactRoots = computeSandboxParabolaRoots(a: aParam.value, h: hParam.value);
    final rootText = formatSandboxParabolaRoots(
      a: aParam.value,
      h: hParam.value,
      xMin: _eqSpec.xMin,
      xMax: _eqSpec.xMax,
      english: english,
    );

    return Column(
      key: const ValueKey('edu-sandbox-equation-pane'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            Text(
              formatSandboxParabolaFormula(a: aParam.value, h: hParam.value),
              key: const ValueKey('edu-sandbox-formula-readout'),
              style: theme.textTheme.titleSmall?.copyWith(
                fontFamily: 'monospace',
                color: palette.ink,
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(
              english ? 'Roots: $rootText' : '实根：$rootText',
              key: const ValueKey('edu-sandbox-roots-readout'),
              style: theme.textTheme.labelSmall?.copyWith(color: palette.accent, fontWeight: FontWeight.w600),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: AppShape.radiusMd,
          child: SizedBox(
            height: widget.compact ? 116 : 148,
            child: RepaintBoundary(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: palette.surfaceLow,
                  border: Border.all(color: palette.hairline, width: 0.6),
                  borderRadius: AppShape.radiusMd,
                ),
                child: CustomPaint(
                  painter: _MiniParabolaPainter(
                    analysis: _eqAnalysis,
                    exactRoots: exactRoots,
                    palette: palette,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        _ParamScrubRow(
          sliderKey: const ValueKey('edu-sandbox-slider-a'),
          label: 'a',
          value: aParam.value,
          min: aParam.lowerBound,
          max: aParam.upperBound,
          palette: palette,
          onChanged: (v) => _updateEquationParam('a', v),
        ),
        _ParamScrubRow(
          sliderKey: const ValueKey('edu-sandbox-slider-h'),
          label: 'h',
          value: hParam.value,
          min: hParam.lowerBound,
          max: hParam.upperBound,
          palette: palette,
          onChanged: (v) => _updateEquationParam('h', v),
        ),
      ],
    );
  }

  Widget _buildInkToy(ThemeData theme, EduStudioPalette palette, bool english) {
    final canvasHeight = widget.compact ? 128.0 : 156.0;
    final snapped = _snappedResult;
    final statusText = snapped != null
        ? (english
              ? 'Snapped to ${snapped.kind.name} (${(snapped.confidence * 100).round()}%)'
              : '已规整为：${snapped.labelZh}（置信度 ${(snapped.confidence * 100).round()}%）')
        : _sketchAttemptedWithoutMatch
        ? (english
              ? 'Keep drawing a clearer line, circle, or triangle'
              : '自由笔迹已保留；画近似圆/直线/三角形可触发规整')
        : (english
              ? 'Draw a rough circle, line, or triangle — release to snap'
              : '在纸上随手画一个歪圆、直线或三角形，松手即规整');

    return Column(
      key: const ValueKey('edu-sandbox-ink-pane'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final style in [EduPaperStyle.dotGrid, EduPaperStyle.graphGrid, EduPaperStyle.chalkboard])
                  ChoiceChip(
                    label: Text(_paperChipLabel(style, english: english)),
                    selected: _paperStyle == style,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => setState(() => _paperStyle = style),
                  ),
              ],
            ),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                ActionChip(
                  key: const ValueKey('edu-sandbox-demo-circle'),
                  label: Text(english ? 'Demo Circle' : '试画歪圆'),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _runSampleWobblyCircle(Size(260, canvasHeight)),
                ),
                if (_rawStroke.isNotEmpty)
                  ActionChip(
                    key: const ValueKey('edu-sandbox-clear-ink'),
                    label: Text(english ? 'Clear' : '清空'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() {
                      _rawStroke = const [];
                      _snappedResult = null;
                      _sketchAttemptedWithoutMatch = false;
                    }),
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: AppShape.radiusMd,
          child: SizedBox(
            height: canvasHeight,
            child: RawGestureDetector(
              key: const ValueKey('edu-sandbox-ink-canvas'),
              behavior: HitTestBehavior.opaque,
              gestures: <Type, GestureRecognizerFactory>{
                _EagerInkGestureRecognizer: GestureRecognizerFactoryWithHandlers<_EagerInkGestureRecognizer>(
                  () => _EagerInkGestureRecognizer(
                    onStart: _onInkStart,
                    onUpdate: _onInkUpdate,
                    onEnd: _onInkEnd,
                    onCancel: _onInkCancel,
                  ),
                  (_EagerInkGestureRecognizer instance) {
                    instance
                      ..onStart = _onInkStart
                      ..onUpdate = _onInkUpdate
                      ..onEnd = _onInkEnd
                      ..onCancel = _onInkCancel;
                  },
                ),
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  EduPaperBackground(style: _paperStyle),
                  RepaintBoundary(
                    child: CustomPaint(
                      painter: _MiniSnapInkPainter(
                        rawPoints: _rawStroke,
                        snapped: _snappedResult,
                        inkColor: _paperStyle.isDarkSurface ? const Color(0xFFF3F4EE) : palette.ink,
                        snappedColor: _paperStyle.isDarkSurface ? const Color(0xFF7AD7C2) : palette.accent,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          statusText,
          key: const ValueKey('edu-sandbox-ink-status'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: snapped != null ? palette.mastery : palette.inkSecondary,
            fontWeight: snapped != null ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ],
    );
  }

  String _formatDerivationHeadline(EduDerivationStepResult stepResult, {required bool english}) {
    if (!english) {
      if (stepResult.status == EduDerivationStatus.equivalent) {
        return '等价推导 ✓ — 完整保留了全部实根';
      }
      if (stepResult.status == EduDerivationStatus.rootSetChanged) {
        return switch (_selectedStep2) {
          'x^2 + x = 0' => '解集改变 · 移项变号导致实根由 x = 1 变为 x = -1',
          'x = 1' => '解集改变 · 两边同除以 x 丢掉了实根 x = 0',
          _ => '${stepResult.status.badgeLabel} · ${stepResult.message}',
        };
      }
      return '${stepResult.status.badgeLabel} · ${stepResult.message}';
    }
    return switch (stepResult.status) {
      EduDerivationStatus.equivalent => 'Equivalent step ✓ — all real roots preserved',
      EduDerivationStatus.rootSetChanged => switch (_selectedStep2) {
        'x^2 + x = 0' => 'Solution set changed · Sign flip shifted root x = 1 to x = -1',
        'x = 1' => 'Solution set changed · Dividing by x dropped root x = 0',
        _ => 'Solution set changed · Real root set differs from the previous line',
      },
      EduDerivationStatus.signFlipSuspected => 'Sign error suspected · Term sign flipped during transposition',
      EduDerivationStatus.constantOffsetError => 'Constant offset error · Step differs by a constant term',
      EduDerivationStatus.domainMismatch => 'Domain changed · Check excluded values before simplifying',
      EduDerivationStatus.notEquivalent => 'Not equivalent · Solution set differs from the previous line',
      EduDerivationStatus.undecided => 'Could not verify locally · Check algebraic assumptions',
      EduDerivationStatus.syntaxError => 'Syntax error · Check brackets and operators',
      EduDerivationStatus.empty => 'Empty step',
    };
  }

  Widget _buildDerivationToy(ThemeData theme, EduStudioPalette palette, bool english) {
    final stepResult = _derivationReport?.steps.isNotEmpty == true ? _derivationReport!.steps.first : null;
    final choices = const [
      ('x = 1', '两边同除以 x → x = 1', 'Divide by x → x = 1'),
      ('x*(x - 1) = 0', '移项因式分解 → x(x - 1) = 0', 'Factor → x(x - 1) = 0'),
      ('x^2 + x = 0', '移项变号错 → x² + x = 0', 'Sign flip → x² + x = 0'),
    ];

    return Column(
      key: const ValueKey('edu-sandbox-derivation-pane'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        DecoratedBox(
          decoration: ShapeDecoration(
            color: palette.surfaceLow,
            shape: Squircle.border(AppShape.md),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  english ? 'Step 1 (Given equation)' : '第 1 步（原方程）',
                  style: theme.textTheme.labelSmall?.copyWith(color: palette.inkTertiary),
                ),
                const SizedBox(height: 2),
                Text(
                  'x² = x',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontFamily: 'monospace',
                    color: palette.ink,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          english ? 'Pick Step 2 — offline CAS checks equivalence in <5ms:' : '点选第 2 步推导，体验离线 CAS 毫秒级揪错：',
          style: theme.textTheme.bodySmall?.copyWith(color: palette.inkSecondary),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (expr, labelZh, labelEn) in choices)
              ChoiceChip(
                key: ValueKey('edu-sandbox-deriv-$expr'),
                label: Text(
                  english ? labelEn : labelZh,
                  softWrap: true,
                ),
                selected: _selectedStep2 == expr,
                onSelected: (_) => _checkDerivationChoice(expr),
              ),
          ],
        ),
        if (stepResult != null) ...[
          const SizedBox(height: 10),
          DecoratedBox(
            key: const ValueKey('edu-sandbox-deriv-result'),
            decoration: ShapeDecoration(
              color: stepResult.status == EduDerivationStatus.equivalent
                  ? palette.masteryContainer
                  : palette.amberContainer,
              shape: Squircle.border(AppShape.md),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _formatDerivationHeadline(stepResult, english: english),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: stepResult.status == EduDerivationStatus.equivalent
                          ? palette.onMasteryContainer
                          : palette.onAmberContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (stepResult.counterexampleX != null) ...[
                    const SizedBox(height: 3),
                    Text(
                      english
                          ? 'Counterexample: x = ${EduDerivationChecker.formatNumber(stepResult.counterexampleX!)}'
                          : '反例点：x = ${EduDerivationChecker.formatNumber(stepResult.counterexampleX!)}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontFamily: 'monospace',
                        color: palette.onAmberContainer,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Immediately wins the gesture arena on pointer down so slow vertical strokes
/// inside the mini ink canvas are never stolen by an enclosing [ScrollView].
class _EagerInkGestureRecognizer extends OneSequenceGestureRecognizer {
  _EagerInkGestureRecognizer({
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    required this.onCancel,
  });

  ValueChanged<Offset> onStart;
  ValueChanged<Offset> onUpdate;
  VoidCallback onEnd;
  VoidCallback onCancel;

  int? _activePointer;

  @override
  String get debugDescription => 'eagerInk';

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (_activePointer != null) return;
    _activePointer = event.pointer;
    startTrackingPointer(event.pointer, event.transform);
    resolve(GestureDisposition.accepted);
    onStart(event.localPosition);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _activePointer) return;
    if (event is PointerMoveEvent) {
      onUpdate(event.localPosition);
    } else if (event is PointerUpEvent) {
      _activePointer = null;
      stopTrackingPointer(event.pointer);
      onEnd();
    } else if (event is PointerCancelEvent) {
      _activePointer = null;
      stopTrackingPointer(event.pointer);
      onCancel();
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}
}

class _SandboxTabChip extends StatelessWidget {
  const _SandboxTabChip({
    super.key,
    required this.label,
    required this.selected,
    required this.completed,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool completed;
  final EduStudioPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: selected ? palette.accentContainer : palette.surfaceLow,
      shape: Squircle.border(
        AppShape.sm,
        side: BorderSide(
          color: selected ? palette.accent : palette.hairline,
          width: selected ? 1.1 : 0.6,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: AppShape.radiusSm,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: selected ? palette.onAccentContainer : palette.inkSecondary,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
              if (completed) ...[
                const SizedBox(width: 4),
                Icon(AppIcons.done, size: 13, color: palette.mastery),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ParamScrubRow extends StatelessWidget {
  const _ParamScrubRow({
    required this.sliderKey,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.palette,
    required this.onChanged,
  });

  final Key sliderKey;
  final String label;
  final double value;
  final double min;
  final double max;
  final EduStudioPalette palette;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 52),
          child: Text(
            '$label=${value.toStringAsFixed(1)}',
            maxLines: 1,
            style: theme.textTheme.labelSmall?.copyWith(
              fontFamily: 'monospace',
              color: palette.ink,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            ),
            child: Slider(
              key: sliderKey,
              value: value.clamp(min, max),
              min: min,
              max: max,
              onChanged: onChanged,
            ),
          ),
        ),
      ],
    );
  }
}

class _MiniParabolaPainter extends CustomPainter {
  const _MiniParabolaPainter({
    required this.analysis,
    required this.exactRoots,
    required this.palette,
  });

  final EduLiveEquationAnalysis analysis;
  final List<double> exactRoots;
  final EduStudioPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final spec = analysis.spec;
    final xMin = spec.xMin;
    final xMax = spec.xMax;
    final yMin = spec.yMin;
    final yMax = spec.yMax;
    Offset toScreen(double x, double y) => Offset(
      ((x - xMin) / (xMax - xMin)) * size.width,
      size.height - ((y - yMin) / (yMax - yMin)) * size.height,
    );

    // Subtle axes.
    final axisPaint = Paint()
      ..color = palette.outline.withValues(alpha: 0.45)
      ..strokeWidth = 1.0;
    final origin = toScreen(0, 0);
    if (origin.dy >= 0 && origin.dy <= size.height) {
      canvas.drawLine(Offset(0, origin.dy), Offset(size.width, origin.dy), axisPaint);
    }
    if (origin.dx >= 0 && origin.dx <= size.width) {
      canvas.drawLine(Offset(origin.dx, 0), Offset(origin.dx, size.height), axisPaint);
    }

    // Live curve segments.
    final curvePaint = Paint()
      ..color = palette.accent
      ..strokeWidth = 2.4
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    for (final seg in analysis.segments) {
      if (seg.points.length < 2) continue;
      final path = Path();
      final p0 = toScreen(seg.points.first.x, seg.points.first.y);
      path.moveTo(p0.dx, p0.dy);
      for (var i = 1; i < seg.points.length; i++) {
        final pt = toScreen(seg.points[i].x, seg.points[i].y);
        path.lineTo(pt.dx, pt.dy);
      }
      canvas.drawPath(path, curvePaint);
    }

    // Real-root dots (in-window dots + subtle edge arrows for off-plot roots).
    final rootFill = Paint()..color = palette.mastery;
    final rootStroke = Paint()
      ..color = palette.card
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final axisY = origin.dy.clamp(8.0, size.height - 8.0);
    for (final rootX in exactRoots) {
      if (rootX >= xMin && rootX <= xMax) {
        final pos = toScreen(rootX, 0);
        if (pos.dy >= 0 && pos.dy <= size.height) {
          canvas.drawCircle(pos, 4.5, rootFill);
          canvas.drawCircle(pos, 4.5, rootStroke);
        }
      } else {
        // Off-plot directional chevron on the left/right edge along the x-axis.
        final isRight = rootX > xMax;
        final tipX = isRight ? size.width - 4.0 : 4.0;
        final baseX = isRight ? size.width - 11.0 : 11.0;
        final chevron = Path()
          ..moveTo(tipX, axisY)
          ..lineTo(baseX, axisY - 4.5)
          ..lineTo(baseX, axisY + 4.5)
          ..close();
        canvas.drawPath(chevron, rootFill);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _MiniParabolaPainter oldDelegate) =>
      oldDelegate.analysis != analysis || oldDelegate.exactRoots != exactRoots || oldDelegate.palette != palette;
}

class _MiniSnapInkPainter extends CustomPainter {
  const _MiniSnapInkPainter({
    required this.rawPoints,
    required this.snapped,
    required this.inkColor,
    required this.snappedColor,
  });

  final List<Offset> rawPoints;
  final EduShapeRecognitionResult? snapped;
  final Color inkColor;
  final Color snappedColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (rawPoints.length < 2) return;
    final rawPaint = Paint()
      ..color = snapped != null ? inkColor.withValues(alpha: 0.22) : inkColor
      ..strokeWidth = snapped != null ? 1.5 : 2.6
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final rawPath = Path()..moveTo(rawPoints.first.dx, rawPoints.first.dy);
    for (var i = 1; i < rawPoints.length; i++) {
      rawPath.lineTo(rawPoints[i].dx, rawPoints[i].dy);
    }
    canvas.drawPath(rawPath, rawPaint);

    final result = snapped;
    if (result != null && result.snappedPoints.length >= 2) {
      final snapPaint = Paint()
        ..color = snappedColor
        ..strokeWidth = 2.8
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      final snapPath = Path()..moveTo(result.snappedPoints.first.dx, result.snappedPoints.first.dy);
      for (var i = 1; i < result.snappedPoints.length; i++) {
        snapPath.lineTo(result.snappedPoints[i].dx, result.snappedPoints[i].dy);
      }
      canvas.drawPath(snapPath, snapPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _MiniSnapInkPainter oldDelegate) =>
      oldDelegate.rawPoints != rawPoints ||
      oldDelegate.snapped != snapped ||
      oldDelegate.inkColor != inkColor ||
      oldDelegate.snappedColor != snappedColor;
}
