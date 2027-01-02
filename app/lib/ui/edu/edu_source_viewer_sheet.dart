// 原页溯源层 (Original Material at Your Desk — Source Viewer Overlay)
//
// Self-contained warm-paper modal sheet (narrow) / right-edge slide-over drawer
// (wide) that faithfully displays verbatim textbook, slide, or exam pages with
// theme-matched evidence highlighting, an anti-self-deception masked-answer
// reveal guardrail, and a one-tap "白板讲解" handoff.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../edu/edu_exam_splitter.dart';
import '../../edu/edu_mock_exam_session.dart' show EduSourceMaterial, eduMockExamDraftRepoProvider;
import '../../edu/edu_source_redaction.dart';
import '../../l10n/l10n.dart';
import '../../state/edu_host_scope.dart';
import '../../state/study_ledger_state.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_mock_exam_banner.dart';
import 'edu_mock_exam_sheet.dart' show showEduMockExamSheet;
import 'edu_studio_tokens.dart';

export '../../edu/edu_mock_exam_session.dart' show EduSourceMaterial;
export 'edu_mock_exam_banner.dart' show EduPaperMockExamBanner;

part 'edu_source_question_card.dart';

/// Immutable verbatim page snippet surfaced from a textbook, slide deck, or exam.
@immutable
final class EduSourceSnippet {
  const EduSourceSnippet({
    required this.fileName,
    required this.pageLabel,
    required this.pageText,
    this.highlightQuery,
    this.maskedAnswer,
    this.subject,
  });

  final String fileName;
  final String pageLabel;
  final String pageText;
  final String? highlightQuery;
  final String? maskedAnswer;
  final String? subject;

  EduSourceSnippet copyWith({
    String? fileName,
    String? pageLabel,
    String? pageText,
    String? highlightQuery,
    String? maskedAnswer,
    String? subject,
  }) => EduSourceSnippet(
    fileName: fileName ?? this.fileName,
    pageLabel: pageLabel ?? this.pageLabel,
    pageText: pageText ?? this.pageText,
    highlightQuery: highlightQuery ?? this.highlightQuery,
    maskedAnswer: maskedAnswer ?? this.maskedAnswer,
    subject: subject ?? this.subject,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduSourceSnippet &&
          fileName == other.fileName &&
          pageLabel == other.pageLabel &&
          pageText == other.pageText &&
          highlightQuery == other.highlightQuery &&
          maskedAnswer == other.maskedAnswer &&
          subject == other.subject;

  @override
  int get hashCode => Object.hash(fileName, pageLabel, pageText, highlightQuery, maskedAnswer, subject);

  @override
  String toString() => 'EduSourceSnippet(fileName: $fileName, pageLabel: $pageLabel, subject: $subject)';
}

/// Splits [text] into verbatim spans with case-insensitive matches of [query]
/// styled by [highlightStyle].
({List<InlineSpan> spans, int matchCount}) buildHighlightedSourceSpans({
  required String text,
  required String? query,
  required TextStyle baseStyle,
  required TextStyle highlightStyle,
}) {
  final needle = query?.trim() ?? '';
  if (text.isEmpty || needle.isEmpty) {
    return (spans: [TextSpan(text: text, style: baseStyle)], matchCount: 0);
  }

  final lowerText = text.toLowerCase();
  final lowerNeedle = needle.toLowerCase();
  final spans = <InlineSpan>[];
  var cursor = 0;
  var matches = 0;

  while (cursor < text.length) {
    final hit = lowerText.indexOf(lowerNeedle, cursor);
    if (hit < 0) {
      spans.add(TextSpan(text: text.substring(cursor), style: baseStyle));
      break;
    }
    if (hit > cursor) {
      spans.add(TextSpan(text: text.substring(cursor, hit), style: baseStyle));
    }
    final end = math.min(hit + needle.length, text.length);
    spans.add(TextSpan(text: text.substring(hit, end), style: highlightStyle));
    matches += 1;
    cursor = end;
  }

  return (spans: spans, matchCount: matches);
}

/// Compact clickable provenance badge such as `[P.14 讲义原页]` for whiteboard
/// steps, chat citations, and error-ledger items.
class EduSourceBadgeChip extends StatelessWidget {
  const EduSourceBadgeChip({
    super.key,
    required this.pageLabel,
    this.sourceKindLabel = '讲义原页',
    this.onTap,
    this.snippet,
    this.onRevealMaskedAnswer,
    this.onSendToBoard,
    this.compact = false,
  });

