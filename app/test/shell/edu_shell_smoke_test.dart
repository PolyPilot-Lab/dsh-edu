import 'package:dsh_app/companion/companion_voice_source.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/speech/edge_tts.dart';
import 'package:dsh_app/speech/speech_settings.dart';
import 'package:dsh_app/state/app_info.dart';
import 'package:dsh_app/state/app_mode_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/onboarding_state.dart';
import 'package:dsh_app/state/slim_mode_state.dart';
import 'package:dsh_app/ui/chat/widgets/whale_tail.dart';
import 'package:dsh_app/ui/onboarding/onboarding_flow.dart';
import 'package:dsh_app/ui/settings/index/spots.dart';
import 'package:dsh_app/ui/shell/root_gate.dart';
import 'package:dsh_app/ui_config/ui_skill.dart';
import 'package:dsh_app/usage/usage_stats.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('DSH-EDU defaults to eduEdition with all 5 non-study SlimFeatures hidden', () async {
    expect(eduEdition, isTrue);
    expect(AppInfo.name, 'DSH-EDU');
    expect(AppInfo.wordmark, 'DSH-EDU');
    expect(AppInfo.projectRepoUrl, 'https://github.com/PolyPilot-Lab/dsh-edu');
    expect(AppInfo.upstreamRepo, 'ccch1mneyyy/dsh-go');

    final container = ProviderContainer();
    addTearDown(container.dispose);

    final initial = container.read(slimModeProvider);
    expect(initial.hidden, containsAll(SlimFeature.values));
    expect(initial.modes, [AppMode.work]);

    await container.read(slimModeProvider.notifier).ready;
    final loaded = container.read(slimModeProvider);
    expect(loaded.hidden, containsAll(SlimFeature.values));
    expect(loaded.modes, [AppMode.work]);

    // Stale empty preference from a prior install cannot re-enable stripped modules in eduEdition.
    SharedPreferences.setMockInitialValues({SlimModeController.key: <String>[]});
    final container2 = ProviderContainer();
    addTearDown(container2.dispose);
    await container2.read(slimModeProvider.notifier).ready;
    expect(container2.read(slimModeProvider).hidden, containsAll(SlimFeature.values));
  });

  test('initialOnboardingStep skips officialChannels, slim, appearance, and access in eduMode', () {
    const readyStatus = RuntimeStatus(
      phase: RuntimePhase.running,
      installedVersion: '1.0',
      bundledVersion: '1.0',
    );
    final stepAfterWelcome = initialOnboardingStep(
      status: readyStatus,
      hasApiKey: true,
      prefs: const OnboardingPrefs(welcomeSeen: true, officialChannelsSeen: false),
      eduMode: true,
    );
    expect(stepAfterWelcome, isNull);

    final slimResume = initialOnboardingStep(
      status: readyStatus,
      hasApiKey: false,
      prefs: const OnboardingPrefs(welcomeSeen: true, officialChannelsSeen: false, setupStep: SetupStep.slim),
      eduMode: true,
    );
    expect(slimResume, OnboardingStep.apiKey);

    final accessResume = initialOnboardingStep(
      status: readyStatus,
      hasApiKey: true,
      prefs: const OnboardingPrefs(welcomeSeen: true, officialChannelsSeen: false, setupStep: SetupStep.access),
      eduMode: true,
    );
    expect(accessResume, isNull);

    final appearanceResume = initialOnboardingStep(
      status: readyStatus,
      hasApiKey: true,
      prefs: const OnboardingPrefs(welcomeSeen: true, officialChannelsSeen: false, setupStep: SetupStep.appearance),
      eduMode: true,
    );
    expect(appearanceResume, isNull);
  });

  test('DSH-EDU titles About and its settings index entry with the EDU name', () {
    final zh = lookupL10n(AppLocale.zhCN);
    final en = lookupL10n(AppLocale.en);
    final about = SettingsIndex.entry(SettingsPageId.about);
    expect(zh.eduAboutTitle, '关于 DSH-EDU');
    expect(en.eduAboutTitle, 'About DSH-EDU');
    expect(about.titleOn(harmony: false, edu: true)(zh), '关于 DSH-EDU');
    expect(about.titleOn(harmony: false, edu: true)(en), 'About DSH-EDU');
    expect(SettingsIndex.path(about, zh, edu: true).last, '关于 DSH-EDU');
    expect(SettingsIndex.path(about, zh).last, '关于 DSH Go');
    expect(zh.eduLocalEnvChooseUseTitle, '想怎么用 DSH-EDU？');
    expect(zh.eduUsageStatsSection, '改进 DSH-EDU');
    // Upstream full edition keeps the original title.
    expect(about.titleOn(harmony: false)(zh), '关于 DSH Go');
  });

  test('DSH-EDU copy replaces the consumer slogan and trimmed companion/voice wording', () {
    final zh = lookupL10n(AppLocale.zhCN);
    final en = lookupL10n(AppLocale.en);
    expect(zh.eduAppSlogan, '先自己想一步，再把真懂带进考场');
    expect(en.eduAppSlogan, 'Think one step first. Carry real mastery into the exam.');
    expect(zh.eduWelcomeTagline, '把防自欺学伴装进口袋');
    expect(en.eduWelcomeTagline, 'Your pocket study companion, built against self-deception');
    expect(zh.eduSpeechReadFooter, '回复下方的朗读键和白板讲题都会用这个声音。');
    expect(en.eduSpeechReadFooter, 'Used by the read-aloud key under replies and whiteboard narration.');
    expect(zh.eduEdgeTtsOffline, contains('连不上微软 Edge 朗读接口'));
    expect(zh.eduEdgeTtsOffline, isNot(contains('SocketException')));
    // Upstream keys stay untouched for eduEdition=false.
    expect(zh.appSlogan, '随时随刻，想go就Go！');
    expect(zh.shellWelcomeMessage, contains('DeepSeek'));
    expect(zh.speechReadFooter, contains('伙伴小屋'));
  });

  test('SpeechVoiceSettingsController defaults to Edge TTS with zero-key Chinese voice', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final settings = await container.read(speechVoiceSettingsProvider.notifier).ready();
    expect(settings.source, CompanionVoiceSource.edge);
    expect(settings.edgeVoice, edgeTtsDefaultVoice);
    expect(settings.configured, isTrue);
  });

  test('UsageStatsState defaults to disabled telemetry and dsh-edu skill bundle loads cleanly', () async {
    const stats = UsageStatsState();
    expect(stats.enabled, isFalse);
    expect(eduSkillName, 'dsh-edu');

    final bundle = await loadUiSkillBundle(null, eduSkillName);
    expect(bundle.name, 'dsh-edu');
    expect(isManagedUiSkill(bundle.skillMd), isTrue);
    expect(bundle.files.keys, containsAll(['SKILL.md', 'scripts/ledger.mjs', 'ui-preset.json']));

    // Edu edition installs dsh-edu and skips companion/pet skills.
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final names = <String>[];
    for (final load in container.read(extraSkillLoadersProvider)) {
      names.add((await load()).name);
    }
    expect(names, contains(eduSkillName));
    expect(names, isNot(contains(companionAdaptSkillName)));
    expect(names, isNot(contains(petThemeSkillName)));

    // Vector activity indicator keeps WhaleSprites.load() non-throwing for test compatibility.
    WhaleSprites.reset();
    final atlas = await WhaleSprites.load();
    expect(atlas.levels.keys, containsAll([1, 2, 3, 4]));
  });
}
