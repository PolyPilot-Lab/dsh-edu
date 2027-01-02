// Humanities / Essay / Memorization interactive labs and Predict-Observe-Explain
// ("先猜后看") micro-challenge wrapper for the DSH-EDU infinite whiteboard:
// - ConceptMapLabWidget: auto-laid-out layered causal & comparison graph with
//   curved arrows, upstream/downstream highlighting, and expandable evidence notes
// - ClozeRecallLabWidget: inline warm masked active-recall prose with honest
//   self-assessment ("记牢了" / "有漏点")
// - EduPredictGateCard: 5-second intuition prediction gate masking child content
//   until the student picks a choice or skips

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../board/edu_lab_humanities_spec.dart';
import '../../../feel/feel.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../edu_board_interaction.dart';

// ── 1. Concept Map Lab ──────────────────────────────────────────────────────

/// Interactive layered causal, comparison, or timeline concept graph.
class ConceptMapLabWidget extends StatefulWidget {
  const ConceptMapLabWidget({super.key, required this.spec, this.onInteractionReport});

  final EduLabConceptMapSpec spec;
  final ValueChanged<String>? onInteractionReport;

  @override
  State<ConceptMapLabWidget> createState() => _ConceptMapLabWidgetState();
}

class _ConceptMapLabWidgetState extends State<ConceptMapLabWidget> {
  String? _selectedId;

