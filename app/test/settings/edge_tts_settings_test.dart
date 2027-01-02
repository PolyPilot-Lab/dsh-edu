// Edge TTS in the voice settings: zero-key default first, all five curated
// voices switchable, offline fallback note, and no overflow on a narrow
// screen at large text.

import 'package:dsh_app/companion/companion_voice.dart';
import 'package:dsh_app/companion/companion_voice_source.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/speech/edge_tts.dart';
import 'package:dsh_app/speech/speech_settings.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/voice_state.dart';
import 'package:dsh_app/ui/companion/companion_voice_page.dart';
import 'package:dsh_app/ui/settings/voice_settings_page.dart';
import 'package:dsh_app/ui/speech/edge_tts_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/composer_fakes.dart' show FakeVoiceBridge;
import '../chat/support/harness.dart';
import '../phone/support.dart' show FixedActiveHost, FixedHosts;

/// Fixed Edge defaults without secure-storage/SharedPreferences round trips.
class _TestSpeechVoice extends SpeechVoiceSettingsController {
  @override
  CompanionVoiceSettings? build() => const CompanionVoiceSettings(source: CompanionVoiceSource.edge);

  @override
  Future<void> update(CompanionVoiceSettings next) async {
    if (ref.mounted) state = next;
  }
}

/// A preview that always fails with [reason], to drive the error copy.
class _FailingSpeaker implements CompanionSpeaker {
  _FailingSpeaker(this.reason);

  final String reason;

