// Quiet, human-readable Study Event Pills for DSH-EDU tool invocations.
//
// Detects local study ledger (`ledger.mjs`) and symbolic math verification
// (`verify-math`) tool calls and renders them as calm academic capsules instead
// of noisy developer terminal cards. Raw command/output details remain cleanly
// tucked behind an optional tap-to-expand panel.

import 'dart:convert';

import 'package:flutter/material.dart';

import '../../feel/feel.dart';
import '../common/expand_reveal.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_studio_tokens.dart';

/// Semantic kind of a recognized DSH-EDU study tool invocation.
enum EduStudyEventKind {
  assist,
  view,
  check,
  pass,
  retest,
  missing,
  list,
  verifyMath,
  reset,
}

/// Visual tone for [EduStudyEventPill].
enum EduStudyEventTone {
  /// Calm scholarly slate/teal (read/view/list/running).
  neutral,

  /// Mastery emerald (independent pass, clean self-check, math verified).
  success,

  /// Warm amber (assisted attempt, review needed, missing source).
  warm,

  /// Teacher red / chalk coral (guard blocked, verification mismatch, error).
  alert,
}

/// Parsed, student-friendly representation of a `ledger.mjs` or `verify-math`
/// tool invocation.
@immutable
class EduStudyToolEvent {
  const EduStudyToolEvent({
    required this.kind,
    required this.title,
    this.detail,
    required this.tone,
    required this.running,
    this.failed = false,
    this.itemKey,
    this.rawCommand,
    this.rawOutput,
  });

  final EduStudyEventKind kind;
  final String title;
  final String? detail;
  final EduStudyEventTone tone;
  final bool running;
  final bool failed;
  final String? itemKey;
  final String? rawCommand;
  final String? rawOutput;

  bool get hasExpandableDetails =>
      (detail != null && detail!.trim().isNotEmpty) ||
      (rawCommand != null && rawCommand!.trim().isNotEmpty) ||
      (rawOutput != null && rawOutput!.trim().isNotEmpty);

  @override
  bool operator ==(Object other) =>
      other is EduStudyToolEvent &&
      other.kind == kind &&
      other.title == title &&
      other.detail == detail &&
      other.tone == tone &&
      other.running == running &&
      other.failed == failed &&
      other.itemKey == itemKey &&
      other.rawCommand == rawCommand &&
      other.rawOutput == rawOutput;

  @override
  int get hashCode => Object.hash(kind, title, detail, tone, running, failed, itemKey, rawCommand, rawOutput);

  @override
  String toString() => 'EduStudyToolEvent(kind: $kind, title: $title, tone: $tone, running: $running, failed: $failed)';
}

const Set<String> _shellToolNames = {
  'bash',
  'pwsh',
  'sh',
  'shell',
  'exec',
  'run_command',
  'terminal',
  'cmd',
};

const Set<String> _directVerifyMathTools = {
  'verify-math',
  'verify_math',
  'edu_verify_math',
  'dsh_edu_verify_math',
};

const Set<String> _directLedgerTools = {
  'edu_ledger',
  'dsh_edu_ledger',
  'study_ledger',
};

const Set<String> _fileInspectCommands = {
  'cat',
  'head',
  'tail',
  'less',
  'more',
  'grep',
  'egrep',
  'fgrep',
  'rg',
  'sed',
  'awk',
  'wc',
  'ls',
  'stat',
  'file',
  'rm',
  'mv',
  'cp',
  'chmod',
  'chown',
  'touch',
  'diff',
  'git',
  'vi',
  'vim',
  'nano',
  'code',
};

