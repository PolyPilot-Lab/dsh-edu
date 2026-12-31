// DSH-EDU Edge TTS block shared by 设置 › 语音 and 朗读的声音: zero API key,
// the five curated neural voices, and the offline/rate-limit fallback note.

import 'package:flutter/material.dart';

import '../../companion/companion_voice_source.dart';
import '../../speech/edge_tts.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';

class EdgeTtsVoiceSection extends StatelessWidget {
  const EdgeTtsVoiceSection({
    super.key,
    required this.settings,
    required this.onSelected,
    this.enabled = true,
  });

  final CompanionVoiceSettings settings;
  final ValueChanged<String> onSelected;
  final bool enabled;

  /// Zero-key promise and the system-TTS fallback, shown under the card.
  static const footerText = '免填 API Key、无需注册；依赖微软 Edge 朗读接口，需联网。断网或限流时自动回退到手机系统朗读。';

  @override
  Widget build(BuildContext context) {
    return SettingsSection(
      key: const ValueKey('edge-tts-section'),
      title: 'Edge TTS 音色',
      footer: const Text(footerText),
      children: [
        for (final (i, voice) in edgeTtsVoices.indexed)
          SettingsTile(
            key: ValueKey('voice-edge-${voice.id}'),
            title: voice.label,
            subtitle: i == 0 ? '默认 · 免 Key · ${voice.id}' : voice.id,
            chevron: false,
            trailing: settings.edgeVoice == voice.id ? const Icon(AppIcons.selected, size: 20) : null,
            onTap: enabled ? () => onSelected(voice.id) : null,
          ),
      ],
    );
  }
}
