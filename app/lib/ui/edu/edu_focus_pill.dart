// Calm Academic Studio header focus pill and expandable focus + procedural
// ambient soundscape control sheet for DSH-EDU.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../edu/edu_focus_timer.dart';
import '../../speech/edu_ambient_synth.dart';
import '../theme/app_icons.dart';
import '../theme/shapes.dart';
import 'edu_studio_tokens.dart';

/// Stable widget keys for [EduFocusPill] and [EduFocusControlSheet].
abstract final class EduFocusKeys {
  static const pill = Key('edu_focus_pill');
  static const sheet = Key('edu_focus_control_sheet');
  static const dial = Key('edu_focus_dial');
  static const primaryAction = Key('edu_focus_primary_action');
  static const resetAction = Key('edu_focus_reset_action');
  static const skipBreakAction = Key('edu_focus_skip_break_action');
  static const volumeSlider = Key('edu_focus_ambient_volume_slider');
  static const duckSwitch = Key('edu_focus_ambient_duck_switch');
  static const duckActiveBadge = Key('edu_focus_ambient_duck_active_badge');
  static const customMinus = Key('edu_focus_custom_minus');
  static const customPlus = Key('edu_focus_custom_plus');

  static Key presetChip(EduFocusPreset preset) => Key('edu_focus_preset_${preset.name}');
  static Key ambientChip(EduAmbientPreset preset) => Key('edu_focus_ambient_${preset.name}');
}

/// Opens [EduFocusControlSheet] as a calm Academic Studio modal sheet.
Future<void> showEduFocusControlSheet(BuildContext context, {required EduFocusTimerController controller}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: false,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) {
      final media = MediaQuery.sizeOf(sheetContext);
      final maxHeight = media.height * 0.90;
      return Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: media.width >= 700 ? 740 : double.infinity, maxHeight: maxHeight),
          child: EduFocusControlSheet(controller: controller, onClose: () => Navigator.of(sheetContext).maybePop()),
        ),
      );
    },
  );
}

/// Compact Academic Studio header capsule displaying the live tabular focus
/// countdown, calm status dot, and active ambient soundscape indicator.
class EduFocusPill extends StatelessWidget {
  const EduFocusPill({super.key, required this.controller, this.onTap, this.compact = false});

  final EduFocusTimerController controller;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final palette = EduStudioPalette.of(context);
        final statusColor = _statusColor(palette, controller);
        final isActive = controller.isRunning;
        final isDucked = controller.isAmbientDucked;

        final fill = switch (controller.phase) {
          EduFocusPhase.focusing when !controller.isPaused => palette.accentContainer,
          EduFocusPhase.shortBreak when !controller.isPaused => palette.masteryContainer,
          EduFocusPhase.completed => palette.masteryContainer,
          _ when controller.isPaused => palette.amberContainer,
          _ => palette.surfaceLow,
        };
        final foreground = switch (controller.phase) {
          EduFocusPhase.focusing when !controller.isPaused => palette.onAccentContainer,
          EduFocusPhase.shortBreak when !controller.isPaused => palette.onMasteryContainer,
          EduFocusPhase.completed => palette.onMasteryContainer,
          _ when controller.isPaused => palette.onAmberContainer,
          _ => palette.ink,
        };
        final borderColor = isActive ? statusColor.withValues(alpha: 0.42) : palette.hairline;