  /// Convenience constructor wired directly to an [EduSourceSnippet].
  ///
  /// When [onTap] is omitted, tapping the chip opens [showEduSourceViewerSheet].
  EduSourceBadgeChip.fromSnippet({
    super.key,
    required EduSourceSnippet snippet,
    this.sourceKindLabel = '讲义原页',
    this.onTap,
    this.onRevealMaskedAnswer,
    this.onSendToBoard,
    this.compact = false,
  }) : pageLabel = snippet.pageLabel,
       snippet = snippet;

  final String pageLabel;
  final String sourceKindLabel;
  final VoidCallback? onTap;
  final EduSourceSnippet? snippet;
  final Future<bool> Function()? onRevealMaskedAnswer;
  final ValueChanged<EduSourceSnippet>? onSendToBoard;
  final bool compact;

  String get displayLabel {
    final p = pageLabel.trim();
    final kind = sourceKindLabel.trim();
    if (p.isEmpty) return kind;
    if (kind.isEmpty || p.contains(kind)) return p;
    return '$p $kind';
  }

  @override
  Widget build(BuildContext context) {
    final palette = _SourcePaperPalette.of(context);
    final VoidCallback? effectiveTap = onTap ??
        (snippet == null
            ? null
            : () {
                showEduSourceViewerSheet(
                  context,
                  snippet: snippet!,
                  onRevealMaskedAnswer: onRevealMaskedAnswer,
                  onSendToBoard: onSendToBoard,
                );
              });

    final label = displayLabel;
    final horizontalPad = compact ? 8.0 : 10.0;
    final verticalPad = compact ? 4.0 : 5.5;

    return Semantics(
      button: effectiveTap != null,
      label: '查看原页 $label',
      child: Material(
        color: palette.badgeFill,
        shape: AppShape.outlined(palette.badgeBorder, radius: AppShape.sm),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: effectiveTap,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: horizontalPad, vertical: verticalPad),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(AppIcons.document, size: compact ? 13 : 14, color: palette.badgeInk),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: palette.badgeInk,
                      fontWeight: FontWeight.w600,
                      fontSize: compact ? 11.5 : 12.5,
                      height: 1.2,
                    ),
                  ),
                ),
                if (effectiveTap != null) ...[
                  const SizedBox(width: 3),
                  Icon(AppIcons.openLink, size: compact ? 11 : 12, color: palette.badgeInk.withValues(alpha: 0.72)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Cancellation invokes neither callback. Wait for the viewer to leave the
/// overlay before presenting the undo action on the underlying scaffold.
typedef EduSourceDelete = Future<void> Function({
  required bool Function(String message) onError,
  required Future<void> Function() onDeleted,
});

// Capture the material's owner before pushing a route: the navigator may be
// above its ProviderScope, and the host can change while the viewer is open.
ValueChanged<BuildContext> _mockExamLauncher(BuildContext context, EduSourceSnippet snippet, EduSourceMaterial material) {
  final owner = context.findAncestorWidgetOfExactType<UncontrolledProviderScope>()?.container;
  final scope = owner?.read(eduHostScopeProvider);
  var opening = false;
  return (modalContext) async {
    if (opening || !context.mounted || owner?.read(eduHostScopeProvider) != scope) return;
    opening = true;
    final writer = owner?.read(studyLedgerWriterProvider);
    var retired = false;
    final subscription = owner?.listen(eduHostScopeProvider, (_, next) {
      if (next != scope) retired = true;
    });
    bool current() =>
        context.mounted && !retired && (subscription == null || (!subscription.closed && subscription.read() == scope));
    try {
      await showEduMockExamSheet(
        modalContext,
        paperTitle: snippet.fileName,
        sourceMaterial: (
          questions: material.questions,
          recordView: (question) async {
            if (!current()) return false;
            final recorded = await Future<bool>.sync(() => material.recordView(question)).catchError((Object _) => false);
            return recorded && current();
          },
        ),
        subject: snippet.subject ?? '',
        hostScope: scope ?? 'local',
        draftRepository: owner?.read(eduMockExamDraftRepoProvider),
        ledgerWriter: writer == null
            ? null
            : StudyLedgerLocalWriter.forFile(
                // The shared writer resolves the active host anew for each item.
                resolveFile: () async {
                  if (!current()) return null;
                  final file = await writer.resolveFile();
                  return current() ? file : null;
                },
                onChanged: writer.onChanged,
              ),
      );
    } finally {
      subscription?.close();
      opening = false;
    }
  };
}

/// Opens the 原页溯源层 overlay: a right-edge slide-over drawer on tablet/desktop
/// widths (`>= 760`) and a warm-paper modal sheet on phone widths.
Future<void> showEduSourceViewerSheet(
  BuildContext context, {
  required EduSourceSnippet snippet,
  String? extractionWarning,
  bool Function()? isCurrent,
  EduSourceMaterial? material,
  Future<bool> Function()? onRevealMaskedAnswer,
  ValueChanged<EduSourceSnippet>? onSendToBoard,
  EduSourceDelete? onDeleteMaterial,
}) {
  final size = MediaQuery.sizeOf(context);
  final reduced = AppMotion.reduced(context);
  final launchExam = material == null || material.questions.isEmpty ? null : _mockExamLauncher(context, snippet, material);

  if (size.width >= 760) {
    final drawerWidth = math.min(540.0, size.width * 0.56);
    final barrierLabel = MaterialLocalizations.of(context).modalBarrierDismissLabel;
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: barrierLabel,
      barrierColor: Colors.black.withValues(alpha: 0.34),
      transitionDuration: reduced ? Duration.zero : AppMotion.emphasized,
      pageBuilder: (dialogContext, _, _) => Align(
        alignment: Alignment.centerRight,
        child: SizedBox(
          width: drawerWidth,
          height: double.infinity,
          child: EduSourceViewerSheet(
            snippet: snippet,
            extractionWarning: extractionWarning,
            material: material,
            onStartMockExam: launchExam,
            isSideDrawer: true,
            isCurrent: isCurrent,
            onRevealMaskedAnswer: onRevealMaskedAnswer,
            onSendToBoard: onSendToBoard,
            onDeleteMaterial: onDeleteMaterial,
          ),
        ),
      ),
      transitionBuilder: (dialogContext, animation, _, child) {
        if (reduced) return child;
        final slide = Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero).animate(
          CurvedAnimation(parent: animation, curve: AppMotion.sheetRise, reverseCurve: AppMotion.sheetFall),
        );
        return SlideTransition(position: slide, child: child);
      },
    );
  }

  return showModalBottomSheet<void>(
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
    builder: (sheetContext) => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.88),
      child: EduSourceViewerSheet(
        snippet: snippet,
        extractionWarning: extractionWarning,
        material: material,
        onStartMockExam: launchExam,
        isSideDrawer: false,
        isCurrent: isCurrent,
        onRevealMaskedAnswer: onRevealMaskedAnswer,
        onSendToBoard: onSendToBoard,
        onDeleteMaterial: onDeleteMaterial,
      ),
    ),
  );
}

