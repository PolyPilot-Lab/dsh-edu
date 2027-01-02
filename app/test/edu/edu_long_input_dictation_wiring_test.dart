import 'dart:async';

import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/edu/edu_micro_retest_queue.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/voice_state.dart';
import 'package:dsh_app/ui/board/edu_board_followup_box.dart';
import 'package:dsh_app/ui/board/edu_closed_book_gate.dart';
import 'package:dsh_app/ui/chat/voice/voice_bridge.dart';
import 'package:dsh_app/ui/edu/edu_dictation_mic_button.dart';
import 'package:dsh_app/ui/edu/edu_feynman_sheet.dart';
import 'package:dsh_app/ui/edu/edu_micro_retest_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/composer_fakes.dart';
import '../chat/support/harness.dart';

class _GatedPermissionBridge extends FakeVoiceBridge {
  Completer<VoicePermission> permissionGate = Completer<VoicePermission>();

  @override
  Future<VoicePermission> requestPermission() => permissionGate.future;
}

Widget _wrapEduVoiceApp(
  Widget home,
  VoiceBridge bridge, {
  double textScale = 1.0,
}) => ProviderScope(
  overrides: [
    ...ChatHarness(connected: false).overrides,
    voiceBridgeProvider.overrideWithValue(bridge),
  ],
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: testTheme(Brightness.light),
    locale: const Locale('zh', 'CN'),
    supportedLocales: L10n.supportedLocales,
    localizationsDelegates: L10n.localizationsDelegates,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: home,
  ),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    EduDictationArbiter.resetForTest();
  });
  tearDown(EduDictationArbiter.resetForTest);

  testWidgets(
    'EduFeynmanSheet wires production dictation, guards submit/report/starters, discards partial on checkpoint switch, and persists final draft',
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(800, 900);
      addTearDown(tester.view.reset);

      final bridge = FakeVoiceBridge();
      const step1 = EduBoardStep(
        id: 's1',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.concept,
        title: '定义域前提',
        body: '先检查函数在切点附近是否有定义且连续。',
      );
      const step2 = EduBoardStep(
        id: 's2',
        columnIndex: 0,
        order: 1,
        kind: EduStepKind.derivation,
        title: '差商求极限',
        body: '展开差商分子并消去增量 h。',
      );
      const doc = EduBoardDoc(
        id: 'b-feynman',
        title: '导数定义与极限',
        subject: '高等数学',
        columns: [
          EduBoardColumn(id: 'c1', title: '主线', steps: [step1, step2]),
        ],
        steps: [step1, step2],
      );

      await tester.pumpWidget(_wrapEduVoiceApp(const Scaffold(body: EduFeynmanSheet(boardDoc: doc)), bridge));
      await pumpFrames(tester);

      final inputFinder = find.byKey(const Key('feynman_explanation_input'));
      await tester.enterText(inputFinder, '先看定义域');
      await pumpFrames(tester);

      expect(find.byKey(EduDictationMicButton.micButtonKey), findsOneWidget);
      await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
      await pumpFrames(tester);

      bridge.emit(const VoicePartial('口误片段'));
      await pumpFrames(tester);

      final field = tester.widget<TextField>(inputFinder);
      expect(field.controller?.text, '先看定义域口误片段');
      expect(find.text('9 字'), findsOneWidget);

      // Submit and starter chips are guarded while dictation is active.
      await tester.tap(find.byKey(const Key('feynman_evaluate_button')));
      await pumpFrames(tester);
      expect(find.byKey(const Key('feynman_diagnostic_card')), findsNothing);

      await tester.tap(find.text(kEduFeynmanStarters.first.chipLabel));
      await pumpFrames(tester);
      expect(field.controller?.text, '先看定义域口误片段');

      // Switching checkpoints mid-partial cancels dictation and discards uncommitted partial from s1's draft.
      await tester.tap(find.textContaining('差商求极限').first);
      await pumpFrames(tester);
      expect(find.byKey(EduDictationMicButton.activeBarKey), findsNothing);
      expect(field.controller?.text, isEmpty);
      bridge.emit(const VoiceFinal('迟到语音不应落入第二关'));
      await pumpFrames(tester);
      expect(field.controller?.text, isEmpty);

      // Returning to s1 restores only confirmed text ('先看定义域'), not '口误片段'.
      await tester.tap(find.textContaining('定义域前提').first);
      await pumpFrames(tester);
      expect(field.controller?.text, '先看定义域');

      // Finalized dictation on s1 persists across s1 -> s2 -> s1 via _drafts.
      await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
      await pumpFrames(tester);
      bridge.emit(const VoicePartial('，再求极限'));
      await pumpFrames(tester);
      await tester.tap(find.byKey(EduDictationMicButton.stopButtonKey));
      await pumpFrames(tester);
      bridge.emit(const VoiceFinal('，再求左右极限。'));
      await pumpFrames(tester);
      expect(field.controller?.text, '先看定义域，再求左右极限。');
      expect(find.text('13 字'), findsOneWidget);

      await tester.tap(find.textContaining('差商求极限').first);
      await pumpFrames(tester);
      expect(field.controller?.text, isEmpty);
      await tester.tap(find.textContaining('定义域前提').first);
      await pumpFrames(tester);
      expect(field.controller?.text, '先看定义域，再求左右极限。');

      // Evaluate s1 so the top '总评' chip becomes enabled, then verify _openReport is blocked while dictating.
      await tester.tap(find.byKey(const Key('feynman_evaluate_button')));
      await pumpFrames(tester);
      expect(find.byKey(const Key('feynman_diagnostic_card')), findsOneWidget);

      await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
      await pumpFrames(tester);
      bridge.emit(const VoicePartial('补充说明'));
      await pumpFrames(tester);
      await tester.tap(find.textContaining('总评 ('));
      await pumpFrames(tester);
      expect(find.byKey(const Key('feynman_final_report')), findsNothing);

      // Once dictation cancels, the enabled '总评' chip opens the report cleanly.
      await tester.tap(find.byKey(EduDictationMicButton.cancelButtonKey));
      await pumpFrames(tester);
      await tester.tap(find.textContaining('总评 ('));
      await pumpFrames(tester);
      expect(find.byKey(const Key('feynman_final_report')), findsOneWidget);
    },
  );

  testWidgets('EduBoardFollowUpBox wires production dictation beside 开讲 and submits spoken question', (tester) async {
    final bridge = FakeVoiceBridge();
    String? submitted;

    await tester.pumpWidget(
      _wrapEduVoiceApp(
        Scaffold(
          body: Center(
            child: EduBoardFollowUpBox(
              steps: const [
                EduBoardStep(
                  id: 's1',
                  columnIndex: 0,
                  order: 0,
                  kind: EduStepKind.derivation,
                  title: '点斜式化简',
                  body: '代入切点坐标。',
                ),
              ],
              bg: const Color(0xFF172A24),
              border: const Color(0xFF2D4C41),
              fg: const Color(0xFFECF4EF),
              subFg: const Color(0xFF8CAE9E),
              accent: const Color(0xFF7CD9A6),
              accentFg: const Color(0xFF0E221A),
              chalk: true,
              onSubmit: (q) => submitted = q,
              onCancel: () {},
            ),
          ),
        ),
        bridge,
      ),
    );
    await pumpFrames(tester);

    expect(find.byKey(EduDictationMicButton.micButtonKey), findsOneWidget);
    await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
    await pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('edu-board-followup-submit')));
    await pumpFrames(tester);
    expect(submitted, isNull);
    bridge.emit(const VoicePartial('这里'));
    await pumpFrames(tester);
    tester.widget<TextField>(find.byType(TextField)).onSubmitted!('这里');
    expect(submitted, isNull);
    bridge.emit(const VoiceFinal('这里为什么可以把负号提出来'));
    await pumpFrames(tester);

    await tester.tap(find.byKey(const ValueKey('edu-board-followup-submit')));
    await pumpFrames(tester);
    expect(submitted, '这里为什么可以把负号提出来');
  });

  Future<void> checkRetarget(
    WidgetTester tester, {
    required String expected,
    List<String> edits = const [],
    bool replaceSelection = false,
    bool finish = false,
  }) async {
    final bridge = FakeVoiceBridge();
    String? submitted;
    Future<void> target(String id) async {
      await tester.pumpWidget(
        _wrapEduVoiceApp(
          Scaffold(
            body: EduBoardFollowUpBox(
              steps: [
                EduBoardStep(id: id, columnIndex: 0, order: 0, kind: EduStepKind.derivation, title: '求导', body: id),
              ],
              bg: Colors.white,
              border: Colors.grey,
              fg: Colors.black,
              subFg: Colors.black,
              accent: Colors.blue,
              accentFg: Colors.white,
              chalk: false,
              onSubmit: (question) => submitted = question,
              onCancel: () {},
            ),
          ),
          bridge,
        ),
      );
      await pumpFrames(tester);
    }

    await target('a');
    final field = find.byType(TextField);
    await tester.enterText(field, replaceSelection ? 'A原' : 'A');
    final controller = tester.widget<TextField>(field).controller!;
    if (replaceSelection) {
      controller.selection = const TextSelection(baseOffset: 1, extentOffset: 2);
    }
    await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
    await pumpFrames(tester);
    bridge.emit(const VoicePartial('B'));
    await pumpFrames(tester);
    expect(controller.text, 'A B');
    for (final text in edits) {
      await tester.enterText(field, text);
    }
    if (finish) {
      bridge.emit(const VoiceFinal('done'));
      await pumpFrames(tester);
    }
    await target('b');
    expect(controller.text, expected);
    bridge.emit(const VoiceFinal('迟到'));
    await pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('edu-board-followup-submit')));
    expect(submitted, expected);
  }

  testWidgets('retargeting a follow-up discards provisional speech but preserves typed text', (tester) async {
    await checkRetarget(tester, expected: 'A');
  });

  testWidgets('retargeting a follow-up keeps text appended after partial speech', (tester) async {
    await checkRetarget(tester, edits: ['A BC'], expected: 'AC');
  });

  testWidgets('retargeting a follow-up keeps edits on both sides of partial speech', (tester) async {
    await checkRetarget(tester, edits: ['A BC', 'DA BC'], expected: 'DAC');
  });

  testWidgets('retargeting restores the selection replaced by speech alongside new typing', (tester) async {
    await checkRetarget(tester, replaceSelection: true, edits: ['A BC'], expected: 'A原C');
  });

  testWidgets('retargeting a follow-up keeps a manual replacement of partial speech', (tester) async {
    await checkRetarget(tester, edits: ['A corrected'], expected: 'A corrected');
  });

  testWidgets('retargeting a follow-up keeps completed speech', (tester) async {
    await checkRetarget(tester, finish: true, expected: 'A done');
  });

  testWidgets(
    'EduBoardFollowUpBox handles selection replacement and caret moves during pending permission and listening without RangeError or text corruption',
    (tester) async {
      Future<void> runSelectionCase({
        required TextSelection duringPermission,
        TextSelection? afterCapture,
        required String partial,
        required String expectedAfterPartial,
        required String typedAfterPartial,
        required String expectedRollback,
      }) async {
        final bridge = _GatedPermissionBridge();
        Future<void> mount(String id) async {
          await tester.pumpWidget(
            _wrapEduVoiceApp(
              Scaffold(
                body: EduBoardFollowUpBox(
                  steps: [
                    EduBoardStep(id: id, columnIndex: 0, order: 0, kind: EduStepKind.derivation, title: '求导', body: id),
                  ],
                  bg: Colors.white,
                  border: Colors.grey,
                  fg: Colors.black,
                  subFg: Colors.black,
                  accent: Colors.blue,
                  accentFg: Colors.white,
                  chalk: false,
                  onSubmit: (_) {},
                  onCancel: () {},
                ),
              ),
              bridge,
            ),
          );
          await pumpFrames(tester);
        }

        await mount('step-a');
        final field = find.byType(TextField);
        await tester.enterText(field, 'Hello world');
        final controller = tester.widget<TextField>(field).controller!;
        controller.selection = const TextSelection.collapsed(offset: 11);

        await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
        await tester.pump();
        // Selection changes while requestPermission() is still pending (TextField.onChanged does NOT fire).
        controller.selection = duringPermission;
        bridge.permissionGate.complete(VoicePermission.granted);
        await pumpFrames(tester);

        if (afterCapture != null) {
          // Selection also moves AFTER VoiceInputController._captureDraft() locked its anchor.
          controller.selection = afterCapture;
          await tester.pump();
        }

        bridge.emit(VoicePartial(partial));
        await pumpFrames(tester);
        expect(controller.text, expectedAfterPartial);

        await tester.enterText(field, typedAfterPartial);
        await tester.pump();
        expect(tester.takeException(), isNull);

        await mount('step-b');
        expect(tester.takeException(), isNull);
        expect(controller.text, expectedRollback);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }

      // 1) Crash case: 11..11 -> select 'Hello' (0..5) while permission pending -> short partial 'Hi' -> append '!'.
      await runSelectionCase(
        duringPermission: const TextSelection(baseOffset: 0, extentOffset: 5),
        partial: 'Hi',
        expectedAfterPartial: 'Hi world',
        typedAfterPartial: 'Hi world!',
        expectedRollback: 'Hello world!',
      );

      // 2) Corruption case: 11..11 -> caret 0..0 while permission pending -> 'Hi' -> append '?'.
      await runSelectionCase(
        duringPermission: const TextSelection.collapsed(offset: 0),
        partial: 'Hi',
        expectedAfterPartial: 'Hi Hello world',
        typedAfterPartial: 'Hi Hello world?',
        expectedRollback: 'Hello world?',
      );

      // 3) Phase-2 desync case: capture at 0..0, then caret moves to 11..11 before first VoicePartial.
      await runSelectionCase(
        duringPermission: const TextSelection.collapsed(offset: 0),
        afterCapture: const TextSelection.collapsed(offset: 11),
        partial: 'Hi',
        expectedAfterPartial: 'Hi Hello world',
        typedAfterPartial: 'Hi Hello world?',
        expectedRollback: 'Hello world?',
      );
    },
  );

  testWidgets('EduBoardFollowUpBox submitting: true during VoicePartial cancels cleanly without build-phase error', (
    tester,
  ) async {
    final bridge = FakeVoiceBridge();
    Widget buildBox({required bool submitting}) => _wrapEduVoiceApp(
      Scaffold(
        body: EduBoardFollowUpBox(
          steps: const [
            EduBoardStep(id: 's1', columnIndex: 0, order: 0, kind: EduStepKind.derivation, title: '求导', body: 's1'),
          ],
          bg: Colors.white,
          border: Colors.grey,
          fg: Colors.black,
          subFg: Colors.black,
          accent: Colors.blue,
          accentFg: Colors.white,
          chalk: false,
          submitting: submitting,
          onSubmit: (_) {},
          onCancel: () {},
        ),
      ),
      bridge,
    );

    await tester.pumpWidget(buildBox(submitting: false));
    await pumpFrames(tester);
    final field = find.byType(TextField);
    await tester.enterText(field, '先有草稿');
    final controller = tester.widget<TextField>(field).controller!;

    await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
    await pumpFrames(tester);
    bridge.emit(const VoicePartial('临时语音'));
    await pumpFrames(tester);
    expect(controller.text, '先有草稿临时语音');

    // Flip submitting -> true while provisional dictation is active.
    await tester.pumpWidget(buildBox(submitting: true));
    await pumpFrames(tester);
    expect(tester.takeException(), isNull);
    expect(EduDictationArbiter.isBusy(controller), isFalse);
    expect(bridge.calls, contains('cancel'));
    expect(controller.text, '先有草稿');
  });

  testWidgets(
    'EduClosedBookGatePanel guards unlock/skip while dictating, resets on originalKey/stem change, unlocks after final, and hides mic on calc/choice',
    (tester) async {
      final bridge = FakeVoiceBridge();
      final completed = <EduClosedBookResult>[];
      const essayTask = EduClosedBookTask(
        variantKey: 'v-essay',
        originalKey: 'orig-essay-1',
        stem: '简述函数在一点可导与连续的关系。',
        kind: EduVariantKind.essay,
        referencePoints: '可导必连续，但连续不一定可导（如 |x| 在 0 点）。',
      );

      Future<void> pumpTask(EduClosedBookTask task) async {
        await tester.pumpWidget(
          _wrapEduVoiceApp(
            Scaffold(
              body: SingleChildScrollView(
                child: EduClosedBookGatePanel(
                  task: task,
                  onCompleted: completed.add,
                ),
              ),
            ),
            bridge,
          ),
        );
        await pumpFrames(tester);
      }

      await pumpTask(essayTask);

      expect(find.byKey(EduDictationMicButton.micButtonKey), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byKey(const ValueKey('edu-closed-book-unlock-points'))).onPressed,
        isNull,
      );

      await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
      await pumpFrames(tester);
      bridge.emit(const VoicePartial('可导'));
      await pumpFrames(tester);

      // Both unlock and skip are blocked while dictation is active.
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-unlock-points')));
      await pumpFrames(tester);
      expect(find.byKey(EduDictationMicButton.activeBarKey), findsOneWidget);
      expect(find.textContaining('连续不一定可导'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('edu-closed-book-skip')));
      await pumpFrames(tester);
      expect(completed, isEmpty);
      expect(find.byKey(EduDictationMicButton.activeBarKey), findsOneWidget);

      // Changing originalKey with the same variantKey & kind must clear provisional text and disable unlock.
      await pumpTask(
        const EduClosedBookTask(
          variantKey: 'v-essay',
          originalKey: 'orig-essay-2',
          stem: '简述函数在一点可导与连续的关系。',
          kind: EduVariantKind.essay,
          referencePoints: '第二题要点。',
        ),
      );
      final essayField = tester.widget<TextField>(find.byKey(const ValueKey('edu-closed-book-essay-input')));
      expect(essayField.controller?.text, isEmpty);
      expect(
        tester.widget<FilledButton>(find.byKey(const ValueKey('edu-closed-book-unlock-points'))).onPressed,
        isNull,
      );
      bridge.emit(const VoiceFinal('迟到转写不应泄漏'));
      await pumpFrames(tester);
      expect(essayField.controller?.text, isEmpty);

      // Changing stem alone with the same originalKey & variantKey must also reset state and cancel dictation.
      await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
      await pumpFrames(tester);
      bridge.emit(const VoicePartial('旧题干口述'));
      await pumpFrames(tester);
      await pumpTask(
        const EduClosedBookTask(
          variantKey: 'v-essay',
          originalKey: 'orig-essay-2',
          stem: '换一道新题干：说明罗尔定理的三个条件。',
          kind: EduVariantKind.essay,
          referencePoints: '闭区间连续、开区间可导、端点值相等。',
        ),
      );
      expect(essayField.controller?.text, isEmpty);
      expect(
        tester.widget<FilledButton>(find.byKey(const ValueKey('edu-closed-book-unlock-points'))).onPressed,
        isNull,
      );

      // Finalized dictation enables unlock CTA, reveals reference points, and unmounts the mic button.
      await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
      await pumpFrames(tester);
      bridge.emit(const VoiceFinal('闭区间连续、开区间可导、两端点函数值相等'));
      await pumpFrames(tester);
      expect(
        tester.widget<FilledButton>(find.byKey(const ValueKey('edu-closed-book-unlock-points'))).onPressed,
        isNotNull,
      );
      await tester.tap(find.byKey(const ValueKey('edu-closed-book-unlock-points')));
      await pumpFrames(tester);
      expect(find.byKey(const ValueKey('edu-closed-book-reference-points')), findsOneWidget);
      expect(find.byKey(EduDictationMicButton.micButtonKey), findsNothing);

      // Pure calculation and choice tasks MUST NOT show the dictation mic button.
      await pumpTask(
        const EduClosedBookTask(
          variantKey: 'v-calc',
          originalKey: 'orig-calc',
          stem: '求 f(x)=x^2 在 x=1 处的导数。',
          kind: EduVariantKind.calculation,
          expectedAnswer: '2',
        ),
      );
      expect(find.byKey(EduDictationMicButton.micButtonKey), findsNothing);

      await pumpTask(
        const EduClosedBookTask(
          variantKey: 'v-choice',
          originalKey: 'orig-choice',
          stem: 'x^2 的导数是？',
          kind: EduVariantKind.choice,
          options: ['x', '2x', 'x^2'],
          correctOptionIndex: 1,
        ),
      );
      expect(find.byKey(EduDictationMicButton.micButtonKey), findsNothing);
    },
  );

  testWidgets(
    'EduMicroRetestSheet guards submit/reveal/advance while dictating, isolates duplicate item IDs by index, and hides mic on exact math items',
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(760, 820);
      addTearDown(tester.view.reset);

      final bridge = FakeVoiceBridge();
      final records = <String?>[];
      final firstSave = Completer<String?>();
      final openItem1 = EduMicroRetestItem(
        id: 'dup-open-id',
        subject: '人工智能',
        topic: '生成模型',
        prompt: '第一题：什么是生成式人工智能？',
        solutionSteps: '学习数据分布并生成新内容的模型。',
        sourceRef: '第4章 第3页',
      );
      final openItem2 = EduMicroRetestItem(
        id: 'dup-open-id',
        subject: '人工智能',
        topic: '扩散模型',
        prompt: '第二题：扩散模型前向过程做了什么？',
        solutionSteps: '逐步加入高斯噪声破坏数据结构。',
        sourceRef: '第5章 第1页',
      );
      final mathItem = EduMicroRetestItem(
        id: 'item-math',
        subject: '高等数学',
        topic: '导数',
        prompt: '计算 x^2 在 x=2 处的导数值。',
        expectedAnswer: '4',
        solutionSteps: '导数为 2x，代入 2 得 4。',
        sourceRef: '第1章 第2页',
      );

      await tester.pumpWidget(
        _wrapEduVoiceApp(
          Scaffold(
            body: EduMicroRetestSheet(
              items: [openItem1, openItem2],
              onRecord: (item, answer, passed) {
                records.add(answer);
                return firstSave.future;
              },
              autoBuildQueue: false,
              enableCountdownTimer: false,
            ),
          ),
          bridge,
        ),
      );
      await pumpFrames(tester);

      expect(find.byKey(EduDictationMicButton.micButtonKey), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(EduMicroRetestSheet.submitButtonKey)).onPressed, isNull);

      await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
      await pumpFrames(tester);
      bridge.emit(const VoicePartial('通过学习'));
      await pumpFrames(tester);

      // Both submit and reveal are blocked while dictation is active.
      await tester.tap(find.byKey(EduMicroRetestSheet.submitButtonKey));
      await pumpFrames(tester);
      expect(find.textContaining('学习数据分布并生成新内容'), findsNothing);

      await tester.tap(find.byKey(EduMicroRetestSheet.revealButtonKey));
      await pumpFrames(tester);
      expect(find.textContaining('学习数据分布并生成新内容'), findsNothing);

      expect(records, isEmpty);

      // Cancel dictation, then reveal item 1 and pick a mistake tag so '下一题' becomes enabled.
      await tester.tap(find.byKey(EduDictationMicButton.cancelButtonKey));
      await pumpFrames(tester);
      await tester.tap(find.byKey(EduMicroRetestSheet.revealButtonKey));
      await pumpFrames(tester);
      expect(records, [null]);
      expect(find.textContaining('学习数据分布并生成新内容'), findsNothing);
      expect(tester.widget<EduDictationMicButton>(find.byType(EduDictationMicButton)).enabled, isFalse);
      firstSave.complete(null);
      await pumpFrames(tester);
      expect(find.textContaining('学习数据分布并生成新内容'), findsOneWidget);
      await tester.tap(find.byKey(EduMicroRetestSheet.mistakeChipKey(EduMistakeCategory.values.first)));
      await pumpFrames(tester);

      // Starting dictation again must block advancing via '下一题' until dictation ends.
      await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
      await pumpFrames(tester);
      await tester.ensureVisible(find.text('下一题'));
      await tester.tap(find.text('下一题'));
      await pumpFrames(tester);
      expect(find.textContaining('第一题：什么是生成式人工智能？'), findsOneWidget);

      await tester.tap(find.byKey(EduDictationMicButton.cancelButtonKey));
      await pumpFrames(tester);
      await tester.ensureVisible(find.text('下一题'));
      await tester.tap(find.text('下一题'));
      await pumpFrames(tester);
      expect(find.textContaining('第二题：扩散模型前向过程做了什么？'), findsOneWidget);

      // Dictation on item 2 commits cleanly and enables submit CTA.
      await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
      await pumpFrames(tester);
      bridge.emit(const VoiceFinal('逐步加入高斯噪声'));
      await pumpFrames(tester);
      expect(tester.widget<FilledButton>(find.byKey(EduMicroRetestSheet.submitButtonKey)).onPressed, isNotNull);

      await tester.tap(find.byKey(EduMicroRetestSheet.submitButtonKey));
      await pumpFrames(tester);
      // Dictation is scoped by index, but the shared ID was already revealed.
      final field = tester.widget<TextField>(find.byKey(EduMicroRetestSheet.answerFieldKey));
      expect(field.controller?.text, '逐步加入高斯噪声');
      expect(records, [null]);

      // Exact math-expression retest item MUST NOT show the dictation mic button.
      await tester.pumpWidget(
        _wrapEduVoiceApp(
          Scaffold(
            body: EduMicroRetestSheet(
              items: [mathItem],
              autoBuildQueue: false,
              enableCountdownTimer: false,
            ),
          ),
          bridge,
        ),
      );
      await pumpFrames(tester);
      expect(find.byKey(EduDictationMicButton.micButtonKey), findsNothing);
    },
  );

  testWidgets('all 4 dictation surfaces render active waveform bar with zero overflow at 320dp and real 1.3x scale', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);

    const step = EduBoardStep(
      id: 's1',
      columnIndex: 0,
      order: 0,
      kind: EduStepKind.derivation,
      title: '导数定义',
      body: '差商求极限。',
    );
    const doc = EduBoardDoc(
      id: 'b-narrow',
      title: '导数',
      subject: '高数',
      columns: [
        EduBoardColumn(id: 'c1', title: '主线', steps: [step]),
      ],
      steps: [step],
    );
    final openItem = EduMicroRetestItem(
      id: 'item-narrow',
      subject: '高数',
      topic: '极限',
      prompt: '简述夹逼准则的适用条件。',
      solutionSteps: '构造左右两边极限相等的函数。',
      sourceRef: '第1章',
    );
    const essayTask = EduClosedBookTask(
      variantKey: 'v-narrow',
      originalKey: 'orig-narrow',
      stem: '简述函数连续与可导的关系。',
      kind: EduVariantKind.essay,
      referencePoints: '可导必连续。',
    );

    final surfaces = <Widget>[
      EduBoardFollowUpBox(
        steps: const [step],
        bg: Colors.white,
        border: Colors.grey,
        fg: Colors.black,
        subFg: Colors.black54,
        accent: Colors.blue,
        accentFg: Colors.white,
        chalk: false,
        onSubmit: (_) {},
        onCancel: () {},
      ),
      const SingleChildScrollView(child: EduClosedBookGatePanel(task: essayTask)),
      const EduFeynmanSheet(boardDoc: doc),
      EduMicroRetestSheet(items: [openItem], autoBuildQueue: false, enableCountdownTimer: false),
    ];

    for (var i = 0; i < surfaces.length; i++) {
      final bridge = FakeVoiceBridge();
      await tester.pumpWidget(
        _wrapEduVoiceApp(
          Scaffold(key: ValueKey('narrow-surface-$i'), body: surfaces[i]),
          bridge,
          textScale: 1.3,
        ),
      );
      await pumpFrames(tester);
      expect(
        MediaQuery.textScalerOf(tester.element(find.byKey(EduDictationMicButton.micButtonKey))).scale(10),
        closeTo(13.0, 0.01),
      );
      await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
      await pumpFrames(tester);
      expect(find.byKey(EduDictationMicButton.activeBarKey), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'surface $i must not overflow at 320dp 1.3x');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }
  });
}
