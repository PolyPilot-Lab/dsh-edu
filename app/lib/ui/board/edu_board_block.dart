// Inline chat whiteboard tile for a ```dsh-board fence inside MarkdownBody.
// Shares the tactile chalkboard/whiteboard hero-tile aesthetic with [EduBoardHeroTile],
// and opens directly in the 70/30 tablet split whiteboard on wide EDU screens
// (falling back to standalone [EduBoardPage.route] on narrow phones or isolated hosts).

import 'dart:async' show unawaited;
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart' show AssistantChatItem;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../board/edu_board_choreography.dart';
import '../../board/edu_board_cue.dart';
import '../../board/edu_board_fences.dart' show extractEduBoardFences;
import '../../board/edu_board_model.dart';
import '../../board/edu_board_patch.dart';
import '../../board/edu_board_stream.dart';
import '../../edu/edu_onboarding_profile.dart' show EduFirstDayMilestone;
import '../../edu/edu_workspace_bridge.dart' show eduBoardArchiveProvider;
import '../../feel/feel.dart';
import '../../speech/call/chat_call.dart';
import '../../state/chat_state.dart' show chatProvider;
import '../../state/edu_board_split_state.dart';
import '../../state/edu_edition.dart';
import '../../state/edu_host_scope.dart' show eduHostScopeProvider;
import '../../state/edu_onboarding_state.dart' show eduOnboardingProvider;
import '../../state/sessions_state.dart' show currentSessionProvider;
import '../chat/dsh_ui/dsh_ui_scope.dart';
import '../chat/render/code_block.dart';
import '../chat/render/math_syntax.dart' show normalizeMath;
import '../common/focus_hygiene.dart';
import '../common/pressable.dart';
import '../onboarding/edu_onboarding_launch.dart' show eduShouldTrackOnboardingMilestones;
import '../shell/adaptive/adaptive_layout.dart' show WindowClass;
import '../shell/adaptive/adaptive_scaffold.dart' show AdaptiveChrome;
import '../theme/app_icons.dart';
import 'edu_board_hero_tile.dart';
import 'edu_board_page.dart';
import 'edu_board_study.dart';