/// Parses a tool call into a quiet [EduStudyToolEvent] if it invokes the
/// DSH-EDU local study ledger (`ledger.mjs`) or symbolic math verification
/// (`verify-math`), returning `null` for ordinary non-study tool calls so they
/// continue rendering with the standard tool card.
EduStudyToolEvent? parseEduStudyToolEvent({
  required String toolName,
  String? commandOrArgs,
  String? output,
  required bool running,
  bool failed = false,
}) {
  final normalizedTool = toolName.trim().toLowerCase();
  final rawInput = commandOrArgs?.trim();
  final parsedOutput = _tryDecodeJsonMap(output);

  // Direct dedicated tool names (e.g. MCP or native study tools).
  if (_directVerifyMathTools.contains(normalizedTool)) {
    final argMap = _tryDecodeJsonMap(rawInput);
    final opts = <String, String>{
      if (argMap != null)
        for (final entry in argMap.entries)
          if (entry.value != null) entry.key: '${entry.value}',
    };
    return _buildVerifyMathEvent(
      opts: opts,
      positional: const [],
      outputJson: parsedOutput,
      running: running,
      failed: failed,
      rawCommand: rawInput,
      rawOutput: output?.trim(),
    );
  }

  if (_directLedgerTools.contains(normalizedTool)) {
    final argMap = _tryDecodeJsonMap(rawInput);
    final subcommand = (argMap?['command'] ?? argMap?['action'] ?? argMap?['cmd'])?.toString().trim().toLowerCase();
    if (subcommand == null || subcommand.isEmpty) return null;
    final opts = <String, String>{
      if (argMap != null)
        for (final entry in argMap.entries)
          if (entry.value != null) entry.key: '${entry.value}',
    };
    return _buildLedgerEvent(
      subcommand: subcommand,
      opts: opts,
      positional: const [],
      outputJson: parsedOutput,
      running: running,
      failed: failed,
      rawCommand: rawInput,
      rawOutput: output?.trim(),
    );
  }

  // Only inspect shell/exec tool calls for ledger.mjs / verify-math scripts.
  if (!_shellToolNames.contains(normalizedTool)) return null;
  if (rawInput == null || rawInput.isEmpty) return null;

  final command = _extractCommandText(rawInput);
  if (command == null || command.isEmpty) return null;

  final segments = _splitShellSegments(command);
  for (final segment in segments) {
    final tokens = _tokenizeShell(segment);
    if (tokens.isEmpty) continue;

    // Skip leading env assignments (e.g. `DSH_HOME=/root/.dsh node ...`).
    var start = 0;
    while (start < tokens.length && _isEnvAssignment(tokens[start])) {
      start++;
    }
    if (start >= tokens.length) continue;

    final executable = _basename(tokens[start]).toLowerCase();
    if (_fileInspectCommands.contains(executable)) continue;

    // 1. Check for `ledger.mjs` (or `ledger.js`) invocation.
    final ledgerIdx = _findScriptToken(tokens, start, _isLedgerScriptToken);
    if (ledgerIdx != null && ledgerIdx + 1 < tokens.length) {
      final subcommand = tokens[ledgerIdx + 1].trim().toLowerCase();
      final (opts, positional) = _parseCliOptions(tokens.sublist(ledgerIdx + 2));
      final event = _buildLedgerEvent(
        subcommand: subcommand,
        opts: opts,
        positional: positional,
        outputJson: parsedOutput,
        running: running,
        failed: failed,
        rawCommand: command,
        rawOutput: output?.trim(),
      );
      if (event != null) return event;
    }

    // 2. Check for standalone `verify-math` script or CLI invocation.
    final verifyIdx = _findScriptToken(tokens, start, _isVerifyMathToken);
    if (verifyIdx != null) {
      final (opts, positional) = _parseCliOptions(tokens.sublist(verifyIdx + 1));
      return _buildVerifyMathEvent(
        opts: opts,
        positional: positional,
        outputJson: parsedOutput,
        running: running,
        failed: failed,
        rawCommand: command,
        rawOutput: output?.trim(),
      );
    }
  }

  return null;
}

