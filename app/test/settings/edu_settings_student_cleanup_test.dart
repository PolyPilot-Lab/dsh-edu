// Student-surface cleanup for DSH-EDU settings:
// 1. SettingsScreen, SettingsOverview, SessionsDrawer, HomeShell, and page links
//    hide developer EngineScreen entries in EDU mode while preserving Pro/Dev when !edu.
// 2. PrivacyPage unifies the hub/page title via ARB (eduPrivacyTitle), removes
//    static self-praise cards, and preserves every real interactive toggle/action.
// 3. VoiceSettingsPage & EdgeTtsVoiceSection merge duplicate TTS pickers into
//    one localized selector (no raw Neural IDs) and collapse ASR modes to
//    「自动 / 系统」 in EDU mode while preserving full Pro/Dev controls when !edu.

import 'package:dsh_app/companion/companion_voice_source.dart';
import 'package:dsh_app/desktop/platform.dart' show debugDesktop;
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/links/page_links.dart';
import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/speech/edge_tts.dart';
import 'package:dsh_app/speech/speech_settings.dart';
import 'package:dsh_app/speech/voice_cloud.dart';
import 'package:dsh_app/state/account_state.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/credential_recovery.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/engine_settings_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/state/voice_settings.dart';
import 'package:dsh_app/state/voice_state.dart';
import 'package:dsh_app/ui/chat/voice/chat_voice.dart';
import 'package:dsh_app/ui/chat/voice/voice_bridge.dart';
import 'package:dsh_app/ui/chat/voice/voice_controller.dart';
import 'package:dsh_app/ui/common/overview_card.dart';
import 'package:dsh_app/ui/engine/engine_screen.dart';
import 'package:dsh_app/ui/features/feature_catalog.dart';
import 'package:dsh_app/ui/settings/privacy_page.dart';
import 'package:dsh_app/ui/settings/search/settings_search.dart';
import 'package:dsh_app/ui/settings/search/settings_search_page.dart';
import 'package:dsh_app/ui/settings/settings_screen.dart';
import 'package:dsh_app/ui/settings/settings_widgets.dart';
import 'package:dsh_app/ui/settings/voice_settings_page.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:dsh_app/ui/speech/edge_tts_section.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../account/support.dart' show FixedAccount;
import '../chat/support/composer_fakes.dart' show FakeVoiceBridge;
import '../chat/support/harness.dart';
import '../engine_settings/support.dart' as engine;
import '../phone/support.dart' show FixedActiveHost, FixedHosts;
import '../shell/golden_harness.dart';

class _FixedCloudAsr extends CloudAsrController {
  _FixedCloudAsr(this.initial);

  final CloudAsrSettings initial;

  @override
  CloudAsrSettings build() => initial;

  @override
  Future<CloudAsrSettings> ready() async => initial;
}

class _ChatVoiceHarness extends ConsumerStatefulWidget {
  const _ChatVoiceHarness({required this.onReady});

  final void Function(VoiceInputController controller) onReady;

  @override
  ConsumerState<_ChatVoiceHarness> createState() => _ChatVoiceHarnessState();
}

class _ChatVoiceHarnessState extends ConsumerState<_ChatVoiceHarness> {
  final _input = TextEditingController();
  late final VoiceInputController _voice;

  @override
  void initState() {
    super.initState();
    _voice = chatVoiceInput(ref, _input, () => mounted);
    widget.onReady(_voice);
  }

