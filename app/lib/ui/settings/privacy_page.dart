// 隐私与分享: what leaves this phone — the links you shared, a configuration
// to share, anonymous usage statistics, and (when the host has it) the chat
// log upload to DeepSeek. On HarmonyOS, while the saved credentials can't be
// read, also the way to clear them.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../desktop/platform.dart';
import '../../l10n/l10n.dart';
import '../../state/credential_recovery.dart';
import '../../state/edu_edition.dart';
import '../../state/engine_settings_state.dart';
import '../engine_settings/namespace_copy.dart';
import '../phone/phone_control_screen.dart';
import '../engine_settings/schema_form.dart';
import '../share_code/profile_share_sheet.dart';
import '../share_hosted/hosted_links_tile.dart';
import '../shell/page_frame.dart';
import 'credential_recovery_dialog.dart';
import 'settings_widgets.dart';
import 'usage_stats_section.dart';

class PrivacyPage extends ConsumerWidget {
  const PrivacyPage({super.key});

  static const logNamespace = 'session-log-deepseek';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final engine = ref.watch(engineSettingsProvider).value;
    final edu = ref.watch(eduEditionProvider);
    final english = Localizations.localeOf(context).languageCode == 'en';
    return AppPage.list(
      title: edu ? (english ? 'Privacy & Local Data' : '隐私与本机数据') : l10n.hubPrivacy,
      children: [
        if (edu)
          SettingsSection(
            title: english ? 'On-device study data' : '本机学习数据',
            footer: Text(
              english
                  ? 'No anonymous telemetry is collected in DSH-EDU. Only prompts you send to your configured model provider and optional online narration text leave this device.'
                  : 'DSH-EDU 不收集匿名遥测。除你主动发送给所选模型服务的内容以及联网朗读文本外，学习账本、白板存档与讲义原页均仅保存在本机。',
            ),
            children: [
              SettingsTile(
                title: english ? 'Study ledger & bookshelf' : '学习账本与科目书架',
                subtitle: english ? 'Stored offline on this device' : '离线保存在本机，可随时查阅或导出',
              ),
              SettingsTile(
                title: english ? 'Whiteboard snapshots & ink' : '白板板书与手写笔记',
                subtitle: english
                    ? 'Kept locally; export Markdown or print sheet anytime'
                    : '离线留存本机，随时支持导出 Markdown 与打印版网页',
              ),
              SettingsTile(
                title: english ? 'Model & voice credentials' : '模型密钥与语音配置',
                subtitle: english
                    ? 'Saved in local secure storage and sent only to your endpoint'
                    : '仅存放在本机安全存储中，直连你配置的服务地址',
              ),
            ],
          ),
        if (!edu)
          SettingsSection(
            title: l10n.hubPrivacySharing,
            children: [
              const HostedLinksSettingsTile(icon: false),
              SettingsTile(spot: Spots.shareConfig, onTap: () => unawaited(showShareProfileSheet(context))),
            ],
          ),
        if (ref.watch(credentialsUnreadableProvider).value ?? false)
          SettingsSection(
            title: l10n.harmonyCredentialsSection,
            children: [
              SettingsTile(
                title: l10n.harmonyCredentialsClear,
                subtitle: l10n.harmonyCredentialsUnreadable,
                danger: true,
                onTap: () => unawaited(confirmCredentialRecovery(context, ref)),
              ),
            ],
          ),
        // DSH-EDU hides the OCR row that would push the trimmed PhoneControlScreen.
        if (!edu) ...[
          const UsageStatsSection(),
          if (!isDesktop)
            SettingsSection(
              title: l10n.phoneLocalOcrTitle,
              footer: Text('${l10n.phoneLocalOcrDisclosure}\n\n${l10n.phoneLocalOcrDetails}'),
              children: [
                ListTile(
                  title: Text(l10n.phoneLocalOcrTitle),
                  onTap: () => unawaited(
                    Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(builder: (_) => const PhoneControlScreen()),
                    ),
                  ),
                ),
              ],
            ),
        ],
        if (engine != null && engine.served(logNamespace))
          ...schemaFormGroups([
            SchemaFormSection(
              title: l10n.engineGeneralData,
              fields: [
                SchemaFieldSpec(logNamespace, const ['enabled'], copy: copyOf(logNamespace, const ['enabled'])),
              ],
            ),
          ], settings: engine),
      ],
    );
  }
}