EduStudyToolEvent? _buildLedgerEvent({
  required String subcommand,
  required Map<String, String> opts,
  required List<String> positional,
  required Map<String, Object?>? outputJson,
  required bool running,
  required bool failed,
  required String? rawCommand,
  required String? rawOutput,
}) {
  if (subcommand == 'verify-math' || subcommand == 'verify_math') {
    return _buildVerifyMathEvent(
      opts: opts,
      positional: positional,
      outputJson: outputJson,
      running: running,
      failed: failed,
      rawCommand: rawCommand,
      rawOutput: rawOutput,
    );
  }

  final itemMap = outputJson?['item'] is Map ? outputJson!['item'] as Map : null;
  final key = _firstNonEmpty([
    opts['key'],
    itemMap?['key']?.toString(),
  ]);
  final note = _firstNonEmpty([opts['note'], itemMap?['note']?.toString()]);
  final source = _firstNonEmpty([opts['source'], itemMap?['source']?.toString()]);
  final variantOf = _firstNonEmpty([
    opts['variant-of'],
    opts['variantOf'],
    itemMap?['variantOf']?.toString(),
  ]);
  final structure = _firstNonEmpty([opts['structure'], itemMap?['structure']?.toString()]);
  final subject = _firstNonEmpty([opts['subject']]);
  final itemStatus = itemMap?['status']?.toString().trim().toLowerCase();
  final seenAnswer = itemMap?['seenAnswer'] == true || itemStatus == 'viewed';
  final assisted = itemMap?['assisted'] == true;
  final blocked = outputJson?['blocked']?.toString().trim();
  final isBlocked = !running && blocked != null && blocked.isNotEmpty;
  final blockedTitle = switch (blocked) {
    'not_independent_pass' => '请先独立过关再复测',
    'assisted_attempt' when seenAnswer && assisted => '看过提示和答案后需换题重做',
    'assisted_attempt' when seenAnswer => '看过原页或答案后需换题重做',
    'assisted_attempt' when assisted => '看过提示后需换题重做',
    'assisted_attempt' when itemMap?['assisted'] == false => '这道题需换新题独立重做',
    'assisted_attempt' => '看过提示或答案后需换题重做',
    'same_key_variant' => '变式题号不能与原题相同',
    'used_variant' when itemStatus == 'viewed' || itemStatus == 'missing_source' => '这道变式已有记录，请换题',
    'used_variant' => '这道变式已做过，请换题',
    _ => null,
  };
  final outputOk = outputJson?['ok'];
  final effectiveFailed = !running && (failed || outputOk == false || isBlocked);
  final errorMsg = _firstNonEmpty([outputJson?['message']?.toString(), outputJson?['error']?.toString()]);

  String withKey(String prefix, [String suffix = '']) {
    if (key == null) return '$prefix$suffix';
    return '$prefix · $key$suffix';
  }

  String? joinDetails(List<String?> parts) {
    final clean = parts.whereType<String>().map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    return clean.isEmpty ? null : clean.join(' · ');
  }

  switch (subcommand) {
    case 'assist':
      return EduStudyToolEvent(
        kind: EduStudyEventKind.assist,
        title: running
            ? withKey('正在保存进度')
            : effectiveFailed
            ? withKey('学习记录暂未保存')
            : withKey('◐ 看过提示'),
        detail: effectiveFailed
            ? errorMsg ?? '进度暂时未能保存'
            : joinDetails([
                if (note != null) '备注：$note',
                if (source != null) '出处：$source',
                if (note == null && source == null) '看过提示后，换道新题独立做对就算过关',
              ]),
        tone: running
            ? EduStudyEventTone.neutral
            : effectiveFailed
            ? EduStudyEventTone.alert
            : EduStudyEventTone.warm,
        running: running,
        failed: effectiveFailed,
        itemKey: key,
        rawCommand: rawCommand,
        rawOutput: rawOutput,
      );

    case 'view':
      return EduStudyToolEvent(
        kind: EduStudyEventKind.view,
        title: running
            ? withKey('正在保存进度')
            : effectiveFailed
            ? withKey('学习记录暂未保存')
            : withKey('◐ 已看原页'),
        detail: effectiveFailed
            ? errorMsg ?? '查看记录暂时未能保存'
            : joinDetails([
                if (source != null) '原页：$source',
                if (note != null) '备注：$note',
                if (source == null && note == null) '已看原页或答案，稍后可换新题自测',
              ]),
        tone: running
            ? EduStudyEventTone.neutral
            : effectiveFailed
            ? EduStudyEventTone.alert
            : EduStudyEventTone.neutral,
        running: running,
        failed: effectiveFailed,
        itemKey: key,
        rawCommand: rawCommand,
        rawOutput: rawOutput,
      );

    case 'pass':
      return EduStudyToolEvent(
        kind: EduStudyEventKind.pass,
        title: running
            ? withKey('正在保存结果')
            : effectiveFailed
            ? withKey(blockedTitle ?? '学习记录暂未保存')
            : withKey('✓ 已过关'),
        detail: effectiveFailed
            ? errorMsg ?? '未能保存过关结果'
            : joinDetails([
                if (variantOf != null) '变式过关，已消除原题：$variantOf',
                if (structure != null) '结构：$structure',
                if (note != null) '备注：$note',
              ]),
        tone: running
            ? EduStudyEventTone.neutral
            : effectiveFailed
            ? EduStudyEventTone.alert
            : EduStudyEventTone.success,
        running: running,
        failed: effectiveFailed,
        itemKey: key,
        rawCommand: rawCommand,
        rawOutput: rawOutput,
      );

    case 'check':
    case 'self-check':
      final rawResult = opts['result']?.trim().toLowerCase();
      final mappedResult = switch (rawResult) {
        'ok' => 'self_checked',
        'gap' => 'needs_review',
        _ => rawResult,
      };
      final resolvedStatus = itemStatus ?? mappedResult;

      final String title;
      final EduStudyEventTone tone;
      if (running) {
        title = withKey('正在更新进度');
        tone = EduStudyEventTone.neutral;
      } else if (effectiveFailed) {
        title = withKey(blockedTitle ?? '学习记录暂未保存');
        tone = EduStudyEventTone.alert;
      } else if (resolvedStatus == 'independent_pass') {
        title = withKey('✓ 已过关');
        tone = EduStudyEventTone.success;
      } else if (resolvedStatus == 'self_checked') {
        title = withKey('✓ 已自核');
        tone = EduStudyEventTone.success;
      } else if (resolvedStatus == 'assisted_or_gap') {
        if (seenAnswer && assisted) {
          title = withKey('◐ 看过提示和答案');
        } else if (seenAnswer) {
          title = withKey('◐ 已看原页或答案');
        } else if (assisted) {
          title = withKey('◐ 看过提示');
        } else if (itemMap?['assisted'] == false) {
          title = withKey('◐ 有漏待换题');
        } else {
          title = withKey('◐ 待换题重做');
        }
        tone = EduStudyEventTone.warm;
      } else if (resolvedStatus == 'needs_review') {
        title = withKey('◐ 待复测');
        tone = EduStudyEventTone.warm;
      } else {
        title = withKey('✓ 记录已更新');
        tone = EduStudyEventTone.neutral;
      }

      return EduStudyToolEvent(
        kind: EduStudyEventKind.check,
        title: title,
        detail: effectiveFailed
            ? errorMsg ?? '本次核对结果未能写入学习记录'
            : joinDetails([
                if (variantOf != null) '对应原题：$variantOf',
                if (structure != null) '结构：$structure',
                if (note != null) '备注：$note',
              ]),
        tone: tone,
        running: running,
        failed: effectiveFailed,
        itemKey: key,
        rawCommand: rawCommand,
        rawOutput: rawOutput,
      );

    case 'retest':
      final retestGap = itemStatus == 'needs_review' || itemStatus == 'assisted_or_gap';
      return EduStudyToolEvent(
        kind: EduStudyEventKind.retest,
        title: running
            ? withKey('正在保存复测结果')
            : effectiveFailed
            ? withKey(blockedTitle ?? '复测记录暂未保存')
            : retestGap
            ? withKey('◐ 还有漏点，待巩固')
            : withKey('✓ 复测通过'),
        detail: effectiveFailed
            ? errorMsg ?? '复测结果未能写入学习记录'
            : joinDetails([
                if (variantOf != null) '对应原题：$variantOf',
                if (structure != null) '变式结构：$structure',
                if (note != null) '备注：$note',
              ]),
        tone: running
            ? EduStudyEventTone.neutral
            : effectiveFailed
            ? EduStudyEventTone.alert
            : retestGap
            ? EduStudyEventTone.warm
            : EduStudyEventTone.success,
        running: running,
        failed: effectiveFailed,
        itemKey: key,
        rawCommand: rawCommand,
        rawOutput: rawOutput,
      );

    case 'missing':
      return EduStudyToolEvent(
        kind: EduStudyEventKind.missing,
        title: running
            ? withKey('正在标记缺参考')
            : effectiveFailed
            ? withKey('缺参考记录暂未保存')
            : key == null
            ? '？ 缺少参考 · 留草稿待核对'
            : '？ 缺少参考 · $key · 留草稿待核对',
        detail: effectiveFailed
            ? errorMsg ?? '缺参考状态未能写入学习记录'
            : joinDetails([
                if (note != null) '缺口说明：$note',
                if (source != null) '出处：$source',
                if (note == null && source == null) '暂不判对错，已保留草稿等你补上原页再核对',
              ]),
        tone: running
            ? EduStudyEventTone.neutral
            : effectiveFailed
            ? EduStudyEventTone.alert
            : EduStudyEventTone.warm,
        running: running,
        failed: effectiveFailed,
        itemKey: key,
        rawCommand: rawCommand,
        rawOutput: rawOutput,
      );

    case 'list':
      final pendingOnly = opts.containsKey('pending');
      final rawCount = outputJson?['count'];
      final count = rawCount is num ? rawCount.toInt() : null;
      final scope = subject == null ? '学习记录' : '$subject记录';
      final String title;
      if (running) {
        title = '正在查看$scope';
      } else if (effectiveFailed) {
        title = '读取学习记录失败';
      } else if (pendingOnly) {
        title = count == null ? '已查看待复测清单' : '已查看$scope · $count 题待复测';
      } else {
        title = count == null ? '已查看$scope' : '已查看$scope · 共 $count 题';
      }
      return EduStudyToolEvent(
        kind: EduStudyEventKind.list,
        title: title,
        detail: effectiveFailed
            ? errorMsg ?? '未能读取学习记录'
            : joinDetails([
                if (subject != null) '科目筛选：$subject',
                if (pendingOnly) '仅查看待复测题目',
              ]),
        tone: effectiveFailed ? EduStudyEventTone.alert : EduStudyEventTone.neutral,
        running: running,
        failed: effectiveFailed,
        itemKey: subject,
        rawCommand: rawCommand,
        rawOutput: rawOutput,
      );

    case 'reset':
      return EduStudyToolEvent(
        kind: EduStudyEventKind.reset,
        title: running
            ? '正在清理学习记录'
            : effectiveFailed
            ? '清理学习记录失败'
            : key == null
            ? '已清理学习记录'
            : '已清理学习记录 · $key',
        detail: effectiveFailed ? errorMsg : null,
        tone: effectiveFailed ? EduStudyEventTone.alert : EduStudyEventTone.neutral,
        running: running,
        failed: effectiveFailed,
        itemKey: key,
        rawCommand: rawCommand,
        rawOutput: rawOutput,
      );

    default:
      return null;
  }
}