/// Content surface for the 原页溯源层 viewer. Can be presented via
/// [showEduSourceViewerSheet] or embedded directly in custom layouts.
class EduSourceViewerSheet extends StatefulWidget {
  const EduSourceViewerSheet({
    super.key,
    required this.snippet,
    this.extractionWarning,
    this.material,
    this.onStartMockExam,
    this.isSideDrawer = false,
    this.isCurrent,
    this.onRevealMaskedAnswer,
    this.onSendToBoard,
    this.onDeleteMaterial,
  });

  final EduSourceSnippet snippet;
  // Kept out of the verbatim excerpt and any subsequent whiteboard prompt.
  final String? extractionWarning;
  final EduSourceMaterial? material;
  final ValueChanged<BuildContext>? onStartMockExam;
  final bool isSideDrawer;
  final bool Function()? isCurrent;
  final Future<bool> Function()? onRevealMaskedAnswer;
  final ValueChanged<EduSourceSnippet>? onSendToBoard;
  final EduSourceDelete? onDeleteMaterial;

  @override
  State<EduSourceViewerSheet> createState() => _EduSourceViewerSheetState();
}

class _EduSourceViewerSheetState extends State<EduSourceViewerSheet> {
  // The list is lazy. Keep reveal state here so scrolling offscreen and
  // back does not write a second view or reveal the next row by accident.
  static const _single = '';
  var _logged = <String>{};
  String? _visible;
  String? _saving;
  String? _failed;
  bool _deleting = false;
  String? _deleteError;
  ValueChanged<BuildContext>? _launchExam;