  @override
  void didUpdateWidget(covariant ConceptMapLabWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedId != null && widget.spec.nodeById(_selectedId!) == null) {
      _selectedId = null;
    }
  }

  void _selectNode(EduConceptNode node, {bool allowToggleOff = true}) {
    Feel.tick();
    final nextId = (allowToggleOff && _selectedId == node.id) ? null : node.id;
    setState(() => _selectedId = nextId);
    if (nextId != null) {
      final inCount = widget.spec.incomingEdges(node.id).length;
      final outCount = widget.spec.outgoingEdges(node.id).length;
      widget.onInteractionReport?.call('概念图聚焦「${node.label}」(${node.role.label})：上游 $inCount 项、下游 $outCount 项');
    } else {
      widget.onInteractionReport?.call('概念图取消节点聚焦');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = _dshColors(context);
    final isDark = theme.brightness == Brightness.dark;

    final selectedNode = _selectedId == null ? null : widget.spec.nodeById(_selectedId!);
    final incomingIds = selectedNode == null ? const <String>{} : widget.spec.incomingNodeIds(selectedNode.id);
    final outgoingIds = selectedNode == null ? const <String>{} : widget.spec.outgoingNodeIds(selectedNode.id);
    final presentRoles = <EduConceptRole>[
      for (final role in EduConceptRole.values)
        if (widget.spec.nodes.any((n) => n.role == role)) role,
    ];

    return EduBoardInteractiveZone(
      child: _HumanitiesLabFrame(
        icon: AppIcons.diagram,
        title: widget.spec.label ?? widget.spec.typeLabel,
        badge: '${widget.spec.nodes.length} 节点',
        onReset: selectedNode != null
            ? () {
                Feel.tick();
                EduBoardGestureLock.edited(context);
                setState(() => _selectedId = null);
              }
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (presentRoles.length > 1) ...[
              Wrap(spacing: 6, runSpacing: 4, children: [for (final role in presentRoles) _RoleLegendDot(role: role)]),
              const SizedBox(height: 8),
            ],
            LayoutBuilder(
              builder: (context, constraints) {
                final availableWidth = constraints.maxWidth.isFinite && constraints.maxWidth > 0
                    ? constraints.maxWidth
                    : 340.0;
                final layout = _ConceptGraphLayout.compute(spec: widget.spec, width: availableWidth);
                final labelBg = isDark
                    ? scheme.surfaceContainerHighest.withValues(alpha: 0.92)
                    : scheme.surface.withValues(alpha: 0.94);

                return SizedBox(
                  width: layout.width,
                  height: layout.height,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: CustomPaint(
                          painter: _ConceptEdgePainter(
                            spec: widget.spec,
                            rects: layout.rects,
                            selectedId: _selectedId,
                            incomingColor: colors.warning,
                            outgoingColor: colors.success,
                            neutralColor: scheme.outline.withValues(alpha: isDark ? 0.65 : 0.72),
                            dimColor: scheme.outlineVariant.withValues(alpha: 0.35),
                            labelBg: labelBg,
                            textColor: scheme.onSurfaceVariant,
                            baseStyle: theme.textTheme.labelSmall ?? const TextStyle(fontSize: 10),
                          ),
                        ),
                      ),
                      for (final node in widget.spec.nodes)
                        if (layout.rects[node.id] case final rect?)
                          Positioned.fromRect(
                            rect: rect,
                            child: _ConceptNodePill(
                              key: ValueKey('concept-node-${node.id}'),
                              node: node,
                              selected: _selectedId == node.id,
                              isIncoming: incomingIds.contains(node.id),
                              isOutgoing: outgoingIds.contains(node.id),
                              dimmed:
                                  _selectedId != null &&
                                  _selectedId != node.id &&
                                  !incomingIds.contains(node.id) &&
                                  !outgoingIds.contains(node.id),
                              onTap: () => _selectNode(node),
                            ),
                          ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 8),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              child: selectedNode != null
                  ? _ConceptDetailCard(
                      key: ValueKey('concept-detail-${selectedNode.id}'),
                      spec: widget.spec,
                      node: selectedNode,
                      onJumpNode: (target) => _selectNode(target, allowToggleOff: false),
                    )
                  : Container(
                      key: const ValueKey('concept-detail-hint'),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerLow.withValues(alpha: isDark ? 0.55 : 0.75),
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.55)),
                      ),
                      child: Row(
                        children: [
                          Icon(AppIcons.tip, size: 13, color: colors.textTertiary),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '点击任意节点，高亮上游成因与下游后果并展开论据笔记',
                              style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, fontSize: 11.5),
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConceptGraphLayout {
  const _ConceptGraphLayout({required this.width, required this.height, required this.rects});

  final double width;
  final double height;
  final Map<String, Rect> rects;

  static _ConceptGraphLayout compute({required EduLabConceptMapSpec spec, required double width}) {
    final nodes = spec.nodes;
    if (nodes.isEmpty) {
      return _ConceptGraphLayout(width: width, height: 64, rects: const {});
    }

    final layers = _assignLayers(spec);
    final maxPerRow = width >= 440 ? 3 : (width >= 230 ? 2 : 1);

    // Split wide layers into sub-rows so every node pill stays legible without text clipping.
    final rows = <List<EduConceptNode>>[];
    for (final layer in layers) {
      for (var i = 0; i < layer.length; i += maxPerRow) {
        rows.add(layer.sublist(i, math.min(layer.length, i + maxPerRow)));
      }
    }

    const padX = 8.0;
    const padTop = 8.0;
    const padBottom = 10.0;
    const colGap = 12.0;
    const rowGap = 36.0;
    const pillHeight = 44.0;

    final innerWidth = math.max(120.0, width - padX * 2);
    final rects = <String, Rect>{};

    for (var r = 0; r < rows.length; r++) {
      final row = rows[r];
      final count = row.length;
      final maxPillW = count == 1
          ? math.min(innerWidth, 210.0)
          : math.min((innerWidth - colGap * (count - 1)) / count, 184.0);
      final pillW = math.max(72.0, maxPillW);
      final totalRowW = pillW * count + colGap * (count - 1);
      final startX = padX + math.max(0.0, (innerWidth - totalRowW) / 2);
      final y = padTop + r * (pillHeight + rowGap);

      for (var c = 0; c < count; c++) {
        final x = startX + c * (pillW + colGap);
        rects[row[c].id] = Rect.fromLTWH(x, y, pillW, pillHeight);
      }
    }

    final totalHeight = padTop + rows.length * pillHeight + math.max(0, rows.length - 1) * rowGap + padBottom;
    return _ConceptGraphLayout(width: width, height: totalHeight, rects: rects);
  }

  static List<List<EduConceptNode>> _assignLayers(EduLabConceptMapSpec spec) {
    final nodes = spec.nodes;
    final byId = {for (final n in nodes) n.id: n};

    if (spec.edges.isEmpty) {
      if (spec.isTimeline) {
        return [
          for (final n in nodes) [n],
        ];
      }
      final grouped = <int, List<EduConceptNode>>{};
      for (final n in nodes) {
        final tier = switch (n.role) {
          EduConceptRole.cause => 0,
          EduConceptRole.core || EduConceptRole.contrast => 1,
          EduConceptRole.effect => 2,
          EduConceptRole.evidence => 3,
        };
        grouped.putIfAbsent(tier, () => []).add(n);
      }
      final keys = grouped.keys.toList()..sort();
      return [for (final k in keys) grouped[k]!];
    }

    final inDegree = {for (final n in nodes) n.id: 0};
    final adj = {for (final n in nodes) n.id: <String>[]};
    for (final e in spec.edges) {
      if (!byId.containsKey(e.from) || !byId.containsKey(e.to)) continue;
      adj[e.from]!.add(e.to);
      inDegree[e.to] = (inDegree[e.to] ?? 0) + 1;
    }

    // Kahn's topological layering with cycle-safe fallback.
    final depth = <String, int>{};
    final remaining = Map<String, int>.from(inDegree);
    final visited = <String>{};
    final queue = <String>[
      for (final n in nodes)
        if ((remaining[n.id] ?? 0) == 0) n.id,
    ];
    for (final id in queue) {
      depth[id] = 0;
    }

    while (visited.length < nodes.length) {
      if (queue.isEmpty) {
        // Cycle fallback: pick unvisited node with smallest remaining in-degree.
        String? seed;
        var bestDeg = 1 << 20;
        for (final n in nodes) {
          if (visited.contains(n.id)) continue;
          final deg = remaining[n.id] ?? 0;
          if (deg < bestDeg) {
            bestDeg = deg;
            seed = n.id;
          }
        }
        if (seed == null) break;
        depth[seed] ??= 0;
        queue.add(seed);
      }

      final curr = queue.removeAt(0);
      if (!visited.add(curr)) continue;
      final currDepth = depth[curr] ?? 0;
      for (final next in adj[curr]!) {
        if (visited.contains(next)) continue;
        final candidate = currDepth + 1;
        if (candidate > (depth[next] ?? -1)) {
          depth[next] = candidate;
        }
        remaining[next] = (remaining[next] ?? 1) - 1;
        if (remaining[next]! <= 0) {
          queue.add(next);
        }
      }
    }

    final grouped = <int, List<EduConceptNode>>{};
    for (final n in nodes) {
      final d = depth[n.id] ?? 0;
      grouped.putIfAbsent(d, () => []).add(n);
    }
    final layerKeys = grouped.keys.toList()..sort();

    // Light barycenter pass to keep connected nodes visually aligned.
    final orderIndex = <String, double>{};
    final orderedLayers = <List<EduConceptNode>>[];
    for (final key in layerKeys) {
      final layer = List<EduConceptNode>.from(grouped[key]!);
      if (orderedLayers.isNotEmpty && layer.length > 1) {
        layer.sort((a, b) {
          double avgParent(EduConceptNode node) {
            final parents = spec.incomingNodeIds(node.id);
            final positions = [for (final p in parents) ?orderIndex[p]];
            if (positions.isEmpty) return 999;
            return positions.reduce((x, y) => x + y) / positions.length;
          }

          return avgParent(a).compareTo(avgParent(b));
        });
      }
      for (var i = 0; i < layer.length; i++) {
        orderIndex[layer[i].id] = i.toDouble();
      }
      orderedLayers.add(layer);
    }

    return orderedLayers;
  }
}

class _ConceptNodePill extends StatelessWidget {
  const _ConceptNodePill({
    super.key,
    required this.node,
    required this.selected,
    required this.isIncoming,
    required this.isOutgoing,
    required this.dimmed,
    required this.onTap,
  });

  final EduConceptNode node;
  final bool selected;
  final bool isIncoming;
  final bool isOutgoing;
  final bool dimmed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = _dshColors(context);
    final palette = _roleStyle(context, node.role);

    final Color borderColor;
    final double borderWidth;
    if (selected) {
      borderColor = palette.accent;
      borderWidth = 2.0;
    } else if (isIncoming) {
      borderColor = colors.warning;
      borderWidth = 1.6;
    } else if (isOutgoing) {
      borderColor = colors.success;
      borderWidth = 1.6;
    } else {
      borderColor = palette.accent.withValues(alpha: 0.42);
      borderWidth = 1.0;
    }

    final bgColor = selected
        ? palette.container
        : palette.container.withValues(alpha: (isIncoming || isOutgoing) ? 0.88 : 0.62);

    return Semantics(
      button: true,
      selected: selected,
      label: '${node.role.label}：${node.label}',
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 160),
        opacity: dimmed ? 0.42 : 1.0,
        child: Material(
          color: bgColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
            side: BorderSide(color: borderColor, width: borderWidth),
          ),
          elevation: selected ? 1.5 : 0,
          shadowColor: palette.accent.withValues(alpha: 0.28),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(11),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: isIncoming
                          ? colors.warning
                          : isOutgoing
                          ? colors.success
                          : palette.accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      node.label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: palette.onContainer,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                        height: 1.18,
                      ),
                    ),
                  ),
                  if (isIncoming || isOutgoing) ...[
                    const SizedBox(width: 3),
                    Text(
                      isIncoming ? '←' : '→',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: isIncoming ? colors.warning : colors.success,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ConceptDetailCard extends StatelessWidget {
  const _ConceptDetailCard({super.key, required this.spec, required this.node, required this.onJumpNode});

  final EduLabConceptMapSpec spec;
  final EduConceptNode node;
  final ValueChanged<EduConceptNode> onJumpNode;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = _dshColors(context);
    final palette = _roleStyle(context, node.role);
    final incoming = spec.incomingEdges(node.id);
    final outgoing = spec.outgoingEdges(node.id);

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
      decoration: BoxDecoration(
        color: palette.container.withValues(alpha: theme.brightness == Brightness.dark ? 0.34 : 0.48),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: palette.accent.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: palette.accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  node.role.label,
                  style: theme.textTheme.labelSmall?.copyWith(color: palette.accent, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  node.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: scheme.onSurface,
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                  ),
                ),
              ),
            ],
          ),
          if (node.detail.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(node.detail, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurface, height: 1.45)),
          ],
          if (incoming.isNotEmpty || outgoing.isNotEmpty) ...[
            const SizedBox(height: 7),
            Wrap(
              spacing: 6,
              runSpacing: 5,
              children: [
                for (final edge in incoming)
                  if (spec.nodeById(edge.from) case final src?)
                    _RelationJumpChip(
                      prefix: edge.label.isEmpty ? '← 成因' : '← ${edge.label}',
                      targetLabel: src.label,
                      accent: colors.warning,
                      onTap: () => onJumpNode(src),
                    ),
                for (final edge in outgoing)
                  if (spec.nodeById(edge.to) case final dst?)
                    _RelationJumpChip(
                      prefix: edge.label.isEmpty ? '→ 推演' : '→ ${edge.label}',
                      targetLabel: dst.label,
                      accent: colors.success,
                      onTap: () => onJumpNode(dst),
                    ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _RelationJumpChip extends StatelessWidget {
  const _RelationJumpChip({required this.prefix, required this.targetLabel, required this.accent, required this.onTap});

  final String prefix;
  final String targetLabel;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: accent.withValues(alpha: 0.42)),
        ),
        child: Text(
          '$prefix · $targetLabel',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(color: accent, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

class _RoleLegendDot extends StatelessWidget {
  const _RoleLegendDot({required this.role});

  final EduConceptRole role;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = _roleStyle(context, role);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: palette.accent, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          role.label,
          style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, fontSize: 10.5),
        ),
      ],
    );
  }
}

class _ConceptEdgePainter extends CustomPainter {
  const _ConceptEdgePainter({
    required this.spec,
    required this.rects,
    required this.selectedId,
    required this.incomingColor,
    required this.outgoingColor,
    required this.neutralColor,
    required this.dimColor,
    required this.labelBg,
    required this.textColor,
    required this.baseStyle,
  });

  final EduLabConceptMapSpec spec;
  final Map<String, Rect> rects;
  final String? selectedId;
  final Color incomingColor;
  final Color outgoingColor;
  final Color neutralColor;
  final Color dimColor;
  final Color labelBg;
  final Color textColor;
  final TextStyle baseStyle;

  @override
  void paint(Canvas canvas, Size size) {
    // Draw dimmed/neutral edges first, highlighted edges on top for crisp layering.
    final sorted = List<EduConceptEdge>.from(spec.edges)..sort((a, b) => _priority(a).compareTo(_priority(b)));

    for (final edge in sorted) {
      final fromRect = rects[edge.from];
      final toRect = rects[edge.to];
      if (fromRect == null || toRect == null) continue;

      final isIncoming = selectedId != null && edge.to == selectedId;
      final isOutgoing = selectedId != null && edge.from == selectedId;
      final isHighlighted = isIncoming || isOutgoing;
      final color = switch ((selectedId, isIncoming, isOutgoing)) {
        (null, _, _) => neutralColor,
        (_, true, _) => incomingColor,
        (_, _, true) => outgoingColor,
        _ => dimColor,
      };

      final (p0, p1, p2, p3) = _curvePoints(edge, fromRect, toRect, size);

      final stroke = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = isHighlighted ? 2.2 : 1.4
        ..strokeCap = StrokeCap.round;

      final path = Path()
        ..moveTo(p0.dx, p0.dy)
        ..cubicTo(p1.dx, p1.dy, p2.dx, p2.dy, p3.dx, p3.dy);
      canvas.drawPath(path, stroke);

      // Arrowhead aligned with incoming Bezier tangent at t = 1.
      var tangent = p3 - p2;
      if (tangent.distance < 0.5) tangent = p3 - p0;
      if (tangent.distance >= 0.5) {
        final dir = tangent / tangent.distance;
        const headLen = 7.5;
        final base = p3 - dir * headLen;
        final perp = Offset(-dir.dy, dir.dx) * (headLen * 0.44);
        final head = Path()
          ..moveTo(p3.dx, p3.dy)
          ..lineTo(base.dx + perp.dx, base.dy + perp.dy)
          ..lineTo(base.dx - perp.dx, base.dy - perp.dy)
          ..close();
        canvas.drawPath(head, Paint()..color = color);
      }

      if (edge.label.isNotEmpty) {
        final mid = _cubicPoint(p0, p1, p2, p3, 0.5);
        _paintEdgeLabel(
          canvas,
          edge.label,
          mid,
          isHighlighted ? color : textColor,
          dimmed: selectedId != null && !isHighlighted,
          canvasSize: size,
        );
      }
    }
  }

  int _priority(EduConceptEdge edge) {
    if (selectedId == null) return 0;
    if (edge.to == selectedId || edge.from == selectedId) return 2;
    return 1;
  }

  (Offset, Offset, Offset, Offset) _curvePoints(EduConceptEdge edge, Rect fromRect, Rect toRect, Size size) {
    final cA = fromRect.center;
    final cB = toRect.center;
    final dy = cB.dy - cA.dy;

    if (dy.abs() <= 4) {
      // Same-row horizontal connection.
      final leftToRight = cB.dx >= cA.dx;
      final start = Offset(leftToRight ? fromRect.right : fromRect.left, cA.dy);
      final end = Offset(leftToRight ? toRect.left : toRect.right, cB.dy);
      final span = (end.dx - start.dx).abs();
      final arcLift = span > 64 ? -22.0 : -8.0;
      return (
        start,
        Offset(start.dx + (end.dx - start.dx) * 0.33, start.dy + arcLift),
        Offset(start.dx + (end.dx - start.dx) * 0.67, end.dy + arcLift),
        end,
      );
    }

    if (dy > 4) {
      // Downward layered causal flow.
      final startX = cA.dx + ((cB.dx - cA.dx) * 0.14).clamp(-fromRect.width * 0.25, fromRect.width * 0.25);
      final endX = cB.dx + ((cA.dx - cB.dx) * 0.14).clamp(-toRect.width * 0.25, toRect.width * 0.25);
      final start = Offset(startX, fromRect.bottom + 1);
      final end = Offset(endX, toRect.top - 1);
      final midY = (start.dy + end.dy) / 2;
      final midPt = Offset((start.dx + end.dx) / 2, midY);

      var detourX = 0.0;
      for (final entry in rects.entries) {
        if (entry.key == edge.from || entry.key == edge.to) continue;
        if (entry.value.inflate(6).contains(midPt)) {
          final goRight = midPt.dx <= size.width * 0.52;
          detourX = (goRight ? 1 : -1) * math.min(52.0, size.width * 0.18);
          break;
        }
      }

      return (
        start,
        Offset(start.dx + detourX, start.dy + (end.dy - start.dy) * 0.45),
        Offset(end.dx + detourX, end.dy - (end.dy - start.dy) * 0.45),
        end,
      );
    }

    // Upward feedback / back-edge curves gracefully along the nearer outer side.
    final useRightSide = cA.dx >= size.width * 0.5;
    final start = Offset(useRightSide ? fromRect.right + 1 : fromRect.left - 1, cA.dy);
    final end = Offset(useRightSide ? toRect.right + 1 : toRect.left - 1, cB.dy);
    final bend = (useRightSide ? 1 : -1) * 28.0;
    final ctrlX = ((useRightSide ? math.max(start.dx, end.dx) : math.min(start.dx, end.dx)) + bend)
        .clamp(6.0, math.max(6.0, size.width - 6.0))
        .toDouble();
    return (start, Offset(ctrlX, start.dy), Offset(ctrlX, end.dy), end);
  }

  Offset _cubicPoint(Offset p0, Offset p1, Offset p2, Offset p3, double t) {
    final mt = 1 - t;
    final a = mt * mt * mt;
    final b = 3 * mt * mt * t;
    final c = 3 * mt * t * t;
    final d = t * t * t;
    return Offset(a * p0.dx + b * p1.dx + c * p2.dx + d * p3.dx, a * p0.dy + b * p1.dy + c * p2.dy + d * p3.dy);
  }

  void _paintEdgeLabel(
    Canvas canvas,
    String text,
    Offset center,
    Color color, {
    required bool dimmed,
    required Size canvasSize,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: baseStyle.copyWith(
          fontSize: 10,
          color: dimmed ? color.withValues(alpha: 0.45) : color,
          fontWeight: FontWeight.w600,
        ),
      ),
      maxLines: 1,
      ellipsis: '…',
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: math.max(40.0, canvasSize.width * 0.42));

    final padH = 5.0;
    final padV = 1.5;
    final boxW = tp.width + padH * 2;
    final boxH = tp.height + padV * 2;
    final left = (center.dx - boxW / 2).clamp(2.0, math.max(2.0, canvasSize.width - boxW - 2.0)).toDouble();
    final top = (center.dy - boxH / 2).clamp(2.0, math.max(2.0, canvasSize.height - boxH - 2.0)).toDouble();
    final rrect = RRect.fromRectAndRadius(Rect.fromLTWH(left, top, boxW, boxH), const Radius.circular(5));
    canvas.drawRRect(rrect, Paint()..color = labelBg);
    tp.paint(canvas, Offset(left + padH, top + padV));
  }

  @override
  bool shouldRepaint(_ConceptEdgePainter old) =>
      old.spec != spec ||
      old.rects != rects ||
      old.selectedId != selectedId ||
      old.incomingColor != incomingColor ||
      old.outgoingColor != outgoingColor ||
      old.neutralColor != neutralColor;
}

// ── 2. Cloze Recall Lab ─────────────────────────────────────────────────────

/// Active-recall blank-filling memory card with warm masked chips and honest self-marking.
class ClozeRecallLabWidget extends StatefulWidget {
  const ClozeRecallLabWidget({super.key, required this.spec, this.onInteractionReport, this.onSelfMark});

  final EduLabClozeRecallSpec spec;
  final ValueChanged<String>? onInteractionReport;
  final ValueChanged<bool>? onSelfMark;

  @override
  State<ClozeRecallLabWidget> createState() => _ClozeRecallLabWidgetState();
}

class _ClozeRecallLabWidgetState extends State<ClozeRecallLabWidget> {
  final Set<int> _revealed = <int>{};
  bool? _selfMark;

  @override
  void didUpdateWidget(covariant ClozeRecallLabWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spec.prompt != widget.spec.prompt || oldWidget.spec.plainText != widget.spec.plainText) {
      _revealed.clear();
      _selfMark = null;
    }
  }

  bool get _allRevealed => widget.spec.blankCount > 0 && _revealed.length >= widget.spec.blankCount;

  void _toggleBlank(int index) {
    Feel.tick();
    late final bool nowRevealed;
    setState(() {
      if (_revealed.contains(index)) {
        _revealed.remove(index);
        nowRevealed = false;
      } else {
        _revealed.add(index);
        nowRevealed = true;
      }
    });
    widget.onInteractionReport?.call(
      '主动回忆「${widget.spec.prompt}」：${nowRevealed ? '对照' : '遮盖'}第 ${index + 1} 空（已揭晓 ${_revealed.length}/${widget.spec.blankCount}）',
    );
  }

  void _revealAll() {
    Feel.tick();
    setState(() {
      for (final b in widget.spec.blanks) {
        if (b.blankIndex case final idx?) {
          _revealed.add(idx);
        }
      }
    });
    widget.onInteractionReport?.call(
      '主动回忆「${widget.spec.prompt}」：全部对照（${widget.spec.blankCount}/${widget.spec.blankCount}）',
    );
  }

  void _maskAll() {
    Feel.tick();
    setState(() {
      _revealed.clear();
      _selfMark = null;
    });
    widget.onInteractionReport?.call('主动回忆「${widget.spec.prompt}」：全部遮盖重测');
  }

  void _markSelf(bool mastered) {
    Feel.tick();
    setState(() => _selfMark = mastered);
    widget.onSelfMark?.call(mastered);
    widget.onInteractionReport?.call(
      '主动回忆自评「${widget.spec.prompt}」：${mastered ? '记牢了' : '有漏点'}（已对照 ${_revealed.length}/${widget.spec.blankCount} 处）',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = _dshColors(context);
    final isDark = theme.brightness == Brightness.dark;

    return EduBoardInteractiveZone(
      child: _HumanitiesLabFrame(
        icon: AppIcons.readText,
        title: widget.spec.label ?? widget.spec.typeLabel,
        action: _CompactActionPill(
          key: const ValueKey('cloze-toggle-all'),
          icon: _allRevealed ? AppIcons.hideSecret : AppIcons.showSecret,
          label: _allRevealed ? '全部遮盖' : '全部对照',
          active: _allRevealed,
          onTap: _allRevealed ? _maskAll : _revealAll,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.spec.prompt,
              style: theme.textTheme.titleSmall?.copyWith(
                color: scheme.onSurface,
                fontWeight: FontWeight.w700,
                height: 1.32,
              ),
            ),
            if (widget.spec.sourceRef case final source?) ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  Icon(AppIcons.article, size: 12, color: colors.textTertiary),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      source,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            LayoutBuilder(
              builder: (context, constraints) {
                final maxChipWidth = constraints.maxWidth.isFinite && constraints.maxWidth > 48
                    ? constraints.maxWidth - 20
                    : 260.0;
                final proseStyle = theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurface, height: 1.85);

                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
                  decoration: BoxDecoration(
                    color: isDark
                        ? scheme.surfaceContainerLow.withValues(alpha: 0.65)
                        : scheme.surfaceContainerLowest.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
                  ),
                  child: Text.rich(
                    TextSpan(
                      style: proseStyle,
                      children: [
                        for (final seg in widget.spec.segments)
                          if (!seg.isBlank)
                            TextSpan(text: seg.text)
                          else if (seg.blankIndex case final idx?)
                            WidgetSpan(
                              alignment: PlaceholderAlignment.middle,
                              child: _ClozeBlankChip(
                                key: ValueKey('cloze-blank-$idx'),
                                answer: seg.text,
                                hint: seg.hint,
                                revealed: _revealed.contains(idx),
                                maxWidth: maxChipWidth,
                                onTap: () => _toggleBlank(idx),
                              ),
                            ),
                      ],
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '已对照 ${_revealed.length} / ${widget.spec.blankCount} 处 · 诚实自评',
                  style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (_revealed.isNotEmpty && !_allRevealed)
                      _CompactActionPill(
                        key: const ValueKey('cloze-mask-all'),
                        icon: AppIcons.hideSecret,
                        label: '全部遮盖',
                        active: false,
                        onTap: _maskAll,
                      ),
                    _SelfMarkPill(
                      key: const ValueKey('cloze-self-mark-mastered'),
                      label: '记牢了',
                      icon: AppIcons.success,
                      selected: _selfMark == true,
                      containerColor: colors.successContainer,
                      onContainerColor: colors.onSuccessContainer,
                      accentColor: colors.success,
                      onTap: () => _markSelf(true),
                    ),
                    _SelfMarkPill(
                      key: const ValueKey('cloze-self-mark-gaps'),
                      label: '有漏点',
                      icon: AppIcons.warning,
                      selected: _selfMark == false,
                      containerColor: colors.warningContainer,
                      onContainerColor: colors.onWarningContainer,
                      accentColor: colors.warning,
                      onTap: () => _markSelf(false),
                    ),
                  ],
                ),
              ],
            ),
            if (_selfMark case final mark?) ...[
              const SizedBox(height: 6),
              Text(
                mark ? '已记录自评：记牢了（建议隔日再点「全部遮盖」复测巩固）' : '已记录自评：有漏点（点「全部遮盖」趁热再来一轮回忆）',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: mark ? colors.success : colors.warning,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ClozeBlankChip extends StatelessWidget {
  const _ClozeBlankChip({
    super.key,
    required this.answer,
    this.hint,
    required this.revealed,
    required this.maxWidth,
    required this.onTap,
  });

  final String answer;
  final String? hint;
  final bool revealed;
  final double maxWidth;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = _dshColors(context);
    final isDark = theme.brightness == Brightness.dark;

    final maskedBg = isDark ? colors.warningContainer.withValues(alpha: 0.72) : colors.warningContainer;
    final maskedBorder = colors.warning.withValues(alpha: isDark ? 0.75 : 0.58);
    final revealedBg = isDark ? colors.successContainer.withValues(alpha: 0.65) : colors.successContainer;
    final revealedBorder = colors.success.withValues(alpha: 0.55);

    final maskedLabel = hint == null ? '[ 点我回忆 ]' : '[ 点我回忆 · $hint ]';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
      child: Semantics(
        button: true,
        label: revealed ? '已揭晓：$answer，再次点击可遮盖' : '空白待回忆，点击对照答案',
        child: Material(
          color: revealed ? revealedBg : maskedBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(7),
            side: BorderSide(color: revealed ? revealedBorder : maskedBorder),
          ),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(7),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                child: Text(
                  revealed ? answer : maskedLabel,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: revealed ? colors.onSuccessContainer : colors.onWarningContainer,
                    fontWeight: FontWeight.w700,
                    height: 1.35,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SelfMarkPill extends StatelessWidget {
  const _SelfMarkPill({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.containerColor,
    required this.onContainerColor,
    required this.accentColor,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final Color containerColor;
  final Color onContainerColor;
  final Color accentColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: selected ? containerColor : scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(9),
        side: BorderSide(color: selected ? accentColor : scheme.outlineVariant, width: selected ? 1.4 : 1.0),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: selected ? onContainerColor : scheme.onSurfaceVariant),
              const SizedBox(width: 4),
              Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: selected ? onContainerColor : scheme.onSurfaceVariant,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── 3. Predict-Observe-Explain ("先猜后看") Gate Card ────────────────────────

/// Owned by the page while a card is culled from the viewport.
final class EduPredictResponse {
  int? _pickedIndex;
  bool _skipped = false;

  bool get revealed => _pickedIndex != null || _skipped;
}

/// Wraps any step or interactive lab with a 5-second "先猜后看" intuition check
/// before revealing [child] and [EduPredictChallenge.revealExplanation].
class EduPredictGateCard extends StatefulWidget {
  const EduPredictGateCard({
    super.key,
    required this.challenge,
    this.response,
    this.onPicked,
    this.onRevealedChanged,
    required this.child,
  });

  final EduPredictChallenge challenge;
  final EduPredictResponse? response;
  final ValueChanged<int>? onPicked;
  final ValueChanged<bool>? onRevealedChanged;
  final Widget child;

  @override
  State<EduPredictGateCard> createState() => _EduPredictGateCardState();
}

class _EduPredictGateCardState extends State<EduPredictGateCard> {
  late EduPredictResponse _local = EduPredictResponse();
  EduPredictResponse get _response => widget.response ?? _local;
  int? get _pickedIndex => _response._pickedIndex;
  bool get _skipped => _response._skipped;
  bool get _revealed => _response.revealed;

  @override
  void didUpdateWidget(covariant EduPredictGateCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.challenge != widget.challenge) _local = EduPredictResponse();
  }

  void _respond({int? pickedIndex, bool skipped = false}) {
    if (_revealed && (pickedIndex != null || skipped)) return;
    Feel.tick();
    setState(() {
      _response._pickedIndex = pickedIndex;
      _response._skipped = skipped;
    });
    widget.onRevealedChanged?.call(_revealed);
    if (pickedIndex != null) widget.onPicked?.call(pickedIndex);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = _dshColors(context);
    final isDark = theme.brightness == Brightness.dark;
    final challenge = widget.challenge;

    final matched = _pickedIndex != null && challenge.isCorrect(_pickedIndex!);

    return EduBoardInteractiveZone(
      componentId: 'prediction',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(10, 9, 10, 10),
            decoration: BoxDecoration(
              color: isDark
                  ? scheme.surfaceContainerHigh.withValues(alpha: 0.56)
                  : scheme.surfaceContainerLow.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _revealed
                    ? (challenge.hasCorrectAnswer && _pickedIndex != null
                          ? (matched ? colors.success : colors.warning).withValues(alpha: 0.55)
                          : scheme.primary.withValues(alpha: 0.45))
                    : scheme.primary.withValues(alpha: 0.42),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: scheme.primary.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(AppIcons.tip, size: 12, color: scheme.primary),
                          const SizedBox(width: 4),
                          Text(
                            '先猜一猜',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    if (_revealed)
                      Expanded(
                        child: _PredictOutcomeLabel(pickedIndex: _pickedIndex, skipped: _skipped, challenge: challenge),
                      )
                    else
                      const Spacer(),
                    if (!_revealed)
                      TextButton(
                        key: const ValueKey('predict-skip'),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          minimumSize: const Size(0, 26),
                        ),
                        onPressed: () => _respond(skipped: true),
                        child: const Text('跳过直看'),
                      )
                    else
                      TextButton(
                        key: const ValueKey('predict-reset'),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          minimumSize: const Size(0, 26),
                        ),
                        onPressed: _respond,
                        child: const Text('重猜'),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  challenge.question,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurface,
                    fontWeight: FontWeight.w600,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < challenge.options.length; i++) ...[
                      if (i > 0) const SizedBox(height: 6),
                      _PredictOptionTile(
                        key: ValueKey('predict-option-$i'),
                        index: i,
                        label: challenge.options[i],
                        picked: _pickedIndex == i,
                        revealed: _revealed,
                        isCorrectOption: challenge.correctIndex == i,
                        hasCorrectAnswer: challenge.hasCorrectAnswer,
                        onTap: _revealed ? null : () => _respond(pickedIndex: i),
                      ),
                    ],
                  ],
                ),
                if (_revealed && challenge.revealExplanation.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    key: const ValueKey('predict-explanation'),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: _pickedIndex != null && challenge.hasCorrectAnswer
                          ? (matched ? colors.successContainer : colors.warningContainer).withValues(
                              alpha: isDark ? 0.45 : 0.72,
                            )
                          : colors.infoContainer.withValues(alpha: isDark ? 0.42 : 0.7),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Text(
                      challenge.revealExplanation,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: _pickedIndex != null && challenge.hasCorrectAnswer
                            ? (matched ? colors.onSuccessContainer : colors.onWarningContainer)
                            : colors.onInfoContainer,
                        height: 1.45,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 8),
          if (_revealed)
            widget.child
          else
            Container(
              key: const ValueKey('predict-masked-placeholder'),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow.withValues(alpha: isDark ? 0.42 : 0.65),
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(AppIcons.lock, size: 15, color: colors.textTertiary),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      '先做 5 秒直觉预判，或点「跳过直看」揭晓下方解析与实验',
                      style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _PredictOutcomeLabel extends StatelessWidget {
  const _PredictOutcomeLabel({required this.pickedIndex, required this.skipped, required this.challenge});

  final int? pickedIndex;
  final bool skipped;
  final EduPredictChallenge challenge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = _dshColors(context);
    final (String text, Color color) = switch ((pickedIndex, skipped, challenge.hasCorrectAnswer)) {
      (null, true, _) => ('已跳过预判', colors.textTertiary),
      (final int idx, _, true) when challenge.isCorrect(idx) => ('直觉命中！对照下方验证', colors.success),
      (final int _, _, true) => ('反直觉发现，看看下方为什么', colors.warning),
      (final int _, _, false) => ('已记下你的预判，对照下方思考', colors.info),
      _ => ('', colors.textTertiary),
    };
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.labelSmall?.copyWith(color: color, fontWeight: FontWeight.w700),
    );
  }
}

class _PredictOptionTile extends StatelessWidget {
  const _PredictOptionTile({
    super.key,
    required this.index,
    required this.label,
    required this.picked,
    required this.revealed,
    required this.isCorrectOption,
    required this.hasCorrectAnswer,
    required this.onTap,
  });

  final int index;
  final String label;
  final bool picked;
  final bool revealed;
  final bool isCorrectOption;
  final bool hasCorrectAnswer;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = _dshColors(context);
    final letter = String.fromCharCode(0x41 + index);

    Color bg = scheme.surface.withValues(alpha: theme.brightness == Brightness.dark ? 0.55 : 0.92);
    Color border = scheme.outlineVariant.withValues(alpha: 0.78);
    Color fg = scheme.onSurface;
    IconData? trailingIcon;
    Color? trailingColor;

    if (revealed) {
      if (hasCorrectAnswer && isCorrectOption) {
        bg = colors.successContainer.withValues(alpha: theme.brightness == Brightness.dark ? 0.62 : 0.88);
        border = colors.success;
        fg = colors.onSuccessContainer;
        trailingIcon = AppIcons.success;
        trailingColor = colors.success;
      } else if (picked && hasCorrectAnswer && !isCorrectOption) {
        bg = colors.warningContainer.withValues(alpha: theme.brightness == Brightness.dark ? 0.55 : 0.82);
        border = colors.warning;
        fg = colors.onWarningContainer;
        trailingIcon = AppIcons.info;
        trailingColor = colors.warning;
      } else if (picked && !hasCorrectAnswer) {
        bg = colors.infoContainer.withValues(alpha: theme.brightness == Brightness.dark ? 0.55 : 0.85);
        border = colors.info;
        fg = colors.onInfoContainer;
        trailingIcon = AppIcons.selected;
        trailingColor = colors.info;
      }
    }

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(9),
        side: BorderSide(color: border, width: (picked || (revealed && isCorrectOption)) ? 1.4 : 1.0),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              Container(
                width: 20,
                height: 20,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.75),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  letter,
                  style: theme.textTheme.labelSmall?.copyWith(color: fg, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: fg,
                    fontWeight: picked ? FontWeight.w700 : FontWeight.w500,
                    height: 1.35,
                  ),
                ),
              ),
              if (trailingIcon != null) ...[
                const SizedBox(width: 6),
                Icon(trailingIcon, size: 15, color: trailingColor),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ── Shared chrome & color helpers ───────────────────────────────────────────

class _HumanitiesLabFrame extends StatelessWidget {
  const _HumanitiesLabFrame({
    required this.icon,
    required this.title,
    required this.child,
    this.badge,
    this.action,
    this.onReset,
  });

  final IconData icon;
  final String title;
  final Widget child;
  final String? badge;
  final Widget? action;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      decoration: BoxDecoration(
        color: scheme.surface.withValues(alpha: isDark ? 0.62 : 0.78),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: isDark ? 0.58 : 0.78)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: scheme.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
              if (badge case final b?) ...[
                const SizedBox(width: 4),
                Text(
                  b,
                  style: theme.textTheme.labelSmall?.copyWith(color: _dshColors(context).textTertiary, fontSize: 10.5),
                ),
              ],
              if (action case final extra?) ...[const SizedBox(width: 6), extra],
              if (onReset != null)
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    minimumSize: const Size(0, 26),
                  ),
                  onPressed: onReset,
                  child: const Text('复位'),
                ),
            ],
          ),
          const SizedBox(height: 7),
          child,
        ],
      ),
    );
  }
}

class _CompactActionPill extends StatelessWidget {
  const _CompactActionPill({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: active ? scheme.primary.withValues(alpha: 0.16) : scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: active ? scheme.primary.withValues(alpha: 0.55) : scheme.outlineVariant),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: active ? scheme.primary : scheme.onSurfaceVariant),
            const SizedBox(width: 3),
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: active ? scheme.primary : scheme.onSurfaceVariant,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

({Color container, Color onContainer, Color accent}) _roleStyle(BuildContext context, EduConceptRole role) {
  final scheme = Theme.of(context).colorScheme;
  final colors = _dshColors(context);
  return switch (role) {
    EduConceptRole.core => (
      container: scheme.primaryContainer,
      onContainer: scheme.onPrimaryContainer,
      accent: scheme.primary,
    ),
    EduConceptRole.cause => (
      container: colors.warningContainer,
      onContainer: colors.onWarningContainer,
      accent: colors.warning,
    ),
    EduConceptRole.effect => (
      container: colors.successContainer,
      onContainer: colors.onSuccessContainer,
      accent: colors.success,
    ),
    EduConceptRole.contrast => (
      container: colors.dangerContainer,
      onContainer: colors.onDangerContainer,
      accent: colors.danger,
    ),
    EduConceptRole.evidence => (
      container: colors.infoContainer,
      onContainer: colors.onInfoContainer,
      accent: colors.info,
    ),
  };
}

DshColors _dshColors(BuildContext context) {
  final theme = Theme.of(context);
  return theme.extension<DshColors>() ?? (theme.brightness == Brightness.dark ? DshColors.dark : DshColors.light);
}
