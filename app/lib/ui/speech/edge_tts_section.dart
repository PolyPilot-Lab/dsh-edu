// DSH-EDU Edge TTS block shared by 设置 › 语音 and 朗读的声音: zero API key,
// the five curated neural voices, and the offline/rate-limit fallback note.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../companion/companion_voice_source.dart';
import '../../speech/edge_tts.dart';
import '../../state/edu_edition.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';

(String name, String? description) _splitEdgeVoiceLabel(String label) {
  final zhOpen = label.indexOf('（');
  if (zhOpen > 0 && label.endsWith('）')) {
    return (label.substring(0, zhOpen), label.substring(zhOpen + 1, label.length - 1));
  }
  final enOpen = label.indexOf(' (');
  if (enOpen > 0 && label.endsWith(')')) {
    return (label.substring(0, enOpen), label.substring(enOpen + 2, label.length - 1));
  }
  return (label, null);
}

/// Student-friendly display name & voice description without raw neural IDs.
(String name, String? description) friendlyEdgeVoiceCopy(
  ({String id, String label}) voice, {
  required bool english,
}) {
  final (parsedName, parsedDesc) = _splitEdgeVoiceLabel(voice.label);
  if (!english) {
    final desc = voice.id == 'en-US-AriaNeural' ? '英语女声' : parsedDesc;
    return (parsedName, desc);
  }
  return switch (voice.id) {
    'zh-CN-XiaoxiaoNeural' => ('Xiaoxiao', 'Chinese (Female)'),
    'zh-CN-YunxiNeural' => ('Yunxi', 'Chinese (Male)'),
    'zh-CN-XiaoyiNeural' => ('Xiaoyi', 'Chinese (Female)'),
    'zh-CN-YunjianNeural' => ('Yunjian', 'Chinese (Calm Male)'),
    'en-US-AriaNeural' => ('Aria', 'English (Female)'),
    _ => (parsedName, parsedDesc),
  };
}

class EdgeTtsVoiceSection extends ConsumerWidget {
  const EdgeTtsVoiceSection({
    super.key,
    required this.settings,
    required this.onSelected,
    this.enabled = true,
    this.title,
    this.footer,
    this.spot,
    this.showRawIds,
    this.extraChildren = const [],
  });

  final CompanionVoiceSettings settings;
  final ValueChanged<String> onSelected;
  final bool enabled;
  final String? title;
  final Widget? footer;
  final SettingSpot? spot;

  /// When false, hides raw Microsoft neural voice identifiers (e.g.
  /// `zh-CN-XiaoxiaoNeural`) in favor of friendly human labels. Defaults to
  /// `!eduEditionProvider`.
  final bool? showRawIds;

  /// Optional extra voice rows rendered inside the same card after the five
  /// curated online voices.
  final List<Widget> extraChildren;

  /// Zero-key promise and the system-TTS fallback, shown under the card.
  static const footerText = '免填 API Key、无需注册；依赖微软 Edge 朗读接口，需联网。断网或限流时自动回退到手机系统朗读。';

  Widget _voiceTile(
    int index,
    ({String id, String label}) voice, {
    required bool rawIds,
    required bool english,
    required bool isEdgeActive,
  }) {
    final (friendlyName, friendlyDesc) = friendlyEdgeVoiceCopy(voice, english: english);
    final rowTitle = rawIds ? voice.label : friendlyName;
    final rowSubtitle = rawIds
        ? (index == 0 ? '默认 · 免 Key · ${voice.id}' : voice.id)
        : index == 0
        ? (friendlyDesc == null
              ? (english ? 'Default' : '默认')
              : '${english ? 'Default' : '默认'} · $friendlyDesc')
        : friendlyDesc;
    return SettingsTile(
      key: ValueKey('voice-edge-${voice.id}'),
      title: rowTitle,
      subtitle: rowSubtitle,
      chevron: false,
      trailing: isEdgeActive && settings.edgeVoice == voice.id ? const Icon(AppIcons.selected, size: 20) : null,
      onTap: enabled ? () => onSelected(voice.id) : null,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final edu = ref.watch(eduEditionProvider);
    final rawIds = showRawIds ?? !edu;
    final english = Localizations.localeOf(context).languageCode == 'en';
    final isEdgeActive = settings.source == CompanionVoiceSource.edge;
    final sectionTitle = title ?? (edu ? (english ? 'Reading voice' : '朗读音色') : 'Edge TTS 音色');

    return SettingsSection(
      key: const ValueKey('edge-tts-section'),
      title: sectionTitle,
      spot: spot,
      footer: footer ?? const Text(footerText),
      children: [
        for (final (i, voice) in edgeTtsVoices.indexed)
          _voiceTile(i, voice, rawIds: rawIds, english: english, isEdgeActive: isEdgeActive),
        ...extraChildren,
      ],
    );
  }
}