  bool get _isCurrent => widget.isCurrent?.call() ?? true;

  @override
  void didUpdateWidget(EduSourceViewerSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.snippet != oldWidget.snippet || widget.material?.questions != oldWidget.material?.questions) {
      _logged = {};
      _launchExam = null;
      _visible = _saving = _failed = null;
    }
  }

  Future<void> _handleRevealAnswer([EduParsedQuestion? question]) async {
    if (_saving != null) return;
    final id = question?.id ?? _single;
    if (!_isCurrent) {
      setState(() => _failed = id);
      return;
    }
    final logged = _logged;
    final material = widget.material;
    final record = material == null ? widget.onRevealMaskedAnswer : () => material.recordView(question);
    if (!logged.contains(id) && record != null) {
      setState(() {
        _saving = id;
        _failed = null;
      });
      final recorded = await Future<bool>.sync(record).catchError((Object _) => false);
      if (!mounted || !identical(_logged, logged)) return;
      final saved = recorded && _isCurrent;
      setState(() {
        _saving = null;
        if (saved) {
          logged.add(id);
          _visible = id;
        } else {
          _failed = id;
        }
      });
      return;
    }
    setState(() => _visible = id);
  }

  void _handleHideAnswer() => setState(() => _visible = null);

  void _handleClose() {
    Navigator.of(context).maybePop();
  }

  Future<void> _handleDeleteMaterial() async {
    final onDelete = widget.onDeleteMaterial;
    if (onDelete == null || _deleting) return;
    final route = ModalRoute.of(context);
    setState(() {
      _deleting = true;
      _deleteError = null;
    });
    try {
      await onDelete(
        onError: (message) {
          if (!mounted || route?.isActive == false) return false;
          setState(() => _deleteError = message);
          return true;
        },
        onDeleted: () async {
          if (route == null || route.isFirst) return;
          if (mounted && route.isCurrent) await Navigator.of(context).maybePop();
          await route.completed;
        },
      );
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  void _handleSendToBoard() {
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
    }
    if (!_isCurrent) return;
    final snippet = widget.snippet;
    widget.onSendToBoard?.call(
      EduSourceSnippet(
        fileName: snippet.fileName,
        pageLabel: snippet.pageLabel,
        pageText: snippet.pageText,
        highlightQuery: snippet.highlightQuery,
        subject: snippet.subject,
      ),
    );
  }

  IconData _fileIcon(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.pdf')) return AppIcons.pdf;
    if (lower.endsWith('.ppt') || lower.endsWith('.pptx')) return AppIcons.slides;
    return AppIcons.document;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final palette = _SourcePaperPalette.of(context);
    final snippet = widget.snippet;
    final hasSubject = snippet.subject != null && snippet.subject!.trim().isNotEmpty;
    final hasAnswer = snippet.maskedAnswer != null && snippet.maskedAnswer!.trim().isNotEmpty;
    final material = widget.material;
    final questions = material?.questions;
    final structured = questions != null && questions.any((q) => q.hasMaskedSolution);
    final warning = _buildExtractionWarning(context, palette);
    final launchExam = material != null && material.questions.isNotEmpty
        ? widget.onStartMockExam ?? (_launchExam ??= _mockExamLauncher(context, snippet, material))
        : null;
    final mockBanner = (launchExam != null && questions != null)
        ? EduPaperMockExamBanner(
            paperTitle: snippet.fileName,
            questions: questions,
            subject: snippet.subject,
            compact: true,
            onStartMockExam: () {
              if (!_isCurrent) return;
              launchExam(context);
            },
          )
        : null;
    final showOneNotice = structured && questions.any((q) => q.hasMaskedSolution && !_logged.contains(q.id));
    final hasListHeader = warning != null || mockBanner != null || showOneNotice;

    final borderRadius = widget.isSideDrawer
        ? const BorderRadius.horizontal(left: Radius.circular(AppShape.xl))
        : const BorderRadius.vertical(top: Radius.circular(AppShape.xl));

    return Material(
      color: palette.deskBg,
      shape: SquircleBorder(
        borderRadius: borderRadius,
        side: BorderSide(color: palette.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: widget.isSideDrawer,
        left: false,
        bottom: true,
        child: Column(
          mainAxisSize: widget.isSideDrawer ? MainAxisSize.max : MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!widget.isSideDrawer)
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 4),
                child: Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: palette.mutedInk.withValues(alpha: 0.28),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
              ),
            _buildHeader(context, palette, hasSubject),
            if (_deleteError case final message?)
              Semantics(
                key: const ValueKey('edu-material-delete-error'),
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpace.lg, 0, AppSpace.lg, AppSpace.md),
                  child: Text(message, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.error)),
                ),
              ),
            Divider(height: 1, thickness: 1, color: palette.hairline),
            Flexible(
              fit: widget.isSideDrawer ? FlexFit.tight : FlexFit.loose,
              child: structured
                  ? ListView.builder(
                      shrinkWrap: !widget.isSideDrawer && questions.length <= 8,
                      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.xl),
                      itemCount: questions.length + (hasListHeader ? 1 : 0),
                      itemBuilder: (context, index) {
                        if (hasListHeader && index == 0) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              ?warning,
                              ?mockBanner,
                              if (showOneNotice)
                                Text(
                                  context.l10n.eduSourceOneNotice,
                                  style: theme.textTheme.bodySmall?.copyWith(color: palette.mutedInk),
                                ),
                            ],
                          );
                        }
                        final q = questions[index - (hasListHeader ? 1 : 0)];
                        final visible = _visible == q.id;
                        final showPageLabel =
                            q.pageLabel.trim().isNotEmpty && q.pageLabel.trim() != snippet.pageLabel.trim();
                        return _SourceQuestionCard(
                          question: q,
                          showPageLabel: showPageLabel,
                          visible: visible,
                          viewed: _logged.contains(q.id),
                          failed: _failed == q.id,
                          onToggle: visible
                              ? _handleHideAnswer
                              : (_saving == null ? () => _handleRevealAnswer(q) : null),
                        );
                      },
                    )
                  : _buildPage(context, palette, hasAnswer, warning, mockBanner),
            ),
            Divider(height: 1, thickness: 1, color: palette.hairline),
            _buildFooter(context, palette, scheme),
          ],
        ),
      ),
    );
  }

  Widget? _buildExtractionWarning(BuildContext context, _SourcePaperPalette palette) {
    final message = widget.extractionWarning?.trim() ?? '';
    if (message.isEmpty) return null;
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpace.md),
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: ShapeDecoration(
        color: palette.highlightBannerBg,
        shape: AppShape.outlined(palette.highlightBannerBorder, radius: AppShape.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(AppIcons.warning, size: 16, color: palette.highlightInk),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Text(message, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: palette.highlightInk)),
          ),
        ],
      ),
    );
  }

  Widget _buildPage(
    BuildContext context,
    _SourcePaperPalette palette,
    bool hasAnswer,
    Widget? warning,
    Widget? mockBanner,
  ) {
    final theme = Theme.of(context);
    final snippet = widget.snippet;
    final query = snippet.highlightQuery?.trim() ?? '';

    final pageBaseStyle = (theme.textTheme.bodyMedium ?? const TextStyle(fontSize: 15)).copyWith(
      color: palette.ink,
      fontSize: 15,
      height: 1.75,
    );
    final highlightStyle = pageBaseStyle.copyWith(
      backgroundColor: palette.highlightBg,
      color: palette.highlightInk,
      fontWeight: FontWeight.w600,
    );
    final highlighted = buildHighlightedSourceSpans(
      text: snippet.pageText,
      query: query,
      baseStyle: pageBaseStyle,
      highlightStyle: highlightStyle,
    );

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?warning,
          ?mockBanner,
          if (query.isNotEmpty) ...[
            _buildEvidenceBanner(context, palette, query, highlighted.matchCount),
            const SizedBox(height: AppSpace.md),
          ],
          if (warning == null || snippet.pageText.trim().isNotEmpty)
            _buildVerbatimPageCard(context, palette, snippet, highlighted.spans),
          if (hasAnswer) ...[
            const SizedBox(height: AppSpace.lg),
            _buildMaskedAnswerCard(context, palette, snippet.maskedAnswer!.trim()),
          ],
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context, _SourcePaperPalette palette, bool hasSubject) {
    final theme = Theme.of(context);
    final snippet = widget.snippet;
    final pageLabel = snippet.pageLabel.trim();
    final metadataStyle = theme.textTheme.labelSmall?.copyWith(color: palette.mutedInk, fontWeight: FontWeight.w500);

    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpace.lg,
        widget.isSideDrawer ? AppSpace.lg : AppSpace.sm,
        AppSpace.sm,
        AppSpace.sm,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(_fileIcon(snippet.fileName), size: 18, color: palette.accentInk),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  snippet.fileName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: palette.ink,
                    fontWeight: FontWeight.w600,
                    height: 1.3,
                  ),
                ),
                if (pageLabel.isNotEmpty || hasSubject) ...[
                  const SizedBox(height: 2),
                  Wrap(
                    spacing: AppSpace.sm,
                    children: [
                      if (pageLabel.isNotEmpty) Text(pageLabel, style: metadataStyle),
                      if (hasSubject)
                        Text(
                          snippet.subject!.trim(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: metadataStyle,
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          if (widget.onDeleteMaterial != null)
            PopupMenuButton<String>(
              key: const ValueKey('edu-source-viewer-more'),
              tooltip: '更多',
              color: palette.pageBg,
              enabled: !_deleting,
              icon: Icon(AppIcons.more, size: 18, color: palette.mutedInk),
              onSelected: (action) {
                if (action == 'delete') unawaited(_handleDeleteMaterial());
              },
              itemBuilder: (context) => [
                PopupMenuItem<String>(
                  key: const ValueKey('edu-source-viewer-delete'),
                  value: 'delete',
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(AppIcons.delete, size: 16, color: theme.colorScheme.error),
                      const SizedBox(width: 8),
                      Text('从书架移除', style: TextStyle(color: theme.colorScheme.error)),
                    ],
                  ),
                ),
              ],
            ),
          IconButton(
            tooltip: '关闭',
            onPressed: _handleClose,
            icon: Icon(AppIcons.close, size: 18, color: palette.mutedInk),
          ),
        ],
      ),
    );
  }

  Widget _buildEvidenceBanner(
    BuildContext context,
    _SourcePaperPalette palette,
    String query,
    int matchCount,
  ) {
    final theme = Theme.of(context);
    final statusText = matchCount > 0 ? '已定位 $matchCount 处' : '当前页未精确命中';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: 9),
      decoration: ShapeDecoration(
        color: palette.highlightBannerBg,
        shape: AppShape.outlined(palette.highlightBannerBorder, radius: AppShape.md),
      ),
      child: Row(
        children: [
          Icon(AppIcons.search, size: 15, color: palette.highlightInk),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Text(
              '溯源片段：「$query」',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                color: palette.highlightInk,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: AppSpace.sm),
          Text(
            statusText,
            style: AppType.tabular(
              (theme.textTheme.labelSmall ?? const TextStyle(fontSize: 11)).copyWith(
                color: palette.highlightInk.withValues(alpha: 0.85),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVerbatimPageCard(
    BuildContext context,
    _SourcePaperPalette palette,
    EduSourceSnippet snippet,
    List<InlineSpan> spans,
  ) {
    final theme = Theme.of(context);
    final isEmpty = snippet.pageText.trim().isEmpty;

    return Container(
      decoration: ShapeDecoration(
        color: palette.pageBg,
        shape: AppShape.outlined(palette.pageBorder, radius: AppShape.lg),
      ),
      padding: const EdgeInsets.all(AppSpace.lg),
      child: isEmpty
          ? Text(
              '当前原页暂无可提取的文字内容。',
              style: theme.textTheme.bodyMedium?.copyWith(color: palette.mutedInk),
            )
          : SelectableText.rich(
              TextSpan(children: spans),
              textAlign: TextAlign.start,
            ),
    );
  }

  Widget _buildMaskedAnswerCard(BuildContext context, _SourcePaperPalette palette, String maskedAnswer) {
    final theme = Theme.of(context);
    final revealed = _visible == _single;
    final failed = _failed == _single;
    final material = widget.material;
    final l10n = context.l10n;
    final notice = switch (material) {
      _ when failed => l10n.eduSourceSaveFailed,
      null when widget.onRevealMaskedAnswer == null || _logged.contains(_single) => null,
      null => l10n.eduSourceAssistedNotice,
      _ when _logged.contains(_single) => null,
      _ => material.questions.isEmpty ? l10n.eduSourceFileNotice : l10n.eduSourceGroupNotice,
    };

    return Container(
      decoration: ShapeDecoration(
        color: revealed ? palette.answerRevealedBg : palette.wellBg,
        shape: AppShape.outlined(revealed ? palette.highlightBannerBorder : palette.hairline, radius: AppShape.lg),
      ),
      padding: const EdgeInsets.all(AppSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: AppSpace.sm,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    revealed ? AppIcons.unlock : AppIcons.lock,
                    size: 16,
                    color: revealed ? palette.highlightInk : palette.mutedInk,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '原卷参考答案',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: palette.ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              if (_logged.contains(_single))
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: ShapeDecoration(
                    color: palette.highlightBannerBg,
                    shape: AppShape.outlined(palette.highlightBannerBorder, radius: AppShape.xs),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(AppIcons.warning, size: 12, color: palette.highlightInk),
                      const SizedBox(width: 4),
                      Text(
                        context.l10n.eduSourceSaved,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: palette.highlightInk,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          if (!revealed) ...[
            if (notice != null) ...[
              Semantics(
                liveRegion: failed,
                child: Text(
                  notice,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: failed
                        ? (theme.brightness == Brightness.dark
                              ? theme.colorScheme.error
                              : theme.colorScheme.onErrorContainer)
                        : palette.mutedInk,
                    height: 1.5,
                  ),
                ),
              ),
              const SizedBox(height: AppSpace.md),
            ],
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const ValueKey('edu-source-reveal-answer'),
                onPressed: _saving != null ? null : _handleRevealAnswer,
                icon: const Icon(AppIcons.showSecret, size: 16),
                label: const Text('看参考答案'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: palette.highlightInk,
                  backgroundColor: palette.highlightBannerBg,
                  side: BorderSide(color: palette.highlightBannerBorder),
                  shape: const SquircleBorder(borderRadius: AppShape.radiusMd),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                ),
              ),
            ),
          ] else ...[
            Container(
              padding: const EdgeInsets.all(AppSpace.md),
              decoration: ShapeDecoration(
                color: palette.pageBg,
                shape: AppShape.outlined(palette.hairline, radius: AppShape.md),
              ),
              child: SelectableText(
                maskedAnswer,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: palette.ink,
                  height: 1.65,
                ),
              ),
            ),
            const SizedBox(height: AppSpace.sm),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _handleHideAnswer,
                icon: const Icon(AppIcons.hideSecret, size: 15),
                label: Text(context.l10n.eduSourceHide),
                style: TextButton.styleFrom(foregroundColor: palette.mutedInk),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFooter(BuildContext context, _SourcePaperPalette palette, ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.md),
      child: SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          key: const ValueKey('edu-source-send-board'),
          onPressed: _handleSendToBoard,
          icon: const Icon(AppIcons.write, size: 17),
          label: const Text(
            '白板讲解',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          style: FilledButton.styleFrom(
            backgroundColor: scheme.primary,
            foregroundColor: scheme.onPrimary,
            shape: const SquircleBorder(borderRadius: AppShape.radiusMd),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          ),
        ),
      ),
    );
  }
}

final class _SourcePaperPalette {
  const _SourcePaperPalette({
    required this.deskBg,
    required this.pageBg,
    required this.pageBorder,
    required this.wellBg,
    required this.hairline,
    required this.ink,
    required this.mutedInk,
    required this.accentInk,
    required this.highlightBg,
    required this.highlightInk,
    required this.highlightBannerBg,
    required this.highlightBannerBorder,
    required this.badgeFill,
    required this.badgeBorder,
    required this.badgeInk,
    required this.answerRevealedBg,
  });

  final Color deskBg;
  final Color pageBg;
  final Color pageBorder;
  final Color wellBg;
  final Color hairline;
  final Color ink;
  final Color mutedInk;
  final Color accentInk;
  final Color highlightBg;
  final Color highlightInk;
  final Color highlightBannerBg;
  final Color highlightBannerBorder;
  final Color badgeFill;
  final Color badgeBorder;
  final Color badgeInk;
  final Color answerRevealedBg;

  static _SourcePaperPalette of(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final studio = theme.extension<EduStudioPalette>();
    return _SourcePaperPalette(
      deskBg: studio?.canvas ?? scheme.surface,
      pageBg: studio?.card ?? (isDark ? scheme.surfaceContainer : scheme.surfaceContainerLowest),
      pageBorder: studio?.hairline ?? scheme.outlineVariant,
      wellBg: studio?.surfaceContainer ?? scheme.surfaceContainer,
      hairline: studio?.hairline ?? scheme.outlineVariant,
      ink: studio?.ink ?? scheme.onSurface,
      mutedInk: studio?.inkSecondary ?? scheme.onSurfaceVariant,
      accentInk: isDark ? scheme.primary : scheme.onPrimaryContainer,
      highlightBg: scheme.primaryContainer,
      highlightInk: scheme.onPrimaryContainer,
      highlightBannerBg: scheme.primaryContainer,
      highlightBannerBorder: scheme.outlineVariant,
      badgeFill: studio != null
          ? (studio.isDark ? studio.surfaceContainer : studio.surfaceLow)
          : (isDark ? scheme.surfaceContainer : scheme.surfaceContainerLow),
      badgeBorder: studio?.hairline ?? scheme.outlineVariant,
      badgeInk: studio != null
          ? (studio.isDark ? studio.ink : studio.inkSecondary)
          : (isDark ? scheme.onSurface : scheme.onSurfaceVariant),
      answerRevealedBg: scheme.surfaceContainerLow,
    );
  }
}
