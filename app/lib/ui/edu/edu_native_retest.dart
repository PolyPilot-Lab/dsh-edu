import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../edu/edu_bookshelf_store.dart';
import '../../edu/edu_micro_retest_queue.dart';
import '../../edu/edu_pending_retest.dart';
import '../../state/compose_inbox.dart';
import '../../state/edu_host_scope.dart';
import '../../state/sessions_state.dart';
import '../../state/study_ledger_state.dart';
import 'edu_micro_retest_sheet.dart';

/// Keep the caller alive underneath the modal. Closing a phone drawer first
/// would dispose its ref before the learner submits the first answer.
Future<void> showNativeLedgerRetest(
  BuildContext context,
  WidgetRef ref,
  List<StudyLedgerItem> items, {
  DateTime? now,
}) async {
  final origin = ComposeOrigin.capture(ref);
  final host = ref.read(eduHostScopeProvider);
  final shelf = ref.read(eduBookshelfProvider);
  final ledger = ref.read(studyLedgerProvider).asData?.value;
  final when = now ?? DateTime.now();
  final targets = eduRetestTargets(items, when);
  final cards = ledger == null
      ? const <String, EduPendingRetestCard>{}
      : eduPendingRetestCards(bookshelf: shelf, ledger: ledger, targets: targets);
  final queue = EduMicroRetestQueue.buildQueue([for (final entry in cards.values) entry.card], now: when);
  if (queue.isEmpty) {
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('暂无可直接复测的原题'),
        content: const Text('已看过答案的题目需要换题复测。缺少题干或参考答案时，请先补充资料。'),
        actions: [TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('知道了'))],
      ),
    );
    return;
  }

  final writer = ref.read(studyLedgerWriterProvider);
  ModalRoute<dynamic>? sheetRoute;
  bool current() =>
      context.mounted &&
      origin.isCurrent(ref) &&
      host == ref.read(eduHostScopeProvider) &&
      identical(shelf, ref.read(eduBookshelfProvider));
  await showEduMicroRetestSheet(
    context,
    items: queue,
    autoBuildQueue: false,
    now: when,
    wrap: (sheet) => Consumer(
      builder: (route, owner, _) {
        sheetRoute = ModalRoute.of(route);
        owner.watch(eduHostScopeProvider);
        owner.watch(currentSessionProvider);
        owner.watch(eduBookshelfProvider);
        if (current()) return sheet;
        return Material(
          child: Center(
            child: TextButton(onPressed: () => Navigator.of(route).maybePop(), child: const Text('复测来源已变更，点击关闭')),
          ),
        );
      },
    ),
    onRecord: (item, answer, passed) async {
      const stale = '主机、会话或题目已变更，请重新打开复测。';
      if (!current()) return stale;
      final entry = cards[item.id]!;
      if (answer != null && entry.question.checkAnswer(answer) != passed) {
        return entry.question.isChoice ? '请填写选项字母。' : '暂时无法核验，请填写数值、分数或判断结果。';
      }
      final result = await writer.recordPendingRetest(
        original: entry.original,
        passed: passed,
        samePromptKeys: entry.samePromptKeys,
        isCurrent: () => sheetRoute?.isCurrent == true && current(),
        now: now,
      );
      if (!current()) return stale;
      if (result.blocked != null) {
        bumpStudyLedger(ref);
        return stale;
      }
      return result.ok ? null : '复测记录未保存，请重试。';
    },
  );
}
