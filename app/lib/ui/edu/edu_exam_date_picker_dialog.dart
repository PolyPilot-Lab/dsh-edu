// Academic Studio exam-date picker dialog for DSH-EDU.
// Offers 1-tap quick presets (明天 / 3 天后 / 1 周后 / 2 周后), custom calendar
// selection, and explicit clear, returning normalized `yyyy-MM-dd` ISO strings
// (or empty-string clear sentinel) ready for `EduBookshelfNotifier.setExamDate`.

import 'package:flutter/material.dart';

import '../../edu/edu_fsrs_store.dart' show calendarDaysUntilExam;
import '../common/app_dialog.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_studio_tokens.dart';

/// Returned by [showEduExamDatePickerDialog] when the student taps 「清除考期」.
/// Passing this directly into `EduBookshelfNotifier.setExamDate(id, result)`
/// normalizes to `null` and clears the saved exam date.
const String eduExamDateClearSentinel = '';

/// Formats a local calendar [DateTime] as a normalized `yyyy-MM-dd` ISO date.
String formatEduExamDateIso(DateTime date) {
  final y = date.year.toString().padLeft(4, '0');
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

/// Formats whole calendar [daysUntilExam] into concise Chinese countdown copy.
String formatEduExamCountdownLabel(int? daysUntilExam) => switch (daysUntilExam) {
  null => '未设考期',
  < 0 => '考试已过',
  0 => '今日考试',
  1 => '明天考试',
  final days => '$days 天后考',
};

/// Opens [EduExamDatePickerDialog] and returns:
/// - normalized `'yyyy-MM-dd'` when a date is picked;
/// - [eduExamDateClearSentinel] (`''`) when the student taps 「清除考期」;
/// - `null` when dismissed/cancelled.
Future<String?> showEduExamDatePickerDialog(
  BuildContext context, {
  String? subjectName,
  String? initialExamDateIso,
  DateTime? now,
}) => showAppDialog<String>(
  context: context,
  builder: (dialogContext) => EduExamDatePickerDialog(
    subjectName: subjectName,
    initialExamDateIso: initialExamDateIso,
    now: now,
  ),
);

/// Calm Academic Studio dialog for setting or clearing a subject's exam date.
class EduExamDatePickerDialog extends StatelessWidget {
  const EduExamDatePickerDialog({
    super.key,
    this.subjectName,
    this.initialExamDateIso,
    this.now,
  });

  static const dialogKey = ValueKey<String>('edu_exam_date_picker_dialog');
  static const presetTomorrowKey = ValueKey<String>('edu_exam_date_preset_1d');
  static const preset3DaysKey = ValueKey<String>('edu_exam_date_preset_3d');
  static const preset1WeekKey = ValueKey<String>('edu_exam_date_preset_7d');
  static const preset2WeeksKey = ValueKey<String>('edu_exam_date_preset_14d');
  static const customDateKey = ValueKey<String>('edu_exam_date_custom');
  static const clearDateKey = ValueKey<String>('edu_exam_date_clear');
  static const cancelKey = ValueKey<String>('edu_exam_date_cancel');

  final String? subjectName;
  final String? initialExamDateIso;

  /// Reference clock for computing relative presets; defaults to `DateTime.now()`.
  final DateTime? now;

  DateTime _today(DateTime base) => DateTime(base.year, base.month, base.day);

  DateTime? _parseInitialLocalDate() {
    final raw = initialExamDateIso?.trim();
    if (raw == null || raw.isEmpty) return null;
    if (calendarDaysUntilExam(raw, DateTime.utc(2000, 1, 1)) == null) return null;
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return null;
    final local = parsed.isUtc ? parsed.toLocal() : parsed;
    return DateTime(local.year, local.month, local.day);
  }

  String _shortMonthDay(DateTime date) => '${date.month}月${date.day}日';

  Future<void> _pickCustomDate(BuildContext context, DateTime today) async {
    final firstDate = DateTime(today.year, today.month, today.day);
    final lastDate = DateTime(today.year + 2, today.month, today.day);
    final parsedInitial = _parseInitialLocalDate();
    final DateTime initialDate;
    if (parsedInitial != null && !parsedInitial.isBefore(firstDate) && !parsedInitial.isAfter(lastDate)) {
      initialDate = parsedInitial;
    } else {
      initialDate = DateTime(firstDate.year, firstDate.month, firstDate.day + 7);
    }

    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
      helpText: subjectName != null && subjectName!.trim().isNotEmpty
          ? '选择「${subjectName!.trim()}」考试日期'
          : '选择考试日期',
    );
    if (picked == null || !context.mounted) return;
    Navigator.of(context).pop(formatEduExamDateIso(picked));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = EduStudioPalette.of(context);
    final baseNow = now ?? DateTime.now();
    final today = _today(baseNow);
    final cleanSubject = subjectName?.trim() ?? '';
    final cleanInitial = initialExamDateIso?.trim() ?? '';
    final initialDays = cleanInitial.isEmpty ? null : calendarDaysUntilExam(cleanInitial, baseNow);

    final presets = <({Key key, String label, int days, DateTime date})>[
      (key: presetTomorrowKey, label: '明天', days: 1, date: DateTime(today.year, today.month, today.day + 1)),
      (key: preset3DaysKey, label: '3 天后', days: 3, date: DateTime(today.year, today.month, today.day + 3)),
      (key: preset1WeekKey, label: '1 周后', days: 7, date: DateTime(today.year, today.month, today.day + 7)),
      (key: preset2WeeksKey, label: '2 周后', days: 14, date: DateTime(today.year, today.month, today.day + 14)),
    ];

    return Dialog(
      key: dialogKey,
      backgroundColor: palette.card,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppShape.xl),
        side: BorderSide(color: palette.hairline, width: 0.9),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: palette.accentContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(AppIcons.calendar, size: 17, color: palette.onAccentContainer),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      cleanSubject.isEmpty ? '设置考试日期' : '设置「$cleanSubject」考期',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: palette.ink,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(AppIcons.close, size: 18, color: palette.inkSecondary),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                cleanInitial.isNotEmpty
                    ? '当前考期：$cleanInitial（${formatEduExamCountdownLabel(initialDays)}）· FSRS-5 会按考期测算考前留存并压缩复习节奏'
                    : '设置考期后，遗忘雷达会自动按 R(t_exam) 排序并优先安排临考薄弱考点',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: palette.inkSecondary,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 14),
              LayoutBuilder(
                builder: (context, constraints) {
                  final twoCol = constraints.maxWidth >= 240;
                  final tileWidth = twoCol ? (constraints.maxWidth - 10) / 2 : constraints.maxWidth;
                  return Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final preset in presets)
                        SizedBox(
                          width: tileWidth,
                          child: _ExamPresetTile(
                            key: preset.key,
                            label: preset.label,
                            dateSubtitle: _shortMonthDay(preset.date),
                            selected: cleanInitial == formatEduExamDateIso(preset.date),
                            palette: palette,
                            onTap: () => Navigator.of(context).pop(formatEduExamDateIso(preset.date)),
                          ),
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 12),
              Material(
                color: palette.surfaceLow,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: customDateKey,
                  onTap: () => _pickCustomDate(context, today),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: palette.hairline, width: 0.85),
                    ),
                    child: Row(
                      children: [
                        Icon(AppIcons.today, size: 17, color: palette.accent),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '自选日期',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: palette.ink,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Icon(AppIcons.disclosure, size: 15, color: palette.inkTertiary),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  TextButton.icon(
                    key: clearDateKey,
                    onPressed: () => Navigator.of(context).pop(eduExamDateClearSentinel),
                    icon: Icon(
                      AppIcons.clear,
                      size: 15,
                      color: cleanInitial.isNotEmpty ? palette.teacherRed : palette.inkSecondary,
                    ),
                    label: Text(
                      '清除考期',
                      style: TextStyle(
                        color: cleanInitial.isNotEmpty ? palette.teacherRed : palette.inkSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    key: cancelKey,
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(
                      '取消',
                      style: TextStyle(color: palette.inkSecondary),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExamPresetTile extends StatelessWidget {
  const _ExamPresetTile({
    super.key,
    required this.label,
    required this.dateSubtitle,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final String label;
  final String dateSubtitle;
  final bool selected;
  final EduStudioPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: selected ? palette.accentContainer : palette.surfaceLow,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 54),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? palette.accent : palette.hairline,
              width: selected ? 1.2 : 0.85,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: selected ? palette.onAccentContainer : palette.ink,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (selected) Icon(AppIcons.done, size: 14, color: palette.onAccentContainer),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                dateSubtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: selected ? palette.onAccentContainer.withValues(alpha: 0.82) : palette.inkTertiary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
