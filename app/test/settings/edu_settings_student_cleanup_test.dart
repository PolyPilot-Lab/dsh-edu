// Student-surface cleanup for DSH-EDU settings (PR Z10):
// 1. SettingsScreen / SettingsOverview hide both developer EngineScreen entries
//    in EDU mode while preserving full Pro/Dev entries when !edu.
// 2. PrivacyPage unifies the hub/page title to 「隐私」/「Privacy」, removes
//    static self-praise cards, and preserves every real interactive toggle/action.
// 3. VoiceSettingsPage & EdgeTtsVoiceSection merge duplicate TTS pickers into
//    one human-friendly selector (no raw Neural IDs) and collapse ASR modes to
//    「自动 / 系统」 in EDU mode while preserving full Pro/Dev controls when !edu.

import 'package:dsh_app/companion/companion_voice_source.dart';
import 'package:dsh_app/desktop/platform.dart' show debugDesktop;
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/speech/edge_tts.dart';
import 'package:dsh_app/speech/speech_settings.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/credential_recovery.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/engine_settings_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/state/voice_settings.dart';
import 'package:dsh_app/state/voice_state.dart';
import 'package:dsh_app/ui/common/overview_card.dart';
import 'package:dsh_app/ui/engine/engine_screen.dart';
import 'package:dsh_app/ui/settings/privacy_page.dart';
import 'package:dsh_app/ui/settings/settings_screen.dart';
import 'package:dsh_app/ui/settings/settings_widgets.dart';
import 'package:dsh_app/ui/settings/voice_settings_page.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/composer_fakes.dart' show FakeVoiceBridge;
import '../chat/support/harness.dart';
import '../engine_settings/support.dart' as engine;
import '../phone/support.dart' show FixedActiveHost, FixedHosts;
import '../shell/golden_harness.dart';

class _TestSpeechVoice extends SpeechVoiceSettingsController {
  _TestSpeechVoice([this.initial = const CompanionVoiceSettings(source: CompanionVoiceSource.edge)]);

  final CompanionVoiceSettings initial;

  @override
  CompanionVoiceSettings? build() => initial;

  @override
  Future<void> update(CompanionVoiceSettings next) async {
    if (ref.mounted) state = next;
  }
}

