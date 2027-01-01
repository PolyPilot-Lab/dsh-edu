// Inline chat whiteboard tile for a ```dsh-board fence inside MarkdownBody.
// Shares the tactile chalkboard/whiteboard hero-tile aesthetic with [EduBoardHeroTile],
// and opens directly in the 70/30 tablet split whiteboard on wide EDU screens
// (falling back to standalone [EduBoardPage.route] on narrow phones or isolated hosts).

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../board/edu_board_cue.dart';
import '../../board/edu_board_model.dart';
import '../../board/edu_board_stream.dart';
import '../../edu/edu_workspace_bridge.dart' show eduBoardArchiveProvider, eduSprintControllerProvider;
import '../../feel/feel.dart';
import '../../speech/call/chat_call.dart';
import '../../state/edu_board_split_state.dart';
import '../../state/edu_edition.dart';
import '../../state/study_ledger_state.dart';
import '../chat/dsh_ui/dsh_ui_scope.dart';
import '../chat/render/code_block.dart';
import '../common/pressable.dart';
import '../shell/adaptive/adaptive_layout.dart' show WindowClass;
import '../shell/adaptive/adaptive_scaffold.dart' show AdaptiveChrome;
import '../theme/app_icons.dart';
import 'edu_board_hero_tile.dart';
import 'edu_board_page.dart';
import 'edu_closed_book_gate.dart';

class EduBoardBlock extends ConsumerStatefulWidget {
  const EduBoardBlock({
    super.key,
    required this.source,
    this.streaming = false,
    this.closed = true,
  });

  final String source;
  final bool streaming;
  final bool closed;

  @override
  ConsumerState<EduBoardBlock> createState() => _EduBoardBlockState();
}

