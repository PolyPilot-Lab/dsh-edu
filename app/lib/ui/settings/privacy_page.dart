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
import '../common/empty_view.dart';
import '../engine_settings/namespace_copy.dart';
import '../phone/phone_control_screen.dart';
import '../engine_settings/schema_form.dart';
import '../share_code/profile_share_sheet.dart';
import '../share_hosted/hosted_links_tile.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'credential_recovery_dialog.dart';
import 'settings_widgets.dart';
import 'usage_stats_section.dart';

class PrivacyPage extends ConsumerWidget {
  const PrivacyPage({super.key});

  static const logNamespace = 'session-log-deepseek';

  /// Unified student-facing title shared by the Settings hub tile and page bar.
  static String eduTitle(BuildContext context) =>
      Localizations.localeOf(context).languageCode == 'en' ? 'Privacy' : '隐私';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final engine = ref.watch(engineSettingsProvider).value;
    final edu = ref.watch(eduEditionProvider);
    final english = Localizations.localeOf(context).languageCode == 'en';
    final credentialsUnreadable = ref.watch(credentialsUnreadableProvider).value ?? false;
    final hasLogToggle = engine != null && engine.served(logNamespace);
    final hasEduControls = credentialsUnreadable || hasLogToggle;
    return AppPage.list(
      title: edu ? eduTitle(context) : l10n.hubPrivacy,
      children: [
        if (!edu)
          SettingsSection(
            title: l10n.hubPrivacySharing,
            children: [
              const HostedLinksSettingsTile(icon: false),
              SettingsTile(spot: Spots.shareConfig, onTap: () => unawaited(showShareProfileSheet(context))),
            ],
          ),
        if (credentialsUnreadable)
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
        if (hasLogToggle)
          ...schemaFormGroups([
            SchemaFormSection(
              title: l10n.engineGeneralData,
              fields: [
                SchemaFieldSpec(logNamespace, const ['enabled'], copy: copyOf(logNamespace, const ['enabled'])),
              ],
            ),
          ], settings: engine),
        if (edu && !hasEduControls)
          EmptyView(
            key: const ValueKey('edu-privacy-empty'),
            icon: AppIcons.privacy,
            compact: true,
            padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
            title: english ? 'Study data stays on this device' : '学习数据保存在本机',
            message: english
                ? 'No anonymous telemetry is collected. Only messages you send to your model or online narration service leave this device.'
                : '不收集匿名使用统计。除你主动发送给模型或联网朗读服务的内容外，学习账本、白板存档与密钥均保存在本机。',
          )
        else if (edu)
          Padding(
            key: const ValueKey('edu-privacy-footnote'),
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: Text(
              hasLogToggle
                  ? (english
                        ? 'No anonymous usage telemetry is collected. Aside from the option above and content you send to your model or narration service, study records and boards stay on this device.'
                        : '不收集匿名使用统计；除上方开关与你主动发送给模型或朗读服务的内容外，学习账本与白板存档均保存在本机。')
                  : (english
                        ? 'No anonymous usage telemetry is collected. Aside from content you send to your model or narration service, study records and boards stay on this device.'
                        : '不收集匿名使用统计；除你主动发送给模型或朗读服务的内容外，学习账本与白板存档均保存在本机。'),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary, height: 1.55),
            ),
          ),
      ],
    );
  }
}