// The page outlives its chat tile. A final document ID can arrive after
// the steps, and follow-up `dsh-board-patch` fences can stream in later
// assistant rows, so fold both onto the opened board seamlessly.
Widget _followPhoneBoard(
  ProviderContainer container,
  DshUiScope scope,
  EduBoardDoc fallbackDoc,
  String raw,
  int fenceIndex,
  bool baseClosed,
  EduBoardPage Function(
    EduBoardDoc doc, {
    required bool isStreaming,
    String? pendingStepTitle,
    String? rawBoardJson,
    required bool followUpRunning,
  }) page,
) {
  final sessionId = scope.sessionId;
  final rowKey = scope.rowKey ?? scope.messageId;
  final fallbackId = '${sessionId}_$rowKey';
  final source = scope.liveBoardSource;
  final host = source?.host ?? container.read(eduHostScopeProvider);
  final payload = raw.trim();
  final rowProvider = chatProvider(sessionId).select(
    (state) => state.items.reversed.whereType<AssistantChatItem>().where((row) => row.key == rowKey).firstOrNull,
  );
  final initialText = source?.text ?? container.read(rowProvider)?.text;
  var followBase = !baseClosed && payload.isNotEmpty && initialText != null;
  EduBoardStreamSnapshot? initial;
  if (followBase) {
    final fences = extractEduBoardFences(initialText);
    if (fenceIndex < fences.length &&
        fences[fenceIndex].payload.trim().startsWith(payload) &&
        fences.where((f) => f.payload.trim().startsWith(payload)).length == 1) {
      initial = parseStreamingEduBoard(initialText, fallbackId: fallbackId, fenceIndex: fenceIndex);
    }
    if (initial == null) followBase = false;
  }

  // Repeated prefixes do not identify the originating fence. Keep the
  // preview open, but never write a different fence into its archive.
  if (!baseClosed && initial == null) {
    return page(fallbackDoc, isStreaming: true, rawBoardJson: raw, followUpRunning: false);
  }
  var currentBase = initial;
  var followingBase = followBase;
  return Consumer(
    builder: (_, ref, _) {
      if (ref.watch(eduHostScopeProvider) != host || ref.watch(currentSessionProvider) != sessionId) {
        followingBase = false;
        final doc = currentBase?.doc ?? fallbackDoc;
        return page(
          doc,
          isStreaming: currentBase != null && !currentBase!.isComplete,
          pendingStepTitle: null,
          rawBoardJson: currentBase?.fence?.payload ?? raw,
          followUpRunning: false,
        );
      }
      final running = ref.watch(chatProvider(sessionId).select((s) => s.running));
      final items = ref.watch(
        chatProvider(sessionId).select((s) {
          final assistant = [for (final item in s.items) if (item is AssistantChatItem) item];
          return assistant;
        }),
      );
      var boardIdx = -1;
      for (var i = items.length - 1; i >= 0; i--) {
        if (items[i].key == rowKey) {
          boardIdx = i;
          break;
        }
      }
      if (followingBase && boardIdx >= 0) {
        final row = items[boardIdx];
        final next = parseStreamingEduBoard(
          row.text,
          fenceIndex: fenceIndex,
          fallbackId: '${sessionId}_${row.key}',
          legacyFallbackId: row.rowKey == null || row.streaming ? null : '${sessionId}_${row.id}',
        );
        if (next != null && (next.fence?.payload.startsWith(payload) ?? false)) {
          currentBase = next;
          followingBase = !next.isComplete;
        }
      }
      var effectiveDoc = currentBase?.doc ?? fallbackDoc;
      var streaming = currentBase != null && !currentBase!.isComplete;
      var pendingTitle = streaming ? currentBase!.pendingStepTitle : null;

      if (boardIdx >= 0) {
        final patches = <EduBoardPatchOp>[];
        final trailing = currentBase?.fence?.trailing ?? '';
        if (trailing.contains('dsh-board-patch')) {
          final pSnap = extractStreamingEduBoardPatches(trailing);
          patches.addAll(pSnap.ops);
          if (pSnap.isStreaming) {
            streaming = true;
            pendingTitle ??= pSnap.pendingStepTitle;
          }
        }
        for (var i = boardIdx + 1; i < items.length; i++) {
          final t = items[i].text;
          if (!t.contains('dsh-board-patch')) continue;
          final pSnap = extractStreamingEduBoardPatches(t);
          patches.addAll(pSnap.ops);
          if (pSnap.isStreaming) {
            streaming = true;
            pendingTitle = pSnap.pendingStepTitle ?? pendingTitle;
          }
        }
        if (patches.isNotEmpty) {
          final applied = applyEduBoardPatches(
            effectiveDoc,
            patches,
            existingLinks: effectiveDoc.branchLinks,
          );
          effectiveDoc = applied.doc.copyWith(branchLinks: applied.branchLinks);
        }
      }
      return page(
        effectiveDoc,
        isStreaming: streaming,
        pendingStepTitle: pendingTitle,
        rawBoardJson: currentBase?.fence?.payload ?? raw,
        followUpRunning: running,
      );
    },
  );
}

class EduBoardBlock extends ConsumerStatefulWidget {
  const EduBoardBlock({
    super.key,
    required this.source,
    this.fenceIndex = 0,
    this.streaming = false,
    this.closed = true,
  });

  final String source;
  final int fenceIndex;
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

    final origin = scope?.liveBoardSource;
    if (origin != null && container != null &&
        (container.read(eduHostScopeProvider) != origin.host || container.read(currentSessionProvider) != scope?.sessionId)) {
      return;
    }
    dismissEditableFocus();
    container?.read(eduBoardExpandPolicyProvider.notifier).recordManualExpand(doc.id);

    final shellWindow = AdaptiveChrome.maybeOf(context)?.layout.window ?? MediaQuery.sizeOf(context);
    final edu = container?.read(eduEditionProvider) ?? false;
    if (container != null && edu) {
      final onboardingState = container.read(eduOnboardingProvider);
      if (eduShouldTrackOnboardingMilestones(onboardingState) &&
          !onboardingState.profile.completedMilestones.contains(EduFirstDayMilestone.tryInteractiveBoard)) {
        unawaited(
          container.read(eduOnboardingProvider.notifier).completeMilestone(EduFirstDayMilestone.tryInteractiveBoard),
        );
      }
    }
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
    final study = container == null ? null : EduBoardStudy(container, scope?.sessionId);
    final raw = widget.source;
    EduBoardPage page(
      EduBoardDoc currentDoc, {
      required bool isStreaming,
      String? pendingStepTitle,
      String? rawBoardJson,
      required bool followUpRunning,
    }) => EduBoardPage(
      doc: currentDoc,
      branchLinks: currentDoc.branchLinks,
      autoStartLecture: autoStartLecture,
      onQuote: scope?.onQuote,
      onFollowUp: hostScope?.onFollowUp,
      followUpRunning: followUpRunning,
      study: study,
      onSubmitInkVision: hostScope?.onSubmitInkVision,
      archive: archive,
      rawBoardJson: rawBoardJson ?? raw,
      isStreaming: isStreaming,
      pendingStepTitle: pendingStepTitle,
      callConversationFactory: container == null || scope == null
          ? null
          : () => ChatCallConversation(container!, () async => scope.sessionId),
    );

