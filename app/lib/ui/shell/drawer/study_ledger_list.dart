// DSH-EDU drawer question list: the local study ledger grouped by subject,
// with a per-subject pending count and each question's minimal status mark.
// 「全部原序」 keeps ledger order; 「待独立过」 shows only pending items.

import 'package:flutter/material.dart';

import '../../../feel/feel.dart';
import '../../../state/drawer_view_state.dart';
import '../../../state/study_ledger_state.dart';
import '../../common/empty_view.dart';
import '../../common/pressable.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';

class StudyLedgerList extends StatelessWidget {
  const StudyLedgerList({
    super.key,
    required this.ledger,
    required this.filter,
    required this.onOpen,
  });

  final StudyLedger ledger;
  final DrawerFilter filter;
  final ValueChanged<StudyLedgerItem> onOpen;

  @override
  Widget build(BuildContext context) {
    final pendingOnly = filter == DrawerFilter.pending;
    final groups = <(StudyLedgerSubject, List<StudyLedgerItem>)>[];
    for (final subject in ledger.subjects) {
      final items = pendingOnly ? subject.items.where((item) => item.pending).toList() : subject.items;
      if (items.isEmpty) continue;
      groups.add((subject, items));
    }
    if (groups.isEmpty) {
      return const Padding(
        padding: EdgeInsets.only(top: 56),
        child: EmptyView(
          key: ValueKey('edu-ledger-empty-pending'),
          compact: true,
          icon: AppIcons.success,
          title: '没有待独立过的题',
        ),
      );
    }
    return ListView(
      physics: AppMotion.scrollPhysics(context),
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 16),
      children: [
        for (final (subject, items) in groups) ...[
          _SubjectHeader(subject: subject),
          for (final item in items) _LedgerRow(item: item, onTap: () => onOpen(item)),
        ],
      ],
    );
  }
}

class _SubjectHeader extends StatelessWidget {
  const _SubjectHeader({required this.subject});

  final StudyLedgerSubject subject;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final count = subject.pendingCount;
    return Semantics(
      header: true,
      label: '${subject.name}，$count 题待独立过',
      excludeSemantics: true,
      child: SizedBox(
        height: 40,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: Text(
                  subject.name,
                  key: ValueKey('ledger-subject-${subject.name}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                flex: 2,
                child: Text(
                  '$count 题待独立过',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: AppType.tabular(theme.textTheme.bodySmall!.copyWith(color: colors.textTertiary)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LedgerRow extends StatelessWidget {
  const _LedgerRow({required this.item, required this.onTap});

  final StudyLedgerItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final badge = item.status.badge;
    final tap = feelTap(onTap);
    return Semantics(
      button: true,
      label: '${item.title}，$badge',
      onTap: tap,
      excludeSemantics: true,
      child: Pressable(
        scale: 0.985,
        behavior: HitTestBehavior.translucent,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: ValueKey('ledger-item-${item.key}'),
            onTap: tap,
            customBorder: Squircle.border(AppShape.md),
            child: SizedBox(
              height: 44,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontSize: 15,
                          height: 1.4,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      flex: 2,
                      child: Text(
                        badge,
                        key: ValueKey('ledger-badge-${item.key}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: item.status == StudyItemStatus.independentPass ? colors.success : colors.textTertiary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