class _EmptyEngineSettings extends EngineSettingsController {
  @override
  Future<EngineSettings?> build() async => null;
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    debugDesktop = false;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in const ['dev.fluttercommunity.plus/connectivity_status', 'dsh/runtime/events']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
  });
  tearDown(() {
    debugDesktop = null;
    AppLocale.use(AppLocale.zhCN);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in const ['dev.fluttercommunity.plus/connectivity_status', 'dsh/runtime/events']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), null);
    }
  });

  List<Override> baseSettingsOverrides({required bool edu}) => [
    operatingSystemProvider.overrideWithValue('android'),
    activeHostProvider.overrideWith(() => FixedActiveHost(HostRef.local)),
    hostsProvider.overrideWith(FixedHosts.new),
    localRuntimeProvider.overrideWith(
      () => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus)),
    ),
    settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
    voiceBridgeProvider.overrideWithValue(FakeVoiceBridge()),
    eduEditionProvider.overrideWithValue(edu),
  ];

  group('SettingsScreen & SettingsOverview EngineScreen gating', () {
    testWidgets('EDU hides both EngineScreen entries and unifies the Privacy hub title', (tester) async {
      final zh = lookupL10n(AppLocale.zhCN);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 2200);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        goldenApp(
          home: const SettingsScreen(),
          brightness: Brightness.light,
          overrides: [
            ...baseSettingsOverrides(edu: true),
            engineSettingsProvider.overrideWith(_EmptyEngineSettings.new),
          ],
        ),
      );
      await tester.pumpAndSettle();

      // Both EngineScreen entries (OverviewCard footer and hub host/engine section) are hidden.
      expect(find.byType(OverviewFooter), findsNothing);
      expect(find.text('本地学伴引擎'), findsNothing);
      expect(find.text(zh.hubGroupHosts), findsNothing);
      expect(find.text(zh.hubSettingsEngine), findsNothing);
      expect(find.textContaining('DSH 0.2.0'), findsNothing);

      // Hub privacy tile matches PrivacyPage title (「隐私」), not 「隐私与分享」.
      expect(find.text(zh.hubPrivacy), findsNothing);
      expect(find.text('隐私'), findsOneWidget);

      await tester.tap(find.text('隐私'));
      await tester.pumpAndSettle();
      expect(find.byType(PrivacyPage), findsOneWidget);
      expect(find.text('隐私'), findsWidgets);
      expect(find.text('隐私与本机数据'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    for (final brightness in Brightness.values) {
      testWidgets('EDU SettingsScreen renders with zero overflow at 320dp × 1.6 (${brightness.name})', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 844);
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          goldenApp(
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.6)),
                child: const SettingsScreen(),
              ),
            ),
            brightness: brightness,
            overrides: [
              ...baseSettingsOverrides(edu: true),
              engineSettingsProvider.overrideWith(_EmptyEngineSettings.new),
            ],
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(OverviewFooter), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('non-EDU preserves both EngineScreen entries and upstream Privacy title', (tester) async {
      final zh = lookupL10n(AppLocale.zhCN);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 2600);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        goldenApp(
          home: const SettingsScreen(),
          brightness: Brightness.light,
          overrides: baseSettingsOverrides(edu: false),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(OverviewFooter), findsOneWidget);
      expect(find.text(zh.hubGroupHosts), findsOneWidget);
      expect(find.text(zh.hubSettingsEngine), findsOneWidget);
      expect(find.text(zh.hubPrivacy), findsOneWidget);

      // Tapping the OverviewCard engine footer still opens EngineScreen in Pro/Dev mode.
      await tester.tap(find.byType(OverviewFooter));
      await tester.pumpAndSettle();
      expect(find.byType(EngineScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('PrivacyPage cleanup', () {
    Future<void> pumpPrivacy(
      WidgetTester tester, {
      required bool edu,
      bool serveLog = true,
      bool unreadableCredentials = false,
      Brightness brightness = Brightness.light,
      Size size = const Size(390, 1200),
      double textScale = 1,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        testApp(
          Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
              child: const PrivacyPage(),
            ),
          ),
          brightness: brightness,
          overrides: [
            if (serveLog)
              ...engine.engineOverrides(DshClient.withCarrier(engine.FakeSettingsHost()))
            else
              engineSettingsProvider.overrideWith(_EmptyEngineSettings.new),
            credentialsUnreadableProvider.overrideWith((_) async => unreadableCredentials),
            eduEditionProvider.overrideWithValue(edu),
          ],
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('EDU removes static self-praise cards while keeping real interactive controls', (tester) async {
      final zh = lookupL10n(AppLocale.zhCN);
      await pumpPrivacy(tester, edu: true, serveLog: true, unreadableCredentials: true);

      expect(find.text('隐私'), findsWidgets);
      expect(find.text('隐私与本机数据'), findsNothing);
      expect(find.text(zh.hubPrivacy), findsNothing);

      // Static self-praise filler tiles are gone.
      expect(find.text('学习账本与科目书架'), findsNothing);
      expect(find.text('白板板书与手写笔记'), findsNothing);
      expect(find.text('模型密钥与语音配置'), findsNothing);
      expect(find.text('本机学习数据'), findsNothing);

      // Real interactive controls remain intact.
      expect(find.text(zh.harmonyCredentialsClear), findsOneWidget);
      expect(find.text(zh.engineGeneralData), findsOneWidget);
      expect(find.byType(Switch), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-privacy-footnote')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('EDU offline/no-controls state renders a clean empty view without static SettingsTiles', (
      tester,
    ) async {
      await pumpPrivacy(tester, edu: true, serveLog: false, unreadableCredentials: false);

      expect(find.byKey(const ValueKey('edu-privacy-empty')), findsOneWidget);
      expect(find.byType(SettingsTile), findsNothing);
      expect(find.text('学习账本与科目书架'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    for (final brightness in Brightness.values) {
      testWidgets('EDU PrivacyPage has zero overflow at 320dp × 1.8 (${brightness.name})', (tester) async {
        await pumpPrivacy(
          tester,
          edu: true,
          serveLog: true,
          brightness: brightness,
          size: const Size(320, 640),
          textScale: 1.8,
        );
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('VoiceSettingsPage & EdgeTtsVoiceSection EDU cleanup', () {
    Future<ProviderContainer> pumpVoice(
      WidgetTester tester, {
      required bool edu,
      CompanionVoiceSettings initialVoice = const CompanionVoiceSettings(source: CompanionVoiceSource.edge),
      Brightness brightness = Brightness.light,
      Size size = const Size(390, 2200),
      double textScale = 1,
      Locale locale = const Locale('zh', 'CN'),
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      if (locale.languageCode == 'en') AppLocale.use(AppLocale.en);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...baseSettingsOverrides(edu: edu),
            speechVoiceSettingsProvider.overrideWith(() => _TestSpeechVoice(initialVoice)),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: testTheme(Brightness.light),
            darkTheme: testTheme(Brightness.dark),
            themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
            locale: locale,
            supportedLocales: L10n.supportedLocales,
            localizationsDelegates: L10n.localizationsDelegates,
            home: Builder(
              builder: (context) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
                child: const VoiceSettingsPage(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return ProviderScope.containerOf(tester.element(find.byType(VoiceSettingsPage)));
    }

    testWidgets('EDU merges TTS into one friendly picker without raw neural IDs and simplifies ASR to 自动/系统', (
      tester,
    ) async {
      final container = await pumpVoice(tester, edu: true);

      // Single unified TTS selector (no duplicate top speech-voice picker row).
      expect(find.byKey(const ValueKey('edge-tts-section')), findsOneWidget);
      expect(find.byKey(const ValueKey('speech-voice')), findsNothing);
      expect(find.text('Edge TTS 音色'), findsNothing);

      // Friendly human labels shown; zero raw Neural IDs exposed.
      expect(find.text('晓晓'), findsOneWidget);
      expect(find.text('默认 · 中文女声'), findsOneWidget);
      expect(find.text('云希'), findsOneWidget);
      expect(find.text('中文男声'), findsOneWidget);
      expect(find.text('Aria'), findsOneWidget);
      expect(find.text('英语女声'), findsOneWidget);
      for (final voice in edgeTtsVoices) {
        expect(find.textContaining(voice.id), findsNothing, reason: 'Raw ID ${voice.id} must be hidden in EDU');
      }
      expect(find.textContaining('Neural'), findsNothing);

      // Inline system TTS option works inside the same card.
      await tester.tap(find.byKey(const ValueKey('voice-tts-system')));
      await tester.pumpAndSettle();
      expect(container.read(speechVoiceSettingsProvider)?.source, CompanionVoiceSource.system);

      // Tapping a curated voice switches back to Edge TTS with that voice.
      await tester.tap(find.byKey(ValueKey('voice-edge-${edgeTtsVoices[1].id}')));
      await tester.pumpAndSettle();
      expect(container.read(speechVoiceSettingsProvider)?.source, CompanionVoiceSource.edge);
      expect(container.read(speechVoiceSettingsProvider)?.edgeVoice, edgeTtsVoices[1].id);

      // ASR simplified to 自动 / 系统; developer modes & Cloud ASR form hidden.
      expect(find.byKey(const ValueKey('voice-mode-auto')), findsOneWidget);
      expect(find.byKey(const ValueKey('voice-mode-system')), findsOneWidget);
      expect(find.byKey(const ValueKey('voice-mode-deepseek')), findsNothing);
      expect(find.byKey(const ValueKey('voice-mode-engine')), findsNothing);
      expect(find.byKey(const ValueKey('voice-mode-cloud')), findsNothing);
      expect(find.byKey(const ValueKey('voice-cloud-form')), findsNothing);

      // Tapping 系统 persists VoiceMode.system; tapping 自动 persists VoiceMode.auto.
      await tester.tap(find.byKey(const ValueKey('voice-mode-system')));
      await tester.pumpAndSettle();
      expect(container.read(voiceSettingsProvider), VoiceMode.system);

      await tester.tap(find.byKey(const ValueKey('voice-mode-auto')));
      await tester.pumpAndSettle();
      expect(container.read(voiceSettingsProvider), VoiceMode.auto);
      expect(tester.takeException(), isNull);
    });

    testWidgets('EDU maps legacy stored VoiceMode.cloud cleanly to 自动 without showing Cloud ASR form', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({VoiceSettingsController.preferenceKey: 'cloud'});
      await pumpVoice(tester, edu: true);

      expect(find.byKey(const ValueKey('voice-cloud-form')), findsNothing);
      expect(find.byKey(const ValueKey('voice-mode-cloud')), findsNothing);
      expect(find.byKey(const ValueKey('voice-mode-auto')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('EDU English locale displays friendly English voice copy without raw neural IDs', (tester) async {
      await pumpVoice(tester, edu: true, locale: const Locale('en'));

      expect(find.text('Xiaoxiao'), findsOneWidget);
      expect(find.text('Default · Chinese (Female)'), findsOneWidget);
      expect(find.text('English (Female)'), findsOneWidget);
      expect(find.textContaining('Neural'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('non-EDU preserves full Pro/Dev TTS picker, raw neural IDs, and all 5 ASR modes + cloud form', (
      tester,
    ) async {
      await pumpVoice(tester, edu: false);

      expect(find.byKey(const ValueKey('speech-voice')), findsOneWidget);
      expect(find.byKey(const ValueKey('edge-tts-section')), findsOneWidget);
      expect(find.text('默认 · 免 Key · $edgeTtsDefaultVoice'), findsOneWidget);
      for (final mode in VoiceMode.values) {
        expect(find.byKey(ValueKey('voice-mode-${mode.name}')), findsOneWidget);
      }

      await tester.tap(find.byKey(const ValueKey('voice-mode-cloud')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('voice-cloud-form')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    for (final brightness in Brightness.values) {
      testWidgets('EDU VoiceSettingsPage has zero overflow at 320dp × 1.8 (${brightness.name})', (tester) async {
        await pumpVoice(
          tester,
          edu: true,
          brightness: brightness,
          size: const Size(320, 640),
          textScale: 1.8,
        );
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('voice-mode-system')),
          240,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  });
}