EduStudyToolEvent _buildVerifyMathEvent({
  required Map<String, String> opts,
  required List<String> positional,
  required Map<String, Object?>? outputJson,
  required bool running,
  required bool failed,
  required String? rawCommand,
  required String? rawOutput,
}) {
  final expr = _firstNonEmpty([
    opts['expr'],
    opts['expression'],
    opts['lhs'],
    opts['formula'],
    if (positional.isNotEmpty) positional.join(' '),
  ]);
  final expected = _firstNonEmpty([opts['expected'], opts['rhs']]);
  final key = _firstNonEmpty([opts['key']]);

  final verifiedFlag = _readBool(outputJson, const ['verified', 'match', 'equal', 'passed', 'equivalent', 'ok']);
  final effectiveFailed = !running && (failed || verifiedFlag == false);
  final summaryFromOutput = _firstNonEmpty([
    outputJson?['summary']?.toString(),
    outputJson?['message']?.toString(),
    outputJson?['error']?.toString(),
    outputJson?['result']?.toString(),
  ]);

  final detailParts = <String>[
    if (key != null) '题目：$key',
    if (expr != null && expected != null) '$expr ≟ $expected' else ?expr,
    ?summaryFromOutput,
  ];

  return EduStudyToolEvent(
    kind: EduStudyEventKind.verifyMath,
    title: running
        ? '正在符号核验'
        : effectiveFailed
        ? '✕ 符号核验未通过'
        : '✓ 符号核验通过',
    detail: detailParts.isEmpty ? null : detailParts.join(' · '),
    tone: running
        ? EduStudyEventTone.neutral
        : effectiveFailed
        ? EduStudyEventTone.alert
        : EduStudyEventTone.success,
    running: running,
    failed: effectiveFailed,
    itemKey: key,
    rawCommand: rawCommand,
    rawOutput: rawOutput,
  );
}

