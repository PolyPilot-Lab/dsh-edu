// DSH-EDU Edge TTS block shared by 设置 › 语音 and 朗读的声音: zero API key,
// the five curated neural voices, and the offline/rate-limit fallback note.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../companion/companion_voice_source.dart';
import '../../l10n/l10n.dart';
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

/// Student-friendly localized display name & description without raw neural IDs.
(String name, String? description) friendlyEdgeVoiceCopy(
  L10n l10n,
  ({String id, String label}) voice,
) => switch (voice.id) {
  'zh-CN-XiaoxiaoNeural' => (l10n.eduEdgeVoiceXiaoxiaoName, l10n.eduEdgeVoiceXiaoxiaoDesc),
  'zh-CN-YunxiNeural' => (l10n.eduEdgeVoiceYunxiName, l10n.eduEdgeVoiceYunxiDesc),
  'zh-CN-XiaoyiNeural' => (l10n.eduEdgeVoiceXiaoyiName, l10n.eduEdgeVoiceXiaoyiDesc),
  'zh-CN-YunjianNeural' => (l10n.eduEdgeVoiceYunjianName, l10n.eduEdgeVoiceYunjianDesc),
  'en-US-AriaNeural' => (l10n.eduEdgeVoiceAriaName, l10n.eduEdgeVoiceAriaDesc),
  _ => _splitEdgeVoiceLabel(voice.label),
};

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
    required L10n l10n,
    required bool rawIds,
    required bool isEdgeActive,
  }) {
    final (friendlyName, friendlyDesc) = friendlyEdgeVoiceCopy(l10n, voice);
    final rowTitle = rawIds ? voice.label : friendlyName;
    final rowSubtitle = rawIds
        ? (index == 0 ? '${l10n.eduVoiceDefault} · 免 Key · ${voice.id}' : voice.id)
        : index == 0
        ? (friendlyDesc == null ? l10n.eduVoiceDefault : '${l10n.eduVoiceDefault} · $friendlyDesc')
        : friendlyDesc;
    return SettingsTile(
      key: ValueKey('voice-edge-${voice.id}'),
      title: rowTitle,
      subtitle: rowSubtitle,
      chevron: false,
      trailing: enabled && isEdgeActive && settings.edgeVoice == voice.id
          ? const Icon(AppIcons.selected, size: 20)
          : null,
      onTap: enabled ? () => onSelected(voice.id) : null,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final edu = ref.watch(eduEditionProvider);
    final rawIds = showRawIds ?? !edu;
    final isEdgeActive = settings.source == CompanionVoiceSource.edge;
    final sectionTitle = title ?? (edu ? l10n.eduReadingVoiceSection : 'Edge TTS 音色');

    return SettingsSection(
      key: const ValueKey('edge-tts-section'),
      title: sectionTitle,
      spot: spot,
      footer: footer ?? Text(l10n.eduEdgeTtsFooter),
      children: [
        for (final (i, voice) in edgeTtsVoices.indexed)
          _voiceTile(i, voice, l10n: l10n, rawIds: rawIds, isEdgeActive: isEdgeActive),
        ...extraChildren,
      ],
    );
  }
}
