// DSH-EDU's 隐私与分享 drops the rows that lead to trimmed or consumer-only
// screens: 分享 (my shared links, share configuration), 发送匿名使用统计, and
// the 文字识别 row that opens PhoneControlScreen. Upstream keeps all of them.

import 'package:dsh_app/desktop/platform.dart' show debugDesktop;
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/ui/settings/privacy_page.dart';
import 'package:dsh_app/ui/settings/usage_stats_section.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../engine_settings/support.dart' as engine;

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    debugDesktop = false;
  });
  tearDown(() => debugDesktop = null);

  Future<void> pumpPrivacy(WidgetTester tester, {required bool edu}) => engine.pumpPage(
    tester,
    const PrivacyPage(),
    height: 1600,
    overrides: [
      ...engine.engineOverrides(DshClient.withCarrier(engine.FakeSettingsHost())),
      eduEditionProvider.overrideWithValue(edu),
    ],
  );

  testWidgets('DSH-EDU hides sharing, usage stats, and the OCR row', (tester) async {
    final zh = lookupL10n(AppLocale.zhCN);
    await pumpPrivacy(tester, edu: true);
    expect(find.text(zh.hubPrivacySharing), findsNothing);
    expect(find.text(zh.remoteHostedMyLinks), findsNothing);
    expect(find.text(zh.hubSettingsShareConfig), findsNothing);
    expect(find.byType(UsageStatsSection), findsNothing);
    expect(find.text(zh.usageStatsTitle), findsNothing);
    expect(find.text(zh.eduUsageStatsSection), findsNothing);
    expect(find.text(zh.phoneLocalOcrTitle), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('upstream privacy page keeps sharing, usage stats, and the OCR row', (tester) async {
    final zh = lookupL10n(AppLocale.zhCN);
    await pumpPrivacy(tester, edu: false);
    expect(find.text(zh.hubPrivacySharing), findsOneWidget);
    expect(find.text(zh.remoteHostedMyLinks), findsOneWidget);
    expect(find.text(zh.hubSettingsShareConfig), findsOneWidget);
    expect(find.byType(UsageStatsSection), findsOneWidget);
    expect(find.text(zh.usageStatsTitle), findsOneWidget);
    expect(find.text(zh.phoneLocalOcrTitle), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