/// Compact, quiet academic capsule for a single DSH-EDU study tool event.
///
/// Displays an editorial icon, a concise Chinese summary, and a subtle status
/// indicator. Tapping expands details only when the student wants to inspect
/// notes or raw ledger/verification output.
class EduStudyEventPill extends StatefulWidget {
  const EduStudyEventPill({
    super.key,
    required this.event,
    this.initiallyExpanded = false,
    this.margin = const EdgeInsets.symmetric(vertical: 4),
  });

  final EduStudyToolEvent event;
  final bool initiallyExpanded;
  final EdgeInsetsGeometry margin;

  @override
  State<EduStudyEventPill> createState() => _EduStudyEventPillState();
}

class _EduStudyEventPillState extends State<EduStudyEventPill> {
  late bool _expanded = widget.initiallyExpanded;

  void _toggle() {
    if (!widget.event.hasExpandableDetails) return;
    Feel.tick();
    setState(() => _expanded = !_expanded);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = EduStudioPalette.of(context);
    final dshColors = theme.extension<DshColors>() ?? (palette.isDark ? DshColors.dark : DshColors.light);
    final event = widget.event;
    final expandable = event.hasExpandableDetails;

    final (dotColor, iconColor, pillFill, pillBorder) = switch (event.tone) {
      EduStudyEventTone.success => (
        palette.mastery,
        palette.isDark ? palette.onMasteryContainer : palette.mastery,
        palette.isDark ? palette.masteryContainer.withValues(alpha: 0.42) : palette.masteryContainer.withValues(alpha: 0.45),
        palette.mastery.withValues(alpha: palette.isDark ? 0.34 : 0.28),
      ),
      EduStudyEventTone.warm => (
        palette.amber,
        palette.isDark ? palette.onAmberContainer : palette.onAmberContainer,
        palette.isDark ? palette.amberContainer.withValues(alpha: 0.40) : palette.amberContainer.withValues(alpha: 0.48),
        palette.amber.withValues(alpha: palette.isDark ? 0.34 : 0.30),
      ),
      EduStudyEventTone.alert => (
        palette.teacherRed,
        palette.isDark ? palette.onTeacherRedContainer : palette.teacherRed,
        palette.isDark
            ? palette.teacherRedContainer.withValues(alpha: 0.44)
            : palette.teacherRedContainer.withValues(alpha: 0.50),
        palette.teacherRed.withValues(alpha: palette.isDark ? 0.38 : 0.32),
      ),
      EduStudyEventTone.neutral => (
        palette.accent,
        palette.isDark ? palette.onAccentContainer : palette.accent,
        palette.isDark ? palette.surfaceContainer : palette.surfaceLow,
        palette.hairline,
      ),
    };

    final icon = _iconFor(event);
    final radius = _expanded ? AppShape.radiusMd : BorderRadius.circular(999);

    return Padding(
      padding: widget.margin,
      child: Semantics(
        button: expandable,
        toggled: expandable ? _expanded : null,
        label: event.title,
        child: AnimatedContainer(
          duration: AppMotion.of(context, AppMotion.quick),
          curve: AppMotion.std,
          decoration: BoxDecoration(
            color: pillFill,
            borderRadius: radius,
            border: Border.all(color: pillBorder, width: 0.75),
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    key: const ValueKey('edu-study-event-pill-header'),
                    onTap: expandable ? _toggle : null,
                    splashFactory: NoSplash.splashFactory,
                    highlightColor: palette.ink.withValues(alpha: 0.04),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(icon, size: 15, color: iconColor),
                          const SizedBox(width: 7),
                          Flexible(
                            child: Text(
                              event.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: (theme.textTheme.labelMedium ?? const TextStyle(fontSize: 12.5)).copyWith(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: palette.ink,
                                height: 1.3,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          _QuietStatusDot(color: dotColor, running: event.running),
                          if (expandable) ...[
                            const SizedBox(width: 4),
                            Icon(
                              _expanded ? AppIcons.collapse : AppIcons.expand,
                              size: 13,
                              color: palette.inkTertiary,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                if (expandable)
                  ExpandReveal(
                    open: _expanded,
                    child: Container(
                      key: const ValueKey('edu-study-event-pill-details'),
                      width: double.infinity,
                      decoration: BoxDecoration(
                        border: Border(top: BorderSide(color: pillBorder, width: 0.6)),
                        color: palette.isDark
                            ? palette.card.withValues(alpha: 0.72)
                            : palette.card.withValues(alpha: 0.80),
                      ),
                      padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (event.detail case final detail? when detail.trim().isNotEmpty)
                            Text(
                              detail,
                              style: (theme.textTheme.bodySmall ?? const TextStyle(fontSize: 12)).copyWith(
                                color: palette.inkSecondary,
                                height: 1.5,
                              ),
                            ),
                          if ((event.rawCommand != null && event.rawCommand!.trim().isNotEmpty) ||
                              (event.rawOutput != null && event.rawOutput!.trim().isNotEmpty)) ...[
                            if (event.detail != null && event.detail!.trim().isNotEmpty) const SizedBox(height: 8),
                            Container(
                              width: double.infinity,
                              constraints: const BoxConstraints(maxHeight: 160),
                              decoration: BoxDecoration(
                                color: dshColors.codeWellBg,
                                borderRadius: AppShape.radiusSm,
                                border: Border.all(color: dshColors.codeWellBorder, width: 0.6),
                              ),
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              child: SingleChildScrollView(
                                child: SelectableText(
                                  [
                                    if (event.rawCommand != null && event.rawCommand!.trim().isNotEmpty)
                                      event.rawCommand!.trim(),
                                    if (event.rawOutput != null && event.rawOutput!.trim().isNotEmpty)
                                      event.rawOutput!.trim(),
                                  ].join('\n\n'),
                                  style: AppType.monoSmall(color: dshColors.codeWellFg),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  IconData _iconFor(EduStudyToolEvent event) {
    if (event.running) return AppIcons.loading;
    if (event.failed) return AppIcons.error;
    return switch (event.kind) {
      EduStudyEventKind.assist => AppIcons.skill,
      EduStudyEventKind.view => AppIcons.preview,
      EduStudyEventKind.check =>
        event.tone == EduStudyEventTone.success ? AppIcons.completed : AppIcons.readText,
      EduStudyEventKind.pass => AppIcons.success,
      EduStudyEventKind.retest => AppIcons.refresh,
      EduStudyEventKind.missing => AppIcons.question,
      EduStudyEventKind.list => AppIcons.todo,
      EduStudyEventKind.verifyMath => AppIcons.verified,
      EduStudyEventKind.reset => AppIcons.clearAll,
    };
  }
}

/// Quiet 6.5dp status dot (adds a soft translucent halo while running without
/// introducing an infinite ticker that would stall widget tests).
class _QuietStatusDot extends StatelessWidget {
  const _QuietStatusDot({required this.color, required this.running});

  final Color color;
  final bool running;

  @override
  Widget build(BuildContext context) {
    final dot = DecoratedBox(
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      child: const SizedBox.square(dimension: 6.5),
    );
    if (!running) return dot;
    return Container(
      width: 12,
      height: 12,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: color.withValues(alpha: 0.22), shape: BoxShape.circle),
      child: dot,
    );
  }
}

// ── Parsing helpers ──────────────────────────────────────────────────────────

Map<String, Object?>? _tryDecodeJsonMap(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (!trimmed.startsWith('{') || !trimmed.endsWith('}')) return null;
  try {
    final decoded = jsonDecode(trimmed);
    return decoded is Map<String, Object?> ? decoded : null;
  } on FormatException {
    return null;
  }
}

String? _extractCommandText(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.startsWith('{')) {
    final map = _tryDecodeJsonMap(trimmed);
    if (map != null) {
      for (final key in const ['command', 'cmd', 'script']) {
        final value = map[key];
        if (value is String && value.trim().isNotEmpty) return value.trim();
      }
      return null;
    }
    // Streaming partial JSON arguments: best-effort extraction of `"command": "..."`.
    final partial = RegExp(r'"(?:command|cmd|script)"\s*:\s*"((?:[^"\\]|\\.)*)').firstMatch(trimmed);
    if (partial != null) {
      return _unescapeJsonString(partial.group(1)!).trim();
    }
  }
  return trimmed;
}

String _unescapeJsonString(String input) {
  if (!input.contains(r'\')) return input;
  return input.replaceAllMapped(RegExp(r'\\(["\\/bfnrt])'), (m) {
    return switch (m.group(1)) {
      'n' => '\n',
      't' => '\t',
      'r' => '\r',
      '"' => '"',
      r'\' => r'\',
      '/' => '/',
      final other => other ?? '',
    };
  });
}

List<String> _splitShellSegments(String command) {
  final segments = <String>[];
  final current = StringBuffer();
  var inSingle = false;
  var inDouble = false;
  var escaped = false;

  for (var i = 0; i < command.length; i++) {
    final ch = command[i];
    if (escaped) {
      current.write(ch);
      escaped = false;
      continue;
    }
    if (ch == r'\' && !inSingle) {
      current.write(ch);
      escaped = true;
      continue;
    }
    if (ch == "'" && !inDouble) {
      inSingle = !inSingle;
      current.write(ch);
      continue;
    }
    if (ch == '"' && !inSingle) {
      inDouble = !inDouble;
      current.write(ch);
      continue;
    }
    if (!inSingle && !inDouble) {
      if (ch == ';' || ch == '\n') {
        segments.add(current.toString());
        current.clear();
        continue;
      }
      if ((ch == '&' || ch == '|') && i + 1 < command.length && command[i + 1] == ch) {
        segments.add(current.toString());
        current.clear();
        i++;
        continue;
      }
    }
    current.write(ch);
  }
  if (current.isNotEmpty) segments.add(current.toString());
  return segments;
}

List<String> _tokenizeShell(String segment) {
  final tokens = <String>[];
  final buf = StringBuffer();
  var inSingle = false;
  var inDouble = false;
  var escaped = false;
  var hasToken = false;

  for (var i = 0; i < segment.length; i++) {
    final ch = segment[i];
    if (escaped) {
      buf.write(ch);
      escaped = false;
      hasToken = true;
      continue;
    }
    if (ch == r'\' && !inSingle) {
      escaped = true;
      hasToken = true;
      continue;
    }
    if (ch == "'" && !inDouble) {
      inSingle = !inSingle;
      hasToken = true;
      continue;
    }
    if (ch == '"' && !inSingle) {
      inDouble = !inDouble;
      hasToken = true;
      continue;
    }
    if (!inSingle && !inDouble && (ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n')) {
      if (hasToken) {
        tokens.add(buf.toString());
        buf.clear();
        hasToken = false;
      }
      continue;
    }
    buf.write(ch);
    hasToken = true;
  }
  if (hasToken) tokens.add(buf.toString());
  return tokens;
}

bool _isEnvAssignment(String token) => RegExp(r'^[A-Za-z_][A-Za-z0-9_]*=').hasMatch(token);

String _basename(String path) {
  final slash = path.lastIndexOf('/');
  final backslash = path.lastIndexOf(r'\');
  final cut = slash > backslash ? slash : backslash;
  return cut >= 0 ? path.substring(cut + 1) : path;
}

int? _findScriptToken(List<String> tokens, int start, bool Function(String) matcher) {
  // Script token is either the command itself or immediately after an interpreter
  // (e.g. `node`, `bun`, `deno`, `python3`, `env node`).
  final limit = tokens.length < start + 5 ? tokens.length : start + 5;
  for (var i = start; i < limit; i++) {
    if (matcher(tokens[i])) return i;
  }
  return null;
}

bool _isLedgerScriptToken(String token) {
  final base = _basename(token).toLowerCase();
  return base == 'ledger.mjs' || base == 'ledger.js';
}

bool _isVerifyMathToken(String token) {
  final base = _basename(token).toLowerCase();
  return base == 'verify-math' ||
      base == 'verify_math' ||
      base == 'verify-math.mjs' ||
      base == 'verify-math.js' ||
      base == 'verify-math.py' ||
      base == 'verify_math.mjs' ||
      base == 'verify_math.js' ||
      base == 'verify_math.py';
}

(Map<String, String>, List<String>) _parseCliOptions(List<String> args) {
  final opts = <String, String>{};
  final positional = <String>[];
  for (var i = 0; i < args.length; i++) {
    final token = args[i];
    if (token.startsWith('--') && token.length > 2) {
      final eq = token.indexOf('=');
      if (eq > 2) {
        final name = token.substring(2, eq).trim();
        final value = token.substring(eq + 1).trim();
        if (name.isNotEmpty) opts[name] = value;
      } else {
        final name = token.substring(2).trim();
        final next = i + 1 < args.length ? args[i + 1] : null;
        if (next != null && !next.startsWith('--')) {
          opts[name] = next.trim();
          i++;
        } else {
          opts[name] = 'true';
        }
      }
    } else if (token.trim().isNotEmpty) {
      positional.add(token.trim());
    }
  }
  return (opts, positional);
}

String? _firstNonEmpty(List<String?> values) {
  for (final value in values) {
    if (value != null && value.trim().isNotEmpty) return value.trim();
  }
  return null;
}

bool? _readBool(Map<String, Object?>? map, List<String> keys) {
  if (map == null) return null;
  for (final key in keys) {
    final value = map[key];
    if (value is bool) return value;
  }
  return null;
}