  @override
  Future<String?> preview(CompanionVoiceSettings next, String text) async => reason;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pump(
  WidgetTester tester,
  Widget page, {
  Size? size,
  double textScale = 1,
  List<Override> overrides = const [],
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size ?? const Size(390, 2400);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    testApp(
      Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: page,
        ),
      ),
      overrides: [
        operatingSystemProvider.overrideWithValue('android'),
        activeHostProvider.overrideWith(() => FixedActiveHost(HostRef.local)),
        hostsProvider.overrideWith(FixedHosts.new),
        voiceBridgeProvider.overrideWithValue(FakeVoiceBridge()),
        speechVoiceSettingsProvider.overrideWith(() => _TestSpeechVoice()),
        ...overrides,
      ],
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in const ['dev.fluttercommunity.plus/connectivity_status', 'dsh/runtime/events']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
  });
  tearDown(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in const ['dev.fluttercommunity.plus/connectivity_status', 'dsh/runtime/events']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), null);
    }
  });

  testWidgets('voice settings shows the Edge block first with five voices and fallback note', (tester) async {
    await _pump(
      tester,
      const VoiceSettingsPage(),
      overrides: [eduEditionProvider.overrideWithValue(true)],
    );
    final container = ProviderScope.containerOf(tester.element(find.byType(VoiceSettingsPage)));
    await tester.pump();

    expect(find.byKey(const ValueKey('edge-tts-section')), findsOneWidget);
    expect(find.text(EdgeTtsVoiceSection.footerText), findsOneWidget);
    expect(find.textContaining('免填 API Key'), findsOneWidget);
    expect(find.textContaining('自动回退到手机系统朗读'), findsOneWidget);
    for (final voice in edgeTtsVoices) {
      expect(find.byKey(ValueKey('voice-edge-${voice.id}')), findsOneWidget, reason: voice.id);
    }
    // Default voice is listed first with a friendly student label (raw neural IDs hidden in EDU).
    final first = tester.getTopLeft(find.byKey(ValueKey('voice-edge-${edgeTtsVoices.first.id}'))).dy;
    final second = tester.getTopLeft(find.byKey(ValueKey('voice-edge-${edgeTtsVoices[1].id}'))).dy;
    expect(first, lessThan(second));
    expect(find.text('默认 · 中文女声'), findsOneWidget);
    expect(find.textContaining(edgeTtsDefaultVoice), findsNothing);

    expect(container.read(speechVoiceSettingsProvider)?.source, CompanionVoiceSource.edge);
    expect(container.read(speechVoiceSettingsProvider)?.edgeVoice, edgeTtsDefaultVoice);
  });

  testWidgets('non-EDU voice settings keeps raw Edge neural voice IDs', (tester) async {
    await _pump(
      tester,
      const VoiceSettingsPage(),
      overrides: [eduEditionProvider.overrideWithValue(false)],
    );
    expect(find.text('默认 · 免 Key · $edgeTtsDefaultVoice'), findsOneWidget);
  });

  testWidgets('picking another Edge voice saves it', (tester) async {
    await _pump(tester, const VoiceSettingsPage());
    final container = ProviderScope.containerOf(tester.element(find.byType(VoiceSettingsPage)));
    await tester.pump();

    final target = edgeTtsVoices[1].id;
    await tester.ensureVisible(find.byKey(ValueKey('voice-edge-$target')));
    await tester.tap(find.byKey(ValueKey('voice-edge-$target')));
    await tester.pumpAndSettle();
    expect(container.read(speechVoiceSettingsProvider)?.edgeVoice, target);
    expect(container.read(speechVoiceSettingsProvider)?.source, CompanionVoiceSource.edge);
  });

  testWidgets('朗读的声音 page renders the same Edge block', (tester) async {
    await _pump(tester, const CompanionVoicePage(shared: true));
    await tester.pump();

    expect(find.byKey(const ValueKey('edge-tts-section')), findsOneWidget);
    expect(find.text(EdgeTtsVoiceSection.footerText), findsOneWidget);
    for (final voice in edgeTtsVoices) {
      expect(find.byKey(ValueKey('voice-edge-${voice.id}')), findsOneWidget, reason: voice.id);
    }
    final first = tester.getTopLeft(find.byKey(ValueKey('voice-edge-${edgeTtsVoices.first.id}'))).dy;
    final second = tester.getTopLeft(find.byKey(ValueKey('voice-edge-${edgeTtsVoices[1].id}'))).dy;
    expect(first, lessThan(second));
  });

  testWidgets('no overflow on a small screen with large text', (tester) async {
    await _pump(tester, const VoiceSettingsPage(), size: const Size(320, 640), textScale: 1.8);
    await tester.scrollUntilVisible(
      find.byKey(ValueKey('voice-edge-${edgeTtsVoices.last.id}')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('朗读的声音 page no overflow on a small screen with large text', (tester) async {
    await _pump(tester, const CompanionVoicePage(shared: true), size: const Size(320, 640), textScale: 1.8);
    await tester.scrollUntilVisible(
      find.byKey(ValueKey('voice-edge-${edgeTtsVoices.last.id}')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  group('Edge TTS offline failure copy', () {
    const raw =
        'edge-tts SocketException: Failed host lookup: \'speech.platform.bing.com\' '
        '(OS Error: No address associated with hostname, errno = 7)';

    Future<void> tapPreview(WidgetTester tester, String label) async {
      await tester.scrollUntilVisible(find.text(label), 300, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    test('network failures are classified apart from service refusals', () {
      expect(isEdgeTtsNetworkFailure(raw), isTrue);
      expect(isEdgeTtsNetworkFailure('edge-tts timeout'), isTrue);
      expect(isEdgeTtsNetworkFailure('edge-tts premature close'), isTrue);
      expect(isEdgeTtsNetworkFailure('edge-tts WebSocketException: bad'), isTrue);
      expect(isEdgeTtsNetworkFailure('edge-tts empty reply'), isFalse);
      expect(isEdgeTtsNetworkFailure('edge-tts HTTP 429'), isFalse);
      expect(isEdgeTtsNetworkFailure('deepseek network'), isFalse);
      expect(isEdgeTtsNetworkFailure('no-phone-voice'), isFalse);
    });

    testWidgets('DSH-EDU preview shows the friendly offline message instead of the raw exception', (tester) async {
      final zh = lookupL10n(AppLocale.zhCN);
      await _pump(
        tester,
        const CompanionVoicePage(shared: true),
        overrides: [
          eduEditionProvider.overrideWithValue(true),
          speechSpeakerProvider.overrideWithValue(_FailingSpeaker(raw)),
        ],
      );
      await tapPreview(tester, zh.companionVoicePreview);
      expect(find.text(zh.eduEdgeTtsOffline), findsOneWidget);
      expect(find.textContaining('SocketException'), findsNothing);
    });

    testWidgets('upstream preview keeps the raw reason for diagnosis', (tester) async {
      final zh = lookupL10n(AppLocale.zhCN);
      await _pump(
        tester,
        const CompanionVoicePage(shared: true),
        overrides: [
          eduEditionProvider.overrideWithValue(false),
          speechSpeakerProvider.overrideWithValue(_FailingSpeaker(raw)),
        ],
      );
      await tapPreview(tester, zh.companionVoicePreview);
      expect(find.text(zh.eduEdgeTtsOffline), findsNothing);
      expect(find.textContaining('SocketException'), findsOneWidget);
    });
  });
}