        return Semantics(
          button: true,
          label:
              '专注计时 ${controller.formattedRemaining}，${controller.isPaused ? '已暂停' : controller.phase.label}'
              '${controller.isAmbientActive ? '，伴读声景 ${controller.ambientPreset.label}' : ''}',
          child: Material(
            key: EduFocusKeys.pill,
            color: fill,
            shape: StadiumBorder(side: BorderSide(color: borderColor, width: 0.9)),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap ?? () => showEduFocusControlSheet(context, controller: controller),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12, vertical: compact ? 5 : 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _CalmStatusDot(color: statusColor, active: isActive, tickParity: controller.remainingSeconds.isOdd),
                    const SizedBox(width: 7),
                    Text(
                      controller.formattedRemaining,
                      maxLines: 1,
                      overflow: TextOverflow.fade,
                      softWrap: false,
                      style: TextStyle(
                        color: foreground,
                        fontSize: compact ? 12.5 : 13.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.2,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (!compact && controller.phase == EduFocusPhase.shortBreak) ...[
                      const SizedBox(width: 6),
                      Text(
                        '休息',
                        style: TextStyle(
                          color: foreground.withValues(alpha: 0.85),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                    if (controller.isAmbientActive) ...[
                      const SizedBox(width: 6),
                      Icon(
                        AppIcons.readAloud,
                        size: compact ? 13 : 14,
                        color: isDucked ? palette.amber : foreground.withValues(alpha: 0.88),
                      ),
                    ],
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

/// Expandable Academic Studio control sheet combining the circular countdown
/// dial, preset selector, procedural ambient soundscape mixer, automatic
/// `-12 dB` teacher-voice ducking control, and daily focus analytics.
class EduFocusControlSheet extends StatelessWidget {
  const EduFocusControlSheet({super.key, required this.controller, this.onClose});

  final EduFocusTimerController controller;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final palette = EduStudioPalette.of(context);
        final stats = controller.stats;

        return Material(
          key: EduFocusKeys.sheet,
          color: palette.card,
          shape: RoundedRectangleBorder(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(AppShape.xl)),
            side: BorderSide(color: palette.hairline, width: 0.9),
          ),
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isWide = constraints.maxWidth >= 620;
              final horizontalPad = constraints.maxWidth < 380 ? 14.0 : 20.0;
              final dialSize = isWide
                  ? 188.0
                  : constraints.maxWidth < 380
                  ? 148.0
                  : 168.0;

              return SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(horizontalPad, 10, horizontalPad, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(color: palette.hairline, borderRadius: BorderRadius.circular(2)),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _buildHeader(context, palette),
                    const SizedBox(height: 14),
                    if (isWide)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 11, child: _buildTimerPanel(context, palette, dialSize)),
                          const SizedBox(width: 16),
                          Expanded(
                            flex: 12,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _buildAmbientPanel(context, palette),
                                const SizedBox(height: 12),
                                _buildStatsStrip(context, palette, stats),
                              ],
                            ),
                          ),
                        ],
                      )
                    else ...[
                      _buildTimerPanel(context, palette, dialSize),
                      const SizedBox(height: 14),
                      _buildAmbientPanel(context, palette),
                      const SizedBox(height: 12),
                      _buildStatsStrip(context, palette, stats),
                    ],
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildHeader(BuildContext context, EduStudioPalette palette) {
    final statusColor = _statusColor(palette, controller);
    final statusLabel = controller.isPaused ? '已暂停' : controller.phase.label;

    return Row(
      children: [
        Icon(AppIcons.commandTimeout, size: 18, color: palette.accent),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '深度专注 · 伴读声景',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: palette.ink, fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: -0.1),
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          decoration: BoxDecoration(
            color: statusColor.withValues(alpha: palette.isDark ? 0.22 : 0.12),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            statusLabel,
            style: TextStyle(color: statusColor, fontSize: 11.5, fontWeight: FontWeight.w600),
          ),
        ),
        if (onClose != null) ...[
          const SizedBox(width: 6),
          IconButton(
            onPressed: onClose,
            tooltip: '收起',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            padding: EdgeInsets.zero,
            icon: Icon(AppIcons.close, size: 16, color: palette.inkSecondary),
          ),
        ],
      ],
    );
  }

  Widget _buildTimerPanel(BuildContext context, EduStudioPalette palette, double dialSize) {
    final arcColor = _statusColor(palette, controller);
    final primaryLabel = switch (controller.phase) {
      EduFocusPhase.idle || EduFocusPhase.completed => '开始专注',
      EduFocusPhase.focusing || EduFocusPhase.shortBreak when controller.isPaused => '继续专注',
      _ => '暂停',
    };
    final primaryIcon = (controller.isRunning) ? AppIcons.pause : AppIcons.play;

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
      decoration: BoxDecoration(
        color: palette.surfaceLow,
        borderRadius: AppShape.radiusLg,
        border: Border.all(color: palette.hairline, width: 0.8),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            key: EduFocusKeys.dial,
            width: dialSize,
            height: dialSize,
            child: CustomPaint(
              painter: _EduFocusDialPainter(
                progress: controller.progress,
                trackColor: palette.hairline,
                tickColor: palette.inkTertiary.withValues(alpha: 0.25),
                arcColor: arcColor,
                dotCenterColor: palette.card,
              ),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        controller.formattedRemaining,
                        maxLines: 1,
                        style: TextStyle(
                          color: palette.ink,
                          fontSize: dialSize < 160 ? 28 : 32,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.5,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        controller.phase == EduFocusPhase.shortBreak
                            ? '短暂休息 · ${controller.currentBreakMinutes}m'
                            : '${controller.currentFocusMinutes}m · ${controller.preset.label}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: palette.inkSecondary, fontSize: 11.5, fontWeight: FontWeight.w500),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        controller.activeSubject,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: palette.inkTertiary, fontSize: 11),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [for (final preset in EduFocusPreset.values) _buildPresetChip(palette, preset)],
          ),
          if (controller.preset == EduFocusPreset.custom) ...[const SizedBox(height: 10), _buildCustomStepper(palette)],
          const SizedBox(height: 14),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                key: EduFocusKeys.primaryAction,
                onPressed: controller.toggleStartPause,
                style: FilledButton.styleFrom(
                  backgroundColor: palette.accent,
                  foregroundColor: palette.onAccent,
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  shape: const StadiumBorder(),
                ),
                icon: Icon(primaryIcon, size: 15),
                label: Text(primaryLabel, style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
              OutlinedButton.icon(
                key: EduFocusKeys.resetAction,
                onPressed: controller.reset,
                style: OutlinedButton.styleFrom(
                  foregroundColor: palette.inkSecondary,
                  side: BorderSide(color: palette.hairline),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  shape: const StadiumBorder(),
                ),
                icon: const Icon(AppIcons.restart, size: 14),
                label: const Text('重置'),
              ),
              if (controller.phase == EduFocusPhase.focusing)
                OutlinedButton(
                  key: EduFocusKeys.skipBreakAction,
                  onPressed: controller.skipToBreak,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: palette.mastery,
                    side: BorderSide(color: palette.mastery.withValues(alpha: 0.45)),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    shape: const StadiumBorder(),
                  ),
                  child: const Text('进入休息'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPresetChip(EduStudioPalette palette, EduFocusPreset preset) {
    final selected = controller.preset == preset;
    return ChoiceChip(
      key: EduFocusKeys.presetChip(preset),
      selected: selected,
      showCheckmark: false,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      labelPadding: const EdgeInsets.symmetric(horizontal: 6),
      backgroundColor: palette.card,
      selectedColor: palette.accentContainer,
      side: BorderSide(color: selected ? palette.accent : palette.hairline, width: selected ? 1.1 : 0.8),
      label: Text(
        preset.shortLabel,
        style: TextStyle(
          color: selected ? palette.onAccentContainer : palette.inkSecondary,
          fontSize: 12.5,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      onSelected: (_) => controller.selectPreset(preset),
    );
  }

  Widget _buildCustomStepper(EduStudioPalette palette) {
    final mins = controller.customFocusMinutes;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: AppShape.radiusMd,
        border: Border.all(color: palette.hairline, width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: EduFocusKeys.customMinus,
            onPressed: mins > EduFocusPreset.minCustomMinutes ? () => controller.setCustomFocusMinutes(mins - 5) : null,
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 28, height: 28),
            padding: EdgeInsets.zero,
            icon: Icon(AppIcons.decrement, size: 15, color: palette.ink),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              '自定义 $mins 分钟',
              style: TextStyle(
                color: palette.ink,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          IconButton(
            key: EduFocusKeys.customPlus,
            onPressed: mins < EduFocusPreset.maxCustomMinutes ? () => controller.setCustomFocusMinutes(mins + 5) : null,
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 28, height: 28),
            padding: EdgeInsets.zero,
            icon: Icon(AppIcons.increment, size: 15, color: palette.ink),
          ),
        ],
      ),
    );
  }

  Widget _buildAmbientPanel(BuildContext context, EduStudioPalette palette) {
    final volumePercent = (controller.ambientVolume * 100).round();
    final effectivePercent = (controller.effectiveAmbientGain * 100).round();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.surfaceLow,
        borderRadius: AppShape.radiusLg,
        border: Border.all(color: palette.hairline, width: 0.8),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                controller.isAmbientActive ? AppIcons.readAloud : AppIcons.audio,
                size: 16,
                color: controller.isAmbientActive ? palette.accent : palette.inkSecondary,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  '伴读声景 · 纯代码实时合成',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: palette.ink, fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
              ),
              Text(
                controller.ambientPreset.isSilent ? '已关闭' : '$volumePercent%',
                style: TextStyle(
                  color: palette.inkSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [for (final preset in EduAmbientPreset.values) _buildAmbientChip(palette, preset)],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(
                controller.ambientPreset.isSilent ? AppIcons.notificationsOff : AppIcons.readAloud,
                size: 15,
                color: palette.inkTertiary,
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    activeTrackColor: palette.accent,
                    inactiveTrackColor: palette.hairline,
                    thumbColor: palette.accent,
                    overlayColor: palette.accent.withValues(alpha: 0.14),
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                  ),
                  child: Slider(
                    key: EduFocusKeys.volumeSlider,
                    value: controller.ambientVolume,
                    onChanged: controller.setAmbientVolume,
                  ),
                ),
              ),
              SizedBox(
                width: 36,
                child: Text(
                  '$volumePercent%',
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    color: palette.inkSecondary,
                    fontSize: 11.5,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: controller.isAmbientDucked ? palette.amberContainer : palette.card,
              borderRadius: AppShape.radiusMd,
              border: Border.all(
                color: controller.isAmbientDucked ? palette.amber.withValues(alpha: 0.5) : palette.hairline,
                width: 0.8,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '老师讲课时自动压低背景音 (-12dB)',
                        style: TextStyle(
                          color: controller.isAmbientDucked ? palette.onAmberContainer : palette.ink,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (controller.isAmbientDucked) ...[
                        const SizedBox(height: 2),
                        Text(
                          '讲课压低中 · 实际输出 $effectivePercent%',
                          key: EduFocusKeys.duckActiveBadge,
                          style: TextStyle(
                            color: palette.onAmberContainer.withValues(alpha: 0.86),
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Switch(
                  key: EduFocusKeys.duckSwitch,
                  value: controller.autoDuckOnTeacherVoice,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onChanged: controller.setAutoDuckOnTeacherVoice,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAmbientChip(EduStudioPalette palette, EduAmbientPreset preset) {
    final selected = controller.ambientPreset == preset;
    return ChoiceChip(
      key: EduFocusKeys.ambientChip(preset),
      selected: selected,
      showCheckmark: false,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      labelPadding: const EdgeInsets.symmetric(horizontal: 6),
      backgroundColor: palette.card,
      selectedColor: palette.accentContainer,
      side: BorderSide(color: selected ? palette.accent : palette.hairline, width: selected ? 1.1 : 0.8),
      label: Text(
        preset.label,
        style: TextStyle(
          color: selected ? palette.onAccentContainer : palette.inkSecondary,
          fontSize: 12.5,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        ),
      ),
      onSelected: (_) => controller.setAmbientPreset(preset),
    );
  }

  Widget _buildStatsStrip(BuildContext context, EduStudioPalette palette, EduFocusStats stats) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: palette.surfaceLow,
        borderRadius: AppShape.radiusMd,
        border: Border.all(color: palette.hairline, width: 0.8),
      ),
      child: Row(
        children: [
          Expanded(
            child: _StatMetricCell(
              palette: palette,
              icon: AppIcons.time,
              label: '今日专注',
              value: '${stats.todayFocusedMinutes} 分钟',
            ),
          ),
          Container(width: 0.8, height: 28, color: palette.hairline),
          Expanded(
            child: _StatMetricCell(
              palette: palette,
              icon: AppIcons.badgeEarned,
              label: '连续专注',
              value: '${stats.streakDays} 天',
            ),
          ),
          Container(width: 0.8, height: 28, color: palette.hairline),
          Expanded(
            child: _StatMetricCell(
              palette: palette,
              icon: AppIcons.completed,
              label: '今日完成',
              value: '${stats.todayCompletedSessions} 轮',
            ),
          ),
        ],
      ),
    );
  }
}

class _StatMetricCell extends StatelessWidget {
  const _StatMetricCell({required this.palette, required this.icon, required this.label, required this.value});

  final EduStudioPalette palette;
  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 12, color: palette.inkTertiary),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: palette.inkTertiary, fontSize: 11),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: palette.ink,
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// Calm breathing status dot that animates softly on each tick while running
/// without creating an infinite animation loop that blocks widget tests.
class _CalmStatusDot extends StatelessWidget {
  const _CalmStatusDot({required this.color, required this.active, required this.tickParity});

  final Color color;
  final bool active;
  final bool tickParity;

  @override
  Widget build(BuildContext context) {
    final haloAlpha = active ? (tickParity ? 0.30 : 0.14) : 0.0;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOut,
      width: 10,
      height: 10,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color.withValues(alpha: haloAlpha),
      ),
      child: Container(
        width: 6,
        height: 6,
        decoration: BoxDecoration(shape: BoxShape.circle, color: color),
      ),
    );
  }
}

/// Circular editorial countdown dial painter with subtle 60-tick bezel and
/// smooth progress arc.
class _EduFocusDialPainter extends CustomPainter {
  const _EduFocusDialPainter({
    required this.progress,
    required this.trackColor,
    required this.tickColor,
    required this.arcColor,
    required this.dotCenterColor,
  });

  final double progress;
  final Color trackColor;
  final Color tickColor;
  final Color arcColor;
  final Color dotCenterColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) / 2) - 8;
    if (radius <= 8) return;

    // Subtle 60-minute study-clock tick marks around the inner bezel.
    final tickPaint = Paint()
      ..color = tickColor
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 60; i++) {
      final isMajor = i % 5 == 0;
      final angle = -math.pi / 2 + (2 * math.pi * i / 60);
      final inner = radius - (isMajor ? 10.5 : 7.5);
      final outer = radius - 4.5;
      final p1 = Offset(center.dx + inner * math.cos(angle), center.dy + inner * math.sin(angle));
      final p2 = Offset(center.dx + outer * math.cos(angle), center.dy + outer * math.sin(angle));
      canvas.drawLine(p1, p2, tickPaint..strokeWidth = isMajor ? 1.3 : 0.85);
    }

    // Quiet circular track.
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5.0;
    canvas.drawCircle(center, radius, trackPaint);

    // Active progress arc.
    final clamped = progress.clamp(0.0, 1.0);
    if (clamped > 0.001) {
      final sweep = 2 * math.pi * clamped;
      final arcPaint = Paint()
        ..color = arcColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5.5
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(Rect.fromCircle(center: center, radius: radius), -math.pi / 2, sweep, false, arcPaint);

      final tipAngle = -math.pi / 2 + sweep;
      final tip = Offset(center.dx + radius * math.cos(tipAngle), center.dy + radius * math.sin(tipAngle));
      canvas.drawCircle(tip, 4.5, Paint()..color = arcColor);
      canvas.drawCircle(tip, 2.0, Paint()..color = dotCenterColor);
    }
  }

  @override
  bool shouldRepaint(_EduFocusDialPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.tickColor != tickColor ||
      oldDelegate.arcColor != arcColor ||
      oldDelegate.dotCenterColor != dotCenterColor;
}

Color _statusColor(EduStudioPalette palette, EduFocusTimerController controller) {
  if (controller.isPaused) return palette.amber;
  return switch (controller.phase) {
    EduFocusPhase.idle => palette.inkTertiary,
    EduFocusPhase.focusing => palette.accent,
    EduFocusPhase.shortBreak => palette.mastery,
    EduFocusPhase.completed => palette.mastery,
  };
}