  @override
  void dispose() {
    _voice.dispose();
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class _TestSpeechVoice extends SpeechVoiceSettingsController {
  _TestSpeechVoice([this.initial = const CompanionVoiceSettings(source: CompanionVoiceSource.edge)]);

  final CompanionVoiceSettings? initial;

  void finishLoading(CompanionVoiceSettings saved) => state = saved;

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

    testWidgets('EDU blocks EngineScreen via IdentityBar tap and dshgo://open/engine page links', (tester) async {
      var localDetailsTaps = 0;
      var settingsTaps = 0;
      const stopped = LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: RuntimePhase.installed));
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: IdentityBar(
              onHost: () {},
              onLocalDetails: () => localDetailsTaps++,
              onFeatures: () {},
              onSettings: () => settingsTaps++,
            ),
          ),
          overrides: [
            ...ChatHarness(connected: false, runtime: () => FakeRuntime(stopped)).overrides,
            eduEditionProvider.overrideWithValue(true),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(appL10n.commonStopped), findsOneWidget);
      await tester.tap(find.text(appL10n.commonStopped));
      await tester.pumpAndSettle();
      expect(localDetailsTaps, 0);
      await tester.tap(find.byIcon(AppIcons.settings));
      await tester.pumpAndSettle();
      expect(settingsTaps, 1);

      for (final os in const ['android', 'ohos']) {
        final eduContainer = ProviderContainer(
          overrides: [
            operatingSystemProvider.overrideWithValue(os),
            androidSystemFeaturesProvider.overrideWithValue(os == 'android'),
            eduEditionProvider.overrideWithValue(true),
          ],
        );
        addTearDown(eduContainer.dispose);
        expect(eduContainer.read(pageLinkResolverProvider)('engine', null), isNull);

        final proContainer = ProviderContainer(
          overrides: [
            operatingSystemProvider.overrideWithValue(os),
            androidSystemFeaturesProvider.overrideWithValue(os == 'android'),
            eduEditionProvider.overrideWithValue(false),
          ],
        );
        addTearDown(proContainer.dispose);
        expect(proContainer.read(pageLinkResolverProvider)('engine', null), isA<EngineScreen>());
      }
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

    testWidgets('EDU PrivacyPage uses ARB English strings and omits log-toggle text when only credentials are unreadable', (
      tester,
    ) async {
      final en = lookupL10n(AppLocale.en);
      AppLocale.use(AppLocale.en);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 1200);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            engineSettingsProvider.overrideWith(_EmptyEngineSettings.new),
            credentialsUnreadableProvider.overrideWith((_) async => true),
            eduEditionProvider.overrideWithValue(true),
          ],
          child: MaterialApp(
            locale: AppLocale.en,
            supportedLocales: L10n.supportedLocales,
            localizationsDelegates: L10n.localizationsDelegates,
            theme: testTheme(Brightness.light),
            home: const PrivacyPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(en.eduPrivacyTitle), findsWidgets);
      expect(find.text(en.eduPrivacyFootnote), findsOneWidget);
      expect(find.text(en.eduPrivacyFootnoteWithLog), findsNothing);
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
      CompanionVoiceSettings? initialVoice = const CompanionVoiceSettings(source: CompanionVoiceSource.edge),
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

    testWidgets('EDU voice choices wait for saved settings and preserve unrelated fields', (tester) async {
      final container = await pumpVoice(tester, edu: true, initialVoice: null);
      final system = find.byKey(const ValueKey('voice-tts-system'));
      final edge = find.byKey(ValueKey('voice-edge-${edgeTtsVoices[1].id}'));
      expect(tester.widget<SettingsTile>(system).onTap, isNull);
      expect(tester.widget<SettingsTile>(edge).onTap, isNull);
      expect(container.read(speechVoiceSettingsProvider), isNull);

      final controller = container.read(speechVoiceSettingsProvider.notifier) as _TestSpeechVoice;
      const saved = CompanionVoiceSettings(customHeaders: 'fixture', presetKeys: {'test': 'fixture'});
      controller.finishLoading(saved);
      await tester.pumpAndSettle();
      for (final choice in [system, edge]) {
        await tester.tap(choice);
        await tester.pumpAndSettle();
        final current = container.read(speechVoiceSettingsProvider)!;
        expect(current.customHeaders, saved.customHeaders);
        expect(current.presetKeys, saved.presetKeys);
      }
      expect(container.read(speechVoiceSettingsProvider)!.edgeVoice, edgeTtsVoices[1].id);
    });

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

      // Inline system TTS option works inside the same card with single-checkmark exclusivity.
      await tester.tap(find.byKey(const ValueKey('voice-tts-system')));
      await tester.pumpAndSettle();
      expect(container.read(speechVoiceSettingsProvider)?.source, CompanionVoiceSource.system);
      expect(find.byIcon(AppIcons.selected), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(const ValueKey('voice-tts-system')), matching: find.byIcon(AppIcons.selected)),
        findsOneWidget,
      );