class _EduBoardBlockState extends ConsumerState<EduBoardBlock> with SingleTickerProviderStateMixin {
  late final AnimationController _reveal = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 850),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (disableAnimations) {
      _reveal.value = 1.0;
      _started = true;
    } else if (!_started) {
      _started = true;
      _reveal.forward();
    }
  }

  @override
  void didUpdateWidget(covariant EduBoardBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source && widget.closed) {
      final disableAnimations = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      if (disableAnimations) {
        _reveal.value = 1.0;
      } else {
        _reveal.forward(from: 0.0);
      }
    }
  }

  @override
  void dispose() {
    _reveal.dispose();
    super.dispose();
  }

  static void _recordAssistReveal(
    ProviderContainer? container,
    EduBoardDoc doc,
    EduBoardStep step, {
    String? sessionId,
  }) {
    if (container == null || EduBoardExpandPolicyController.isTutorialBoardId(doc.id)) return;
    unawaited(
      recordLocalAssist(
        container,
        key: doc.effectiveLedgerKey,
        sessionId: sessionId,
        boardId: doc.id,
        note: '白板展开提示/结论：${step.title}',
      ).catchError((Object _) => const StudyLedgerWriteResult(ok: false)),
    );
  }

  static void _recordClosedBookOutcome(
    ProviderContainer? container,
    EduBoardDoc doc,
    EduClosedBookResult result, {
    String? sessionId,
  }) {
    if (container == null || result.outcome == EduGateOutcome.skipped) return;
    final origKey = result.originalKey.trim().isNotEmpty ? result.originalKey.trim() : doc.effectiveLedgerKey;
    final variantKey = result.variantKey.trim().isNotEmpty ? result.variantKey.trim() : '${origKey}_retest';

    Future<StudyLedgerWriteResult> persist() async => switch (result.outcome) {
      EduGateOutcome.independentPass => recordLocalIndependentPass(
        container,
        key: variantKey,
        variantOf: variantKey == origKey ? null : origKey,
        sessionId: sessionId,
        boardId: doc.id,
        note: '白板闭卷复测独立通过',
      ),
      EduGateOutcome.selfChecked => recordLocalSelfCheck(
        container,
        key: origKey,
        ok: true,
        sessionId: sessionId,
        boardId: doc.id,
        note: '白板闭卷自核要点齐全',
      ),
      EduGateOutcome.needsReview => () async {
        // Taint variantKey first so reopening the same variant cannot bypass guardrails.
        await recordLocalAssist(
          container,
          key: variantKey,
          sessionId: sessionId,
          boardId: doc.id,
          mistake: result.mistakeReason,
          note: '白板闭卷复测待复习（已试错）',
        );
        return recordLocalNeedsReview(
          container,
          key: origKey,
          sessionId: sessionId,
          boardId: doc.id,
          mistake: result.mistakeReason,
          note: '白板闭卷复测待复习',
        );
      }(),
      EduGateOutcome.peekedHint => () async {
        final origRes = await recordLocalAssist(
          container,
          key: origKey,
          sessionId: sessionId,
          boardId: doc.id,
          note: '白板闭卷复测偷看提示',
        );
        if (variantKey != origKey) {
          await recordLocalAssist(
            container,
            key: variantKey,
            sessionId: sessionId,
            boardId: doc.id,
            note: '白板闭卷复测偷看提示',
          );
        }
        return origRes;
      }(),
      EduGateOutcome.skipped => Future.value(const StudyLedgerWriteResult(ok: false)),
    };

    unawaited(
      persist()
          .then<void>((res) {
            try {
              bumpStudyLedger(container);
              final sprint = container.read(eduSprintControllerProvider);
              final currentQuestion = sprint?.currentQuestion;
              if (currentQuestion != null) {
                final sprintCtrl = container.read(eduSprintControllerProvider.notifier);
                switch (result.outcome) {
                  case EduGateOutcome.independentPass:
                    if (res.ok) {
                      sprintCtrl.markPassed(currentQuestion.id);
                    } else if (res.blocked == 'assisted_attempt') {
                      sprintCtrl.markAssisted(currentQuestion.id);
                    }
                  case EduGateOutcome.needsReview || EduGateOutcome.peekedHint:
                    if (res.ok) {
                      sprintCtrl.markAssisted(currentQuestion.id);
                    }
                  case EduGateOutcome.selfChecked || EduGateOutcome.skipped:
                    break;
                }
              }
            } on Object {
              // Container may already be disposed during teardown.
            }
          })
          .catchError((Object _) {}),
    );
  }

  void _openBoard(
    BuildContext context,
    EduBoardDoc doc,
    DshUiScope? scope, {
    required bool autoStartLecture,
    bool isStreaming = false,
    String? pendingStepTitle,
  }) {
    Feel.tick();
    ProviderContainer? container;
    try {
      container = ProviderScope.containerOf(context, listen: false);
    } on Object {
      container = null;
    }

    container?.read(eduBoardExpandPolicyProvider.notifier).recordManualExpand(doc.id);

    final shellWindow = AdaptiveChrome.maybeOf(context)?.layout.window ?? MediaQuery.sizeOf(context);
    final edu = container?.read(eduEditionProvider) ?? false;
    final hostScope = EduBoardSplitHostScope.maybeOf(context);
    final hostCanSplit = hostScope?.canSplit ?? false;
    final canSplit =
        container != null &&
        edu &&
        hostCanSplit &&
        WindowClass.ofSize(shellWindow) == WindowClass.expanded;

    if (canSplit) {
      container.read(eduBoardSplitOpenProvider.notifier).openWith(
            // Keep split bound to the live streaming session doc while still streaming.
            doc: isStreaming ? null : doc,
            autoStartLecture: autoStartLecture,
            sessionId: scope?.sessionId,
          );
      return;
    }

    final archive = container?.read(eduBoardArchiveProvider);
    Navigator.of(context).push(
      EduBoardPage.route(
        doc: doc,
        sessionId: scope?.sessionId,
        onQuote: scope?.onQuote,
        onAssistReveal: (step) => _recordAssistReveal(container, doc, step, sessionId: scope?.sessionId),
        onSubmitInkVision: hostScope?.onSubmitInkVision,
        onClosedBookResult: (res) => _recordClosedBookOutcome(container, doc, res, sessionId: scope?.sessionId),
        archive: archive,
        rawBoardJson: widget.source,
        isStreaming: isStreaming,
        pendingStepTitle: pendingStepTitle,
        callConversationFactory: container == null || scope == null
            ? null
            : () => ChatCallConversation(container!, () async => scope.sessionId),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final activeSurface = ref.watch(eduBoardActiveSurfaceProvider);
    final palette = EduBoardTilePalette.forContext(context, activeSurface);
    final scope = DshUiScope.maybeOf(context);
    final fallbackId = scope == null ? null : '${scope.sessionId}_${scope.messageId}';

    if (!widget.closed && widget.streaming) {
      final streamSnap = parseStreamingEduBoard(widget.source, fallbackId: fallbackId);
      if (streamSnap == null || streamSnap.completedStepCount == 0) {
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            color: palette.boardBg,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: palette.frameBorder),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
                child: Row(
                  children: [
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: palette.accentSoft,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Icon(AppIcons.edit, size: 16, color: palette.accent),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '老师正在准备互动白板板书与可动图示…',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: palette.inkSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              EduBoardDeskTrayRail(palette: palette, compact: true),
            ],
          ),
        );
      }

      final liveDoc = streamSnap.doc;
      final firstStep = liveDoc.steps.first;
      final previewLine = _previewSnippet(firstStep);
      final pendingTitle = streamSnap.pendingStepTitle?.trim();
      final statusLine = (pendingTitle != null && pendingTitle.isNotEmpty)
          ? '老师正在边写边讲 · 已就绪 ${streamSnap.completedStepCount} 步 · 正在写「$pendingTitle」'
          : '老师正在边写边讲 · 已就绪 ${streamSnap.completedStepCount} 步';

      return Pressable(
        child: Container(
          key: ValueKey('edu-board-streaming-${liveDoc.id}'),
          margin: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: palette.boardBg,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: palette.accent.withValues(alpha: 0.45), width: 1.15),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: () => _openBoard(
                context,
                liveDoc,
                scope,
                autoStartLecture: false,
                isStreaming: !streamSnap.isComplete,
                pendingStepTitle: streamSnap.pendingStepTitle,
              ),
              borderRadius: BorderRadius.circular(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 13, 14, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: palette.accentSoft,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: palette.accent.withValues(alpha: 0.3)),
                              ),
                              child: Icon(AppIcons.edit, size: 16, color: palette.accent),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    liveDoc.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      color: palette.inkPrimary,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    statusLine,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: palette.accent,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (previewLine.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(
                            previewLine,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: palette.inkSecondary,
                              height: 1.4,
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerRight,
                          child: FilledButton.icon(
                            key: const ValueKey('edu-board-streaming-open'),
                            onPressed: () => _openBoard(
                              context,
                              liveDoc,
                              scope,
                              autoStartLecture: false,
                              isStreaming: !streamSnap.isComplete,
                              pendingStepTitle: streamSnap.pendingStepTitle,
                            ),
                            style: FilledButton.styleFrom(
                              backgroundColor: palette.accent,
                              foregroundColor: palette.onAccent,
                              minimumSize: const Size(0, 34),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                              shape: const StadiumBorder(),
                              textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            icon: const Icon(AppIcons.fullscreen, size: 14),
                            label: const Text('立即进入白板'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  EduBoardDeskTrayRail(palette: palette, compact: true),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final doc = parseEduBoard(widget.source, fallbackId: fallbackId) ??
        parseStreamingEduBoard(widget.source, fallbackId: fallbackId)?.doc;
    if (doc == null) {
      return CodeBlock(code: widget.source, language: 'dsh-board', replyActions: true);
    }

    final labLabels = <String>{
      for (final s in doc.steps)
        if (s.lab case final lab?) lab.typeLabel,
      if (doc.steps.any((s) => s.uiJson != null)) '交互公式/图表',
    };
    final firstStep = doc.steps.first;
    final previewLine = _previewSnippet(firstStep);
    final formulaLine = _cleanFormula(firstStep.formula);

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth.isFinite && constraints.maxWidth < 300;
        return Pressable(
          child: Container(
            key: ValueKey('edu-board-card-${doc.id}'),
            margin: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              color: palette.boardBg,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: palette.frameBorder, width: 1.15),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: palette.isDark ? 0.22 : 0.06),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: () => _openBoard(context, doc, scope, autoStartLecture: false),
                borderRadius: BorderRadius.circular(22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        compact ? 12 : 16,
                        compact ? 12 : 14,
                        compact ? 12 : 16,
                        compact ? 10 : 12,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                width: compact ? 30 : 36,
                                height: compact ? 30 : 36,
                                decoration: BoxDecoration(
                                  color: palette.accentSoft,
                                  borderRadius: BorderRadius.circular(11),
                                  border: Border.all(color: palette.accent.withValues(alpha: 0.28)),
                                ),
                                child: Icon(AppIcons.edit, size: compact ? 16 : 18, color: palette.accent),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      doc.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleSmall?.copyWith(
                                        color: palette.inkPrimary,
                                        fontWeight: FontWeight.w700,
                                        height: 1.25,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      '${doc.subject == null ? '' : '${doc.subject} · '}${doc.columns.length} 栏 · ${doc.steps.length} 步'
                                      '${doc.revealStepByStep ? ' · 逐步揭示' : ''}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelSmall?.copyWith(color: palette.inkMuted),
                                    ),
                                  ],
                                ),
                              ),
                              if (!compact) ...[
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: palette.pillBg,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(color: palette.pillBorder),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 6,
                                        height: 6,
                                        decoration: BoxDecoration(color: palette.redCue, shape: BoxShape.circle),
                                      ),
                                      const SizedBox(width: 5),
                                      Text(
                                        '互动板书',
                                        style: theme.textTheme.labelSmall?.copyWith(
                                          color: palette.inkSecondary,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                          if (labLabels.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final label in labLabels)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: palette.pillBg,
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(color: palette.pillBorder),
                                    ),
                                    child: Text(
                                      label,
                                      style: theme.textTheme.labelSmall?.copyWith(
                                        color: palette.inkSecondary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 10),
                          // Mini chalkboard / whiteboard surface preview well.
                          AnimatedBuilder(
                            animation: _reveal,
                            builder: (context, child) => Container(
                              decoration: BoxDecoration(
                                color: palette.stageBg,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: palette.frameBorder.withValues(alpha: 0.85)),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: CustomPaint(
                                painter: EduBoardMiniPreviewPainter(
                                  palette: palette,
                                  reveal: Curves.easeOutCubic.transform(_reveal.value),
                                ),
                                child: child,
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (formulaLine != null) ...[
                                    Text(
                                      formulaLine,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleSmall?.copyWith(
                                        color: palette.inkPrimary,
                                        fontWeight: FontWeight.w700,
                                        fontFeatures: const [FontFeature.tabularFigures()],
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                  ],
                                  Text(
                                    previewLine,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: palette.inkSecondary,
                                      height: 1.4,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Align(
                            alignment: compact ? Alignment.center : Alignment.centerRight,
                            child: FilledButton.icon(
                              key: const ValueKey('edu-board-open'),
                              onPressed: () => _openBoard(context, doc, scope, autoStartLecture: true),
                              style: FilledButton.styleFrom(
                                backgroundColor: palette.accent,
                                foregroundColor: palette.onAccent,
                                minimumSize: Size(compact ? double.infinity : 0, 38),
                                padding: EdgeInsets.symmetric(
                                  horizontal: compact ? 12 : 16,
                                  vertical: 8,
                                ),
                                shape: const StadiumBorder(),
                                textStyle: theme.textTheme.labelLarge?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  fontSize: compact ? 12.5 : 13.5,
                                ),
                              ),
                              icon: const Icon(AppIcons.play, size: 15),
                              label: Text(
                                '展开白板 · 开始讲解',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    EduBoardDeskTrayRail(palette: palette, compact: true),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

String _previewSnippet(EduBoardStep step) {
  final raw = step.title + (step.body.isNotEmpty ? '：${step.body}' : '');
  return raw
      .replaceAll(r'$$', '')
      .replaceAll(r'$', '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

String? _cleanFormula(String? formula) {
  if (formula == null) return null;
  final cleaned = formula
      .replaceAll(r'\quad', '  ')
      .replaceAll(r'\,', ' ')
      .replaceAll(r'\left.', '')
      .replaceAll(r'\right', '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return cleaned.isEmpty ? null : cleaned;
}

/// Compact pill rendered in chat for ```dsh-board-cue fences so teacher
/// whiteboard annotations never appear as raw JSON code blocks.
class EduBoardCueChip extends StatelessWidget {
  const EduBoardCueChip({
    super.key,
    required this.source,
    this.streaming = false,
    this.closed = true,
  });

  final String source;
  final bool streaming;
  final bool closed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (!closed && streaming) {
      return _pill(theme, scheme, '正在同步白板动态批注…');
    }
    var cues = const <EduBoardCue>[];
    final trimmed = source.trim();
    if (trimmed.isNotEmpty) {
      try {
        cues = EduBoardCue.parseList(jsonDecode(trimmed));
      } on FormatException {
        cues = const [];
      }
    }
    if (cues.isEmpty) {
      return _pill(theme, scheme, '已同步白板视角');
    }
    final parts = <String>[
      for (final c in cues.take(3))
        '${_cueKindLabel(c.kind)}${c.note == null ? '' : '「${c.note}」'}',
    ];
    final suffix = cues.length > 3 ? ' 等${cues.length}处' : '';
    return _pill(theme, scheme, '白板批注 · ${parts.join(' · ')}$suffix');
  }

  Widget _pill(ThemeData theme, ColorScheme scheme, String label) => Container(
    key: const ValueKey('edu-board-cue-chip'),
    margin: const EdgeInsets.symmetric(vertical: 4),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: scheme.primaryContainer.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: scheme.primary.withValues(alpha: 0.25)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(AppIcons.featured, size: 14, color: scheme.primary),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onPrimaryContainer,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );

  static String _cueKindLabel(EduCueKind kind) => switch (kind) {
    EduCueKind.focus => '聚焦',
    EduCueKind.circle => '圈出',
    EduCueKind.underline => '划线',
    EduCueKind.arrow => '指点',
    EduCueKind.laser => '激光',
    EduCueKind.spotlight => '聚光',
    EduCueKind.cross => '划除',
    EduCueKind.link => '连线',
    EduCueKind.clear => '清空批注',
  };
}
