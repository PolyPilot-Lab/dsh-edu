import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/edu/edu_micro_retest_queue.dart';
import 'package:dsh_app/ui/board/edu_board_followup_box.dart';
import 'package:dsh_app/ui/board/edu_closed_book_gate.dart';
import 'package:dsh_app/ui/chat/voice/voice_bridge.dart';
import 'package:dsh_app/ui/chat/voice/voice_controller.dart';
import 'package:dsh_app/ui/edu/edu_dictation_mic_button.dart';
import 'package:dsh_app/ui/edu/edu_feynman_sheet.dart';
import 'package:dsh_app/ui/edu/edu_micro_retest_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/composer_fakes.dart';
import '../chat/support/harness.dart';

VoiceInputController _makeVoice(TextEditingController input, FakeVoiceBridge bridge) => VoiceInputController(
  input: input,
  bridge: bridge,
  client: () => null,
  observeLifecycle: false,
);

void main() {
  setUp(EduDictationArbiter.resetForTest);
  tearDown(EduDictationArbiter.resetForTest);

  testWidgets('EduFeynmanSheet wires dictation mic, updates char count & drafts, and commits spoken text', (
    tester,
  ) async {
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

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: EduFeynmanSheet(
            boardDoc: doc,
            dictationControllerFactory: (input, _) => _makeVoice(input, bridge),
          ),
        ),
      ),
    );
    await pumpFrames(tester);

    expect(find.byKey(EduDictationMicButton.micButtonKey), findsOneWidget);
    await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
    await pumpFrames(tester);

    bridge.emit(const VoicePartial('先看函数在切点附近连续'));
    await pumpFrames(tester);

    final field = tester.widget<TextField>(find.byKey(const Key('feynman_explanation_input')));
    expect(field.controller?.text, '先看函数在切点附近连续');
    expect(find.text('11 字'), findsOneWidget);

    await tester.tap(find.byKey(EduDictationMicButton.stopButtonKey));
    await pumpFrames(tester);
    bridge.emit(const VoiceFinal('先看函数在切点附近连续，再求左右极限。'));
    await pumpFrames(tester);
    expect(field.controller?.text, '先看函数在切点附近连续，再求左右极限。');
  });

  testWidgets('EduBoardFollowUpBox wires compact dictation mic beside 开讲 and submits spoken question', (tester) async {
    final bridge = FakeVoiceBridge();
    String? submitted;

    await tester.pumpWidget(
      testApp(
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
              dictationControllerFactory: (input, _) => _makeVoice(input, bridge),
            ),
          ),
        ),
      ),
    );
    await pumpFrames(tester);

    expect(find.byKey(EduDictationMicButton.micButtonKey), findsOneWidget);
    await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
    await pumpFrames(tester);
    bridge.emit(const VoiceFinal('这里为什么可以把负号提出来'));
    await pumpFrames(tester);

    await tester.tap(find.byKey(const ValueKey('edu-board-followup-submit')));
    await pumpFrames(tester);
    expect(submitted, '这里为什么可以把负号提出来');
  });

  testWidgets('EduClosedBookGatePanel shows dictation mic on essay mode only and enables unlock CTA on speech', (
    tester,
  ) async {
    final bridge = FakeVoiceBridge();
    const essayTask = EduClosedBookTask(
      variantKey: 'v-essay',
      originalKey: 'orig-essay',
      stem: '简述函数在一点可导与连续的关系。',
      kind: EduVariantKind.essay,
      referencePoints: '可导必连续，但连续不一定可导（如 |x| 在 0 点）。',
    );

    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: SingleChildScrollView(
            child: EduClosedBookGatePanel(
              task: essayTask,
              dictationControllerFactory: (input, _) => _makeVoice(input, bridge),
            ),
          ),
        ),
      ),
    );
    await pumpFrames(tester);

    expect(find.byKey(EduDictationMicButton.micButtonKey), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byKey(const ValueKey('edu-closed-book-unlock-points'))).onPressed,
      isNull,
    );

    await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
    await pumpFrames(tester);
    bridge.emit(const VoiceFinal('可导必然连续，但连续未必可导'));
    await pumpFrames(tester);

    expect(
      tester.widget<FilledButton>(find.byKey(const ValueKey('edu-closed-book-unlock-points'))).onPressed,
      isNotNull,
    );

    // Pure calculation/math task MUST NOT show the dictation mic button.
    const calcTask = EduClosedBookTask(
      variantKey: 'v-calc',
      originalKey: 'orig-calc',
      stem: '求 f(x)=x^2 在 x=1 处的导数。',
      kind: EduVariantKind.calculation,
      expectedAnswer: '2',
    );
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: SingleChildScrollView(
            child: EduClosedBookGatePanel(
              task: calcTask,
              dictationControllerFactory: (input, _) => _makeVoice(input, bridge),
            ),
          ),
        ),
      ),
    );
    await pumpFrames(tester);
    expect(find.byKey(EduDictationMicButton.micButtonKey), findsNothing);
  });

  testWidgets('EduMicroRetestSheet shows dictation mic on open-reasoning items only and enables submit CTA', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(760, 820);
    addTearDown(tester.view.reset);

    final bridge = FakeVoiceBridge();
    final openItem = EduMicroRetestItem(
      id: 'item-open',
      subject: '人工智能',
      topic: '生成模型',
      prompt: '什么是生成式人工智能？',
      solutionSteps: '学习数据分布并生成新内容的模型。',
      sourceRef: '第4章 第3页',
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
      testApp(
        Scaffold(
          body: EduMicroRetestSheet(
            items: [openItem],
            autoBuildQueue: false,
            enableCountdownTimer: false,
            dictationControllerFactory: (input, _) => _makeVoice(input, bridge),
          ),
        ),
      ),
    );
    await pumpFrames(tester);

    expect(find.byKey(EduDictationMicButton.micButtonKey), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(EduMicroRetestSheet.submitButtonKey)).onPressed, isNull);

    await tester.tap(find.byKey(EduDictationMicButton.micButtonKey));
    await pumpFrames(tester);
    bridge.emit(const VoiceFinal('通过学习数据概率分布生成新内容'));
    await pumpFrames(tester);

    expect(tester.widget<FilledButton>(find.byKey(EduMicroRetestSheet.submitButtonKey)).onPressed, isNotNull);

    // Exact math-expression retest item MUST NOT show the dictation mic button.
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: EduMicroRetestSheet(
            items: [mathItem],
            autoBuildQueue: false,
            enableCountdownTimer: false,
            dictationControllerFactory: (input, _) => _makeVoice(input, bridge),
          ),
        ),
      ),
    );
    await pumpFrames(tester);
    expect(find.byKey(EduDictationMicButton.micButtonKey), findsNothing);
  });
}
