import 'dart:async';

import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/companion/companion_voice.dart';
import 'package:dsh_app/companion/companion_voice_source.dart';
import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/speech/read_aloud.dart';
import 'package:dsh_app/speech/speech_settings.dart';
import 'package:dsh_app/ui/board/edu_board_desktop_voice.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_voice_dock.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../speech/speech_fakes.dart';

class _SystemVoice extends SpeechVoiceSettingsController {
  @override
  CompanionVoiceSettings build() => const CompanionVoiceSettings(source: CompanionVoiceSource.system);

  @override
  Future<CompanionVoiceSettings> ready() async => state!;
}

class _Speaker extends Fake implements CompanionSpeaker {
  final output = StreamController<CompanionVoiceEvent>.broadcast();
  final lines = <String>[];

  @override
  double speechRate = 1.0;

  @override
  set settings(CompanionVoiceSettings value) {}

  @override
  Future<bool> ready(CompanionVoiceSettings next) async => true;

  @override
  Stream<CompanionVoiceEvent> get events => output.stream;

  @override
  void speak(String id, String text, {bool flush = false}) => lines.add(id);

  @override
  void stop() {}

  void emit(CompanionVoiceEventType type) => output.add(CompanionVoiceEvent(type, lines.first));
}

const _board = '''
{
  "id": "voice-checkpoint",
  "title": "暂停与续讲",
  "reveal": "step",
  "columns": [
    {"id": "col", "title": "测试", "steps": [
      {"id": "s1", "kind": "derivation", "title": "先推导", "body": "先写出等式再逐项代入完成推导。", "say": "先推导"},
      {"id": "s2", "kind": "check", "title": "再检验", "body": "请给出检验结果。", "say": "再检验"}
    ]}
  ]
}
''';

Future<_Speaker> _start(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final speaker = _Speaker();
  addTearDown(speaker.output.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        speechVoiceSettingsProvider.overrideWith(_SystemVoice.new),
        speechSpeakerProvider.overrideWithValue(speaker),
      ],
      child: MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('zh'),
        theme: buildLightTheme(),
        home: EduBoardPage(doc: parseEduBoard(_board)!, embedded: true, onQuote: (_) {}),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final container = ProviderScope.containerOf(tester.element(find.byType(EduBoardPage)), listen: false);
  await tester.tap(find.byKey(const ValueKey('edu-board-autoplay')));
  await tester.pump();
  expect(container.read(readAloudProvider).phase, ReadAloudPhase.loading);
  expect(speaker.lines, hasLength(1));
  speaker.emit(CompanionVoiceEventType.start);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 150));
  expect(container.read(readAloudProvider).phase, ReadAloudPhase.playing);
  return speaker;
}

void main() {
  final resume = find.byKey(const ValueKey('edu-board-resume-checkpoint'));
  final second = find.byKey(const ValueKey('board-card-s2'));

  testWidgets('lasso stops a playing utterance, then resumes without waiting for its missing done event', (
    tester,
  ) async {
    final speaker = await _start(tester);
    await tester.tap(find.byKey(const ValueKey('tool-lasso')));
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.byKey(const ValueKey('board-card-s1'))));
    await tester.pumpAndSettle();
    expect(resume, findsOneWidget);
    // A late native callback from the retired utterance cannot release the checkpoint.
    speaker.emit(CompanionVoiceEventType.done);
    await tester.pump(const Duration(seconds: 4));
    expect(second, findsNothing);
    await tester.tap(resume);
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    expect(second, findsOneWidget);
    expect(resume, findsNothing);
    expect(speaker.lines, hasLength(2));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('panning pauses both the lecture and its audio and keeps one checkpoint', (tester) async {
    final speaker = await _start(tester);
    await tester.dragFrom(const Offset(780, 430), const Offset(-120, 40));
    await tester.pump();
    final container = ProviderScope.containerOf(tester.element(find.byType(EduBoardPage)), listen: false);
    expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);
    expect(resume, findsOneWidget);
    speaker.emit(CompanionVoiceEventType.done);
    await tester.pump(const Duration(seconds: 4));
    expect(second, findsNothing);
    await tester.tap(resume);
    await tester.pump();
    expect(resume, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('voice dock notifies the lecture host before stopping its audio', (tester) async {
    debugDesktop = true;
    addTearDown(() => debugDesktop = null);
    final speaker = _Speaker();
    addTearDown(speaker.output.close);
    late ProviderContainer container;
    ReadAloudPhase? phaseAtClaim;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          speechVoiceSettingsProvider.overrideWith(_SystemVoice.new),
          speechSpeakerProvider.overrideWithValue(speaker),
        ],
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('zh'),
          theme: buildLightTheme(),
          home: Scaffold(
            body: EduBoardVoiceDock(
              boardTitle: '讲解',
              contextBuilder: () => '',
              onCues: (_) {},
              conversationFactory: FakeConversation.new,
              desktopSessionFactory: (conversation) => EduDesktopVoiceSession(conversation: conversation),
              onActiveChanged: (active) {
                if (active) phaseAtClaim = container.read(readAloudProvider).phase;
              },
            ),
          ),
        ),
      ),
    );
    container = ProviderScope.containerOf(tester.element(find.byType(EduBoardVoiceDock)), listen: false);
    await container.read(readAloudProvider.notifier).toggle('lecture', '讲解');
    speaker.emit(CompanionVoiceEventType.start);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('edu-board-voice-call')));
    await tester.pump();
    expect(phaseAtClaim, ReadAloudPhase.playing);
    expect(container.read(readAloudProvider).phase, ReadAloudPhase.idle);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final outcome in [
    CompanionVoiceEventType.stopped,
    CompanionVoiceEventType.error,
    CompanionVoiceEventType.done,
  ]) {
    testWidgets('after writing finishes, a speaker ${outcome.name} event has the correct lecture outcome', (
      tester,
    ) async {
      final speaker = await _start(tester);
      await tester.pump(const Duration(seconds: 3));
      expect(second, findsNothing);
      speaker.emit(outcome);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      if (outcome == CompanionVoiceEventType.done) {
        expect(second, findsOneWidget);
        expect(resume, findsNothing);
      } else {
        expect(second, findsNothing);
        expect(resume, findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