      // Tapping a curated voice switches back to Edge TTS with that voice and exclusive checkmark.
      await tester.tap(find.byKey(ValueKey('voice-edge-${edgeTtsVoices[1].id}')));
      await tester.pumpAndSettle();
      expect(container.read(speechVoiceSettingsProvider)?.source, CompanionVoiceSource.edge);
      expect(container.read(speechVoiceSettingsProvider)?.edgeVoice, edgeTtsVoices[1].id);
      expect(find.byIcon(AppIcons.selected), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(ValueKey('voice-edge-${edgeTtsVoices[1].id}')),
          matching: find.byIcon(AppIcons.selected),
        ),
        findsOneWidget,
      );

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
      expect(
        find.descendant(of: find.byKey(const ValueKey('voice-mode-auto')), matching: find.byIcon(AppIcons.radioOn)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byKey(const ValueKey('voice-mode-system')), matching: find.byIcon(AppIcons.radioOff)),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('EDU English locale uses ARB copy across picker, speechVoiceLabel, default footer, and custom Edge voice', (
      tester,
    ) async {
      final en = lookupL10n(AppLocale.en);
      expect(
        speechVoiceLabel(en, const CompanionVoiceSettings(source: CompanionVoiceSource.edge), edu: true),
        en.eduEdgeVoiceXiaoxiaoName,
      );
      expect(
        speechVoiceLabel(
          en,
          const CompanionVoiceSettings(source: CompanionVoiceSource.edge, edgeVoice: 'zh-CN-XiaochenNeural'),
          edu: true,
        ),
        en.eduVoiceConfiguredOnline,
      );

      await pumpVoice(
        tester,
        edu: true,
        locale: const Locale('en'),
        initialVoice: const CompanionVoiceSettings(
          source: CompanionVoiceSource.edge,
          edgeVoice: 'zh-CN-XiaochenNeural',
        ),
      );

      expect(find.text(en.eduEdgeVoiceXiaoxiaoName), findsOneWidget);
      expect(find.text('${en.eduVoiceDefault} · ${en.eduEdgeVoiceXiaoxiaoDesc}'), findsOneWidget);
      expect(find.text(en.eduEdgeVoiceAriaDesc), findsOneWidget);
      expect(find.text(en.eduEdgeTtsFooter), findsOneWidget);
      expect(find.byKey(const ValueKey('voice-tts-edge-custom')), findsOneWidget);
      expect(find.byIcon(AppIcons.selected), findsOneWidget);
      expect(find.textContaining('Neural'), findsNothing);

      // Default footer inside EdgeTtsVoiceSection (e.g. CompanionVoicePage) also localizes via ARB.
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [eduEditionProvider.overrideWithValue(true)],
          child: MaterialApp(
            locale: AppLocale.en,
            supportedLocales: L10n.supportedLocales,
            localizationsDelegates: L10n.localizationsDelegates,
            theme: testTheme(Brightness.light),
            home: Scaffold(
              body: EdgeTtsVoiceSection(
                settings: const CompanionVoiceSettings(source: CompanionVoiceSource.edge),
                onSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(en.eduEdgeTtsFooter), findsOneWidget);
      expect(find.text(EdgeTtsVoiceSection.footerText), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('VoiceSettingsTile normalizes legacy cloud mode in EDU and keeps it in non-EDU', (tester) async {
      final zh = lookupL10n(AppLocale.zhCN);
      for (final edu in [true, false]) {
        SharedPreferences.setMockInitialValues({VoiceSettingsController.preferenceKey: 'cloud'});
        await tester.pumpWidget(
          testApp(
            const Scaffold(body: VoiceSettingsTile()),
            overrides: baseSettingsOverrides(edu: edu),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(edu ? zh.voiceModeAuto : zh.voiceModeCloud), findsOneWidget);
      }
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

  group('Runtime ASR normalization in EDU (!remote)', () {
    Future<List<VoiceMode>> startChatDictation(
      WidgetTester tester, {
      required String persistedMode,
      required bool edu,
      HostRef host = HostRef.local,
    }) async {
      SharedPreferences.setMockInitialValues({VoiceSettingsController.preferenceKey: persistedMode});
      final observed = <VoiceMode>[];
      late VoiceInputController controller;
      await tester.pumpWidget(
        testApp(
          _ChatVoiceHarness(onReady: (c) => controller = c),
          overrides: [
            operatingSystemProvider.overrideWithValue('android'),
            activeHostProvider.overrideWith(() => FixedActiveHost(host)),
            hostsProvider.overrideWith(FixedHosts.new),
            localRuntimeProvider.overrideWith(
              () => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus)),
            ),
            settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
            eduEditionProvider.overrideWithValue(edu),
            voiceBridgeProvider.overrideWithValue(
              FakeVoiceBridge(caps: const VoiceCapabilities(recognizer: true, recorder: true)),
            ),
            voiceCloudProvider.overrideWithValue((mode) async {
              observed.add(mode);
              return null;
            }),
          ],
        ),
      );
      await tester.pump();
      await controller.start();
      await controller.cancel();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      return observed;
    }

    for (final legacy in const ['cloud', 'deepseek', 'engine']) {
      testWidgets('chatVoiceInput normalizes persisted "$legacy" to VoiceMode.auto in EDU (!remote)', (tester) async {
        final observed = await startChatDictation(tester, persistedMode: legacy, edu: true);
        expect(observed, [VoiceMode.auto]);
      });
    }

    testWidgets('chatVoiceInput preserves VoiceMode.system in EDU (!remote)', (tester) async {
      final observed = await startChatDictation(tester, persistedMode: 'system', edu: true);
      expect(observed, isEmpty);
    });

    testWidgets('chatVoiceInput preserves raw persisted modes when !edu', (tester) async {
      expect(await startChatDictation(tester, persistedMode: 'cloud', edu: false), [VoiceMode.cloud]);
      expect(await startChatDictation(tester, persistedMode: 'deepseek', edu: false), [VoiceMode.deepseek]);
      expect(await startChatDictation(tester, persistedMode: 'engine', edu: false), isEmpty);
    });

    test('voiceCloudLikelyProvider normalizes legacy modes in EDU (!remote) and keeps raw modes when !edu', () async {
      const configuredCloud = CloudAsrSettings(base: 'https://api.example.com/v1', key: 'sk-test', model: 'whisper-1');

      Future<bool> check({
        required String persistedMode,
        required bool edu,
        HostRef host = HostRef.local,
        String apiKey = '',
        AccountPhase phase = AccountPhase.signedOut,
      }) async {
        SharedPreferences.setMockInitialValues({VoiceSettingsController.preferenceKey: persistedMode});
        final container = ProviderContainer(
          overrides: [
            eduEditionProvider.overrideWithValue(edu),
            activeHostProvider.overrideWith(() => FixedActiveHost(host)),
            hostsProvider.overrideWith(FixedHosts.new),
            settingsProvider.overrideWith(() => FakeSettings(AppSettings(loaded: true, apiKey: apiKey))),
            accountProvider.overrideWith(() => FixedAccount(AccountState(phase: phase))),
            cloudAsrProvider.overrideWith(() => _FixedCloudAsr(configuredCloud)),
          ],
        );
        addTearDown(container.dispose);
        await container.read(voiceSettingsProvider.notifier).ready();
        return container.read(voiceCloudLikelyProvider)();
      }

      // Persisted 'cloud' (configured) without DeepSeek creds: normalized to auto (false) in EDU, true when !edu.
      expect(await check(persistedMode: 'cloud', edu: true), isFalse);
      expect(await check(persistedMode: 'cloud', edu: false), isTrue);

      // Persisted 'deepseek' without creds: normalized to auto (false) in EDU, true when !edu or relay host.
      expect(await check(persistedMode: 'deepseek', edu: true), isFalse);
      expect(await check(persistedMode: 'deepseek', edu: false), isTrue);
      expect(await check(persistedMode: 'deepseek', edu: true, host: const HostRef.relay('pc')), isTrue);

      // Persisted 'engine' with DeepSeek API key: normalized to auto (true) in EDU, false when !edu.
      expect(await check(persistedMode: 'engine', edu: true, apiKey: 'sk-ds'), isTrue);
      expect(await check(persistedMode: 'engine', edu: false, apiKey: 'sk-ds'), isFalse);

      // Persisted 'system' with API key stays system (false) in both EDU and !edu.
      expect(await check(persistedMode: 'system', edu: true, apiKey: 'sk-ds'), isFalse);
      expect(await check(persistedMode: 'system', edu: false, apiKey: 'sk-ds'), isFalse);
    });
  });

  group('SettingsSearchIndex EDU EngineScreen block & Privacy title unification', () {
    final zh = lookupL10n(AppLocale.zhCN);
    final en = lookupL10n(AppLocale.en);

    test('EDU mobile search blocks all EngineScreen spots and unifies Privacy title', () {
      final index = SettingsSearchIndex(
        spots: SettingsIndex.spots,
        features: featureSections,
        zh: zh,
        en: en,
        androidFeatures: true,
        ios: false,
        desktop: false,
        edu: true,
      );

      for (final query in const ['本机引擎', '安全模式', '重置']) {
        final engineHits = [
          for (final hit in index.search(query))
            if (hit.spot?.page == SettingsPageId.engine || hit.spot?.opens == SettingsPageId.engine) hit.spot!.id,
        ];
        expect(engineHits, isEmpty, reason: 'Query "$query" must not surface EngineScreen spots in EDU');
      }

      final privacyHits = index.search('隐私');
      final privacyEntry = privacyHits.where((h) => h.spot == SettingsIndex.entry(SettingsPageId.privacy)).single;
      expect(privacyEntry.spot!.titleOn(harmony: false, edu: true)(zh), '隐私');
      expect(privacyEntry.spot!.titleOn(harmony: false, edu: true)(en), 'Privacy');
      expect(SettingsIndex.path(Spots.chatLogUpload, zh, edu: true), contains('隐私'));
      expect(SettingsIndex.path(Spots.chatLogUpload, zh, edu: true), isNot(contains(zh.hubPrivacy)));
    });

    test('non-EDU mobile search preserves EngineScreen spots and upstream Privacy title', () {
      final index = SettingsSearchIndex(
        spots: SettingsIndex.spots,
        features: featureSections,
        zh: zh,
        en: en,
        androidFeatures: true,
        ios: false,
        desktop: false,
        edu: false,
      );

      for (final query in const ['本机引擎', '安全模式', '重置']) {
        final engineHits = [
          for (final hit in index.search(query))
            if (hit.spot?.page == SettingsPageId.engine || hit.spot?.opens == SettingsPageId.engine) hit.spot!.id,
        ];
        expect(engineHits, isNotEmpty, reason: 'Query "$query" should preserve EngineScreen spots when !edu');
      }

      final privacyHits = index.search('隐私');
      final privacyEntry = privacyHits.where((h) => h.spot == SettingsIndex.entry(SettingsPageId.privacy)).single;
      expect(privacyEntry.spot!.titleOn(harmony: false, edu: false)(zh), zh.hubPrivacy);
    });

    testWidgets('EDU SettingsSearchPage hides both EngineScreen and standalone voiceReading page on !ohos', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        testApp(
          const SettingsSearchPage(),
          overrides: [
            ...baseSettingsOverrides(edu: true),
            androidSystemFeaturesProvider.overrideWithValue(true),
            engineSettingsProvider.overrideWith(_EmptyEngineSettings.new),
          ],
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '朗读');
      await tester.pumpAndSettle();
      expect(find.byWidgetPredicate((w) => w is Text && w.data == zh.speechVoiceTitle), findsNothing);

      await tester.enterText(find.byType(TextField), '本机引擎');
      await tester.pumpAndSettle();
      expect(find.byWidgetPredicate((w) => w is Text && w.data == zh.hubSettingsEngine), findsNothing);
      expect(find.text(zh.searchNoResults), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