    final content = container != null && scope != null && (!widget.closed || hostScope?.onFollowUp != null)
        ? _followPhoneBoard(container, scope, doc, raw, widget.fenceIndex, widget.closed, page)
        : page(
            doc,
            isStreaming: isStreaming,
            pendingStepTitle: pendingStepTitle,
            rawBoardJson: raw,
            followUpRunning: false,
          );
    Navigator.of(context).push(EduBoardPage.routeFor(content));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final activeSurface = ref.watch(eduBoardActiveSurfaceProvider);
    final palette = EduBoardTilePalette.forContext(context, activeSurface);
    final scope = DshUiScope.maybeOf(context);
    final fallbackId = scope == null
        ? null
        : numberedEduBoardId('${scope.sessionId}_${scope.rowKey ?? scope.messageId}', widget.fenceIndex);

    if (!widget.closed && (widget.streaming || scope?.liveBoardSource != null)) {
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
      final firstStep = _previewStep(liveDoc.steps.first);
      final previewLine = _previewSnippet(firstStep);
      // The pending card's kind is unknown until its JSON is complete.
      final statusLine = '老师正在边写边讲 · 已就绪 ${streamSnap.completedStepCount} 步';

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

    // A closed card may still belong to a draft. Only the committed row
    // can point to an older message-based archive.
    final legacyId = scope == null || scope.rowKey == null || widget.streaming || scope.liveBoardSource != null
        ? null
        : numberedEduBoardId('${scope.sessionId}_${scope.messageId}', widget.fenceIndex);
    final doc = parseStreamingEduBoard(widget.source, fallbackId: fallbackId, legacyFallbackId: legacyId)?.doc;
    if (doc == null) {
      return CodeBlock(code: widget.source, language: 'dsh-board', replyActions: true);
    }

    final labLabels = <String>{
      for (final s in doc.steps)
        if (s.lab case final lab?) lab.typeLabel,
      if (doc.steps.any((s) => s.uiJson != null)) '交互公式/图表',
    };
    final firstStep = _previewStep(doc.steps.first);
    final previewLine = _previewSnippet(firstStep);
    final formulaLine = firstStep.kind.isAssistedReveal ? null : cleanEduBoardFormulaPreview(firstStep.formula);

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

// Both streaming and finished previews must receive only public content.
// Keep the disclosure decision independent of LaTeX formatting.
EduBoardStep _previewStep(EduBoardStep step) {
  if (step.predict == null) return step;
  return EduBoardStep(
    id: step.id,
    columnIndex: step.columnIndex,
    order: step.order,
    kind: step.kind,
    title: step.title,
    body: step.captionFor(EduStepNarrationSegment.prompt),
  );
}

String _previewSnippet(EduBoardStep step) {
  if (step.kind.isAssistedReveal) return '展开白板后查看提示或结论';
  final raw = step.title + (step.body.isNotEmpty ? '：${step.body}' : '');
  // Only delimited math is LaTeX. Keep code spans, prices and file paths intact.
  final spans = RegExp(r'`[^`]*`|\\\((.+?)\\\)|\\\[(.+?)\\\]', dotAll: true);
  return normalizeMath(raw).replaceAllMapped(spans, (m) {
    final math = m[1] ?? m[2];
    return math == null ? m[0]! : cleanEduBoardFormulaPreview(math) ?? '';
  }).replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Converts raw LaTeX formula markup into a compact, readable plain-text line
/// for inline chat whiteboard preview cards (never leaking `\ `, `\frac`, etc.).
String? cleanEduBoardFormulaPreview(String? formula) {
  if (formula == null) return null;
  var out = formula.trim();
  if (out.isEmpty) return null;

  const symbolMap = <String, String>{
    r'\left.': '',
    r'\right.': '',
    r'\left': '',
    r'\right': '',
    r'\qquad': ' ',
    r'\quad': ' ',
    r'\,': ' ',
    r'\;': ' ',
    r'\:': ' ',
    r'\!': '',
    r'\ ': ' ',
    r'\longleftarrow': '←',
    r'\longrightarrow': '→',
    r'\longleftrightarrow': '↔',
    r'\Longleftarrow': '⇐',
    r'\Longrightarrow': '⇒',
    r'\Longleftrightarrow': '⇔',
    r'\leftarrow': '←',
    r'\Leftarrow': '⇐',
    r'\mp': '∓',
    r'\Rightarrow': '⇒',
    r'\rightarrow': '→',
    r'\leftrightarrow': '↔',
    r'\Leftrightarrow': '⇔',
    r'\implies': '⇒',
    r'\iff': '⇔',
    r'\mapsto': '↦',
    r'\partial': '∂',
    r'\nabla': '∇',
    r'\propto': '∝',
    r'\equiv': '≡',
    r'\sim': '∼',
    r'\simeq': '≃',
    r'\cong': '≅',
    r'\perp': '⊥',
    r'\parallel': '∥',
    r'\forall': '∀',
    r'\exists': '∃',
    r'\subset': '⊂',
    r'\subseteq': '⊆',
    r'\cup': '∪',
    r'\cap': '∩',
    r'\emptyset': '∅',
    r'\therefore': '∴',
    r'\because': '∵',
    r'\angle': '∠',
    r'\approx': '≈',
    r'\infty': '∞',
    r'\times': '×',
    r'\cdot': '·',
    r'\Delta': 'Δ',
    r'\Sigma': 'Σ',
    r'\Omega': 'Ω',
    r'\omega': 'ω',
    r'\alpha': 'α',
    r'\beta': 'β',
    r'\gamma': 'γ',
    r'\theta': 'θ',
    r'\lambda': 'λ',
    r'\tau': 'τ',
    r'\leq': '≤',
    r'\geq': '≥',
    r'\neq': '≠',
    r'\pm': '±',
    r'\pi': 'π',
    r'\le': '≤',
    r'\ge': '≥',
    r'\ne': '≠',
    r'\to': '→',
    r'\in': '∈',
    r'\int': '∫',
    r'\sum': '∑',
    r'\sin': 'sin',
    r'\cos': 'cos',
    r'\tan': 'tan',
    r'\ln': 'ln',
    r'\log': 'log',
    r'\exp': 'exp',
    r'\lim': 'lim',
    r'\max': 'max',
    r'\min': 'min',
    r'\dots': '…',
    r'\cdots': '…',
    r'\ldots': '…',
  };
  // Read whole control words before removing spacing or delimiters. Otherwise
  // \right consumes the prefix of \rightarrow, or \in\!t turns into \int.
  out = out.replaceAllMapped(RegExp(r'\\(?:(?:left|right)\.|[a-zA-Z]+|.)'), (m) => symbolMap[m[0]] ?? m[0]!);

  // Unwrap simple text/font wrappers such as \text{terms} or \mathrm{d}x.
  final wrapperRe = RegExp(r'\\(?:text|mathrm|operatorname|mathbf|mathit|mathsf)\{([^{}]*)\}');
  for (var i = 0; i < 4 && wrapperRe.hasMatch(out); i++) {
    out = out.replaceAllMapped(wrapperRe, (m) => m[1]!);
  }

  // Format extensible labeled arrows such as \xrightarrow{h \to 0} or
  // \xleftarrow[inv]{f^{-1}} (supporting nested braces) into compact arrows.
  // Keep escaped braces distinct from argument delimiters until after parsing.
  out = _replaceLabeledArrows(out).replaceAll(r'\{', '{').replaceAll(r'\}', '}');

  // Convert nested-free \frac{a}{b} expressions into readable a/b form after
  // replacing symbols so single-glyph denominators like \pi become 2/π.
  final fracRe = RegExp(r'\\(?:d|t)?frac\{([^{}]+)\}\{([^{}]+)\}');
  String wrapIfCompound(String part, {required bool isDenominator}) {
    final trimmed = part.trim();
    if (trimmed.length <= 1) return trimmed;
    if (trimmed.startsWith('(') && trimmed.endsWith(')')) {
      var depth = 0;
      for (var i = 0; i < trimmed.length; i++) {
        if (trimmed[i] == '(') depth++;
        if (trimmed[i] == ')') depth--;
        if (depth == 0) {
          if (i == trimmed.length - 1) return trimmed;
          break;
        }
      }
    }
    final hasBinOp = RegExp(r'[+\-±∓−/\s]').hasMatch(trimmed);
    final multiAtomDenom = isDenominator && !RegExp(r'^[0-9]+$').hasMatch(trimmed);
    return (hasBinOp || multiAtomDenom) ? '($trimmed)' : trimmed;
  }

  for (var i = 0; i < 4 && fracRe.hasMatch(out); i++) {
    out = out.replaceAllMapped(fracRe, (m) {
      final numerator = wrapIfCompound(m[1]!, isDenominator: false);
      final denominator = wrapIfCompound(m[2]!, isDenominator: true);
      var left = m.start - 1;
      var right = m.end;
      while (left >= 0 && out[left].trim().isEmpty) {
        left--;
      }
      while (right < out.length && out[right].trim().isEmpty) {
        right++;
      }
      final before = left < 0 ? '' : out[left];
      final after = right == out.length ? '' : out[right];
      // Keep adjacent factors and powers attached to the entire fraction.
      final group = RegExp(r'[a-zA-Z0-9)}^_/]').hasMatch(before) ||
          RegExp(r'[0-9(^_]').hasMatch(after) ||
          fracRe.matchAsPrefix(out, right) != null;
      return group ? '($numerator/$denominator)' : '$numerator/$denominator';
    });
  }

  final cleaned = out.replaceAll(RegExp(r'\s+'), ' ').trim();
  return cleaned.isEmpty ? null : cleaned;
}

int _findBalancedGroup(String s, int openIndex, String openChar, String closeChar) {
  var depth = 0;
  for (var i = openIndex; i < s.length; i++) {
    final ch = s[i];
    if (ch == r'\') {
      i++;
    } else if (openChar == '[' && ch == '{') {
      // Interval brackets inside a TeX group don't delimit the optional label.
      i = _findBalancedGroup(s, i, '{', '}');
      if (i < 0) return -1;
    } else if (ch == openChar) {
      depth++;
    } else if (ch == closeChar) {
      depth--;
      if (depth == 0) return i;
    }
  }
  return -1;
}

String _replaceLabeledArrows(String input) {
  final prefixRe = RegExp(r'\\x(right|left|Right|Left|leftright|Leftright)arrow');
  int skipSpaces(int offset) {
    while (offset < input.length && input[offset].trim().isEmpty) {
      offset++;
    }
    return offset;
  }

  final buf = StringBuffer();
  var index = 0;
  while (index < input.length) {
    final m = prefixRe.firstMatch(input.substring(index));
    if (m == null) {
      buf.write(input.substring(index));
      break;
    }
    final start = index + m.start;
    buf.write(input.substring(index, start));
    var cursor = skipSpaces(index + m.end);
    String? below;
    if (cursor < input.length && input[cursor] == '[') {
      final closeBracket = _findBalancedGroup(input, cursor, '[', ']');
      if (closeBracket != -1) {
        below = input.substring(cursor + 1, closeBracket).trim();
        cursor = skipSpaces(closeBracket + 1);
      }
    }
    if (cursor < input.length && input[cursor] == '{') {
      final closeBrace = _findBalancedGroup(input, cursor, '{', '}');
      if (closeBrace != -1) {
        final above = input.substring(cursor + 1, closeBrace).trim();
        final arrow = switch (m[1]) {
          'left' => '←',
          'Right' => '⇒',
          'Left' => '⇐',
          'leftright' => '↔',
          'Leftright' => '⇔',
          _ => '→',
        };
        final label = [
          if (above.isNotEmpty) above,
          if (below != null && below.isNotEmpty) below,
        ].join(', ');
        buf.write(label.isEmpty ? ' $arrow ' : ' $arrow($label) ');
        index = closeBrace + 1;
        continue;
      }
    }
    buf.write(input.substring(start, index + m.end));
    index = index + m.end;
  }
  return buf.toString();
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
    // Standalone chat fences have no authorized board prefix. Only the
    // whiteboard can decide when a target's note may be displayed.
    final parts = [for (final cue in cues.take(3)) _cueKindLabel(cue.kind)];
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
