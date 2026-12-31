import 'package:dsh_app/board/edu_lab_humanities_spec.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/board/edu_board_labs.dart' show EduBoardGestureLock;
import 'package:dsh_app/ui/board/labs/edu_lab_humanities.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child, {bool dark = false, double width = 380, ValueChanged<bool>? onLockChanged}) {
  Widget body = Center(
    child: SizedBox(
      width: width,
      child: SingleChildScrollView(child: child),
    ),
  );
  if (onLockChanged != null) {
    body = EduBoardGestureLock(onLockChanged: onLockChanged, child: body);
  }
  return MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('zh'),
    theme: dark ? buildDarkTheme() : buildLightTheme(),
    home: Scaffold(body: body),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EduLabConceptMapSpec parsing', () {
    test('parses concept_map, graph, and timeline variants with roles and directed edges', () {
      final mapSpec = EduLabConceptMapSpec.tryParse({
        'type': 'concept_map',
        'label': '民法违约因果链',
        'nodes': [
          {'id': 'a', 'label': '根本违约', 'detail': '当事人一方迟延履行主要债务', 'role': 'cause'},
          {'id': 'b', 'label': '法定解除权', 'detail': '《民法典》第563条', 'role': 'core'},
          {'id': 'c', 'label': '合同终止', 'detail': '尚未履行的终止履行', 'role': 'effect'},
          {'id': 'd', 'label': '情势变更', 'detail': '不可归责于双方的重大变化', 'role': 'contrast'},
          {'id': 'e', 'label': '指导案例112号', 'detail': '最高法实务认定标准', 'role': 'evidence'},
        ],
        'edges': [
          {'from': 'a', 'to': 'b', 'label': '触发'},
          {'from': 'b', 'to': 'c', 'label': '产生'},
          {'from': 'd', 'to': 'b', 'label': '区分'},
          {'from': 'e', 'to': 'a', 'label': '佐证'},
          {'from': 'missing', 'to': 'b', 'label': 'ignored'},
          {'from': 'a', 'to': 'a', 'label': 'self-loop ignored'},
        ],
      });

      expect(mapSpec, isNotNull);
      expect(mapSpec!.label, '民法违约因果链');
      expect(mapSpec.nodes, hasLength(5));
      expect(mapSpec.nodes[0].role, EduConceptRole.cause);
      expect(mapSpec.nodes[1].role, EduConceptRole.core);
      expect(mapSpec.nodes[2].role, EduConceptRole.effect);
      expect(mapSpec.nodes[3].role, EduConceptRole.contrast);
      expect(mapSpec.nodes[4].role, EduConceptRole.evidence);
      expect(mapSpec.edges, hasLength(4));
      expect(mapSpec.incomingNodeIds('b'), {'a', 'd'});
      expect(mapSpec.outgoingNodeIds('b'), {'c'});

      final graphSpec = EduLabConceptMapSpec.tryParse({
        'type': 'graph',
        'nodes': [
          {'id': 'x', 'label': '货币供给上升'},
          {'id': 'y', 'label': '短期利率下降'},
        ],
        'edges': [
          {'from': 'x', 'to': 'y', 'label': 'LM 右移'},
        ],
      });
      expect(graphSpec, isNotNull);
      expect(graphSpec!.kind, 'graph');

      // Timeline auto-chains nodes chronologically when edges are omitted.
      final timelineSpec = EduLabConceptMapSpec.tryParse({
        'type': 'timeline',
        'nodes': [
          {'id': 't1', 'label': '1929 大萧条'},
          {'id': 't2', 'label': '1933 罗斯福新政'},
          {'id': 't3', 'label': '1936 凯恩斯通论'},
        ],
      });
      expect(timelineSpec, isNotNull);
      expect(timelineSpec!.isTimeline, isTrue);
      expect(timelineSpec.edges, hasLength(2));
      expect(timelineSpec.edges[0], const EduConceptEdge(from: 't1', to: 't2'));
      expect(timelineSpec.edges[1], const EduConceptEdge(from: 't2', to: 't3'));
    });

    test('caps nodes at 10, disambiguates duplicate IDs, and rejects unrelated types', () {
      expect(EduLabConceptMapSpec.tryParse({'type': 'tangent', 'nodes': []}), isNull);
      expect(EduLabConceptMapSpec.tryParse({'type': 'concept_map', 'nodes': []}), isNull);

      final spec = EduLabConceptMapSpec.tryParse({
        'type': 'concept_map',
        'nodes': [
          for (var i = 0; i < 14; i++) {'id': 'dup', 'label': '节点 $i'},
        ],
      });
      expect(spec, isNotNull);
      expect(spec!.nodes, hasLength(EduLabConceptMapSpec.maxNodes));
      expect(spec.nodes.map((n) => n.id).toSet(), hasLength(EduLabConceptMapSpec.maxNodes));
    });
  });

  group('EduLabClozeRecallSpec & {{cloze}} parsing', () {
    test('parses {{cloze}} markup, optional hints, sourceRef, and all type aliases', () {
      final spec = EduLabClozeRecallSpec.tryParse({
        'type': 'cloze_recall',
        'prompt': '要约与要约邀请的核心区别',
        'sourceRef': '《商法》第3章 P.42',
        'text': '要约内容必须{{具体确定|要件一}}，并表明经受要约人承诺，要约人即受该意思表示{{约束}}。',
      });

      expect(spec, isNotNull);
      expect(spec!.prompt, '要约与要约邀请的核心区别');
      expect(spec.sourceRef, '《商法》第3章 P.42');
      expect(spec.blankCount, 2);
      expect(spec.segments, hasLength(5));
      expect(spec.segments[0], const EduClozeSegment(text: '要约内容必须'));
      expect(spec.segments[1], const EduClozeSegment(text: '具体确定', isBlank: true, blankIndex: 0, hint: '要件一'));
      expect(spec.segments[3], const EduClozeSegment(text: '约束', isBlank: true, blankIndex: 1));
      expect(spec.plainText, '要约内容必须具体确定，并表明经受要约人承诺，要约人即受该意思表示约束。');

      expect(EduLabClozeRecallSpec.tryParse({'type': 'cloze', 'prompt': 'A', 'text': '核心是{{法益}}保护'}), isNotNull);
      expect(EduLabClozeRecallSpec.tryParse({'type': 'recall', 'prompt': 'B', 'text': '核心是{{比例原则}}'}), isNotNull);
      expect(EduLabClozeRecallSpec.tryParse({'type': 'cloze_recall', 'prompt': '无空', 'text': '普通句子无填空'}), isNull);
      expect(EduLabClozeRecallSpec.tryParse({'type': 'integral', 'text': '{{x}}'}), isNull);
    });

    test('caps blanks cleanly at 8 and handles unclosed or empty braces gracefully', () {
      final template = [for (var i = 1; i <= 10; i++) '词$i={{空$i}}'].join('，');
      final segments = EduLabClozeRecallSpec.parseSegments(template);
      final blanks = segments.where((s) => s.isBlank).toList();
      expect(blanks, hasLength(EduLabClozeRecallSpec.maxBlanks));
      expect(blanks.last.blankIndex, 7);
      // Extra blanks 9 and 10 flatten cleanly into plain prose without raw braces.
      final fullText = segments.map((s) => s.text).join();
      expect(fullText, contains('空9'));
      expect(fullText, contains('空10'));
      expect(fullText, isNot(contains('{{')));

      final malformed = EduLabClozeRecallSpec.parseSegments('前缀{{}}中间{{有效}}尾巴{{未闭合');
      expect(malformed.where((s) => s.isBlank), hasLength(1));
      expect(malformed.map((s) => s.text).join(), '前缀中间有效尾巴{{未闭合');
    });
  });

  group('EduPredictChallenge parsing', () {
    test('parses closed prediction with correctIndex and open reflection with null correctIndex', () {
      final closed = EduPredictChallenge.tryParse({
        'question': '央行在流动性陷阱中增发基础货币，利率会怎么变？',
        'options': ['立刻大幅下降', '几乎不变，停留在下限', '迅速飙升'],
        'correctIndex': 1,
        'revealExplanation': '名义利率已接近零下限，货币与债券近乎完全替代。',
      });
      expect(closed, isNotNull);
      expect(closed!.options, hasLength(3));
      expect(closed.correctIndex, 1);
      expect(closed.hasCorrectAnswer, isTrue);
      expect(closed.isCorrect(1), isTrue);
      expect(closed.isCorrect(0), isFalse);

      final open = EduPredictChallenge.tryParse({
        'question': '如果双方对格式条款理解有分歧，你直觉倾向保护哪一方？',
        'options': ['提供条款一方', '接受条款一方'],
        'revealExplanation': '民法典第498条确立了“不利于格式条款提供方”的解释原则。',
      });
      expect(open, isNotNull);
      expect(open!.correctIndex, isNull);
      expect(open.hasCorrectAnswer, isFalse);

      // Rejects fewer than 2 options, caps at 4 options, ignores out-of-range correctIndex.
      expect(
        EduPredictChallenge.tryParse({
          'question': '太少选项',
          'options': ['唯一'],
        }),
        isNull,
      );
      final capped = EduPredictChallenge.tryParse({
        'question': '多选项测试',
        'options': ['一', '二', '三', '四', '五'],
        'correctIndex': 9,
      });
      expect(capped, isNotNull);
      expect(capped!.options, hasLength(4));
      expect(capped.correctIndex, isNull);
    });
  });

  group('ConceptMapLabWidget', () {
    final sampleSpec = EduLabConceptMapSpec.tryParse({
      'type': 'concept_map',
      'label': '凯恩斯乘数传导图',
      'nodes': [
        {'id': 'g', 'label': '财政支出增加', 'detail': '政府直接扩大公共投资需求', 'role': 'cause'},
        {'id': 'y', 'label': '国民收入扩张', 'detail': '边际消费倾向引发多轮派生支出', 'role': 'core'},
        {'id': 'r', 'label': '挤出效应', 'detail': '货币需求上升推高利率抑制私人投资', 'role': 'contrast'},
        {'id': 'emp', 'label': '就业率回升', 'detail': '短期产出缺口收敛带动劳动力需求', 'role': 'effect'},
      ],
      'edges': [
        {'from': 'g', 'to': 'y', 'label': '乘数放大'},
        {'from': 'y', 'to': 'emp', 'label': '奥肯定律'},
        {'from': 'r', 'to': 'y', 'label': '部分抵消'},
      ],
    })!;

    testWidgets('tapping a node highlights neighbors, shows detail note, and reports interaction', (tester) async {
      final reports = <String>[];
      final locks = <bool>[];
      await tester.pumpWidget(
        _wrap(
          ConceptMapLabWidget(spec: sampleSpec, onInteractionReport: reports.add),
          onLockChanged: locks.add,
        ),
      );

      expect(find.text('凯恩斯乘数传导图'), findsOneWidget);
      expect(find.text('边际消费倾向引发多轮派生支出'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('concept-node-y')));
      await tester.pumpAndSettle();

      expect(find.text('边际消费倾向引发多轮派生支出'), findsOneWidget);
      expect(reports, isNotEmpty);
      expect(reports.last, contains('国民收入扩张'));
      expect(locks, containsAllInOrder([true, false]));

      // Jump to an upstream node via the relation chip in the detail panel.
      await tester.tap(find.textContaining('财政支出增加').last);
      await tester.pumpAndSettle();
      expect(find.text('政府直接扩大公共投资需求'), findsOneWidget);
    });

    testWidgets('renders cleanly on narrow dark chalkboard without overflow', (tester) async {
      await tester.pumpWidget(_wrap(ConceptMapLabWidget(spec: sampleSpec), dark: true, width: 280));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('handles cyclic feedback loops and 10-node dense graphs without overflow', (tester) async {
      final cyclicSpec = EduLabConceptMapSpec.tryParse({
        'type': 'concept_map',
        'label': '工资-物价螺旋',
        'nodes': [
          {'id': 'n1', 'label': '通胀预期升温', 'detail': '居民提前调整价格与工资预期', 'role': 'cause'},
          {'id': 'n2', 'label': '名义工资上涨', 'detail': '劳资谈判要求更高名义补偿', 'role': 'core'},
          {'id': 'n3', 'label': '企业成本推动', 'detail': '单位劳动成本抬升传导至售价', 'role': 'effect'},
          {'id': 'n4', 'label': '紧缩货币政策', 'detail': '央行加息锚定长期通胀预期', 'role': 'contrast'},
          for (var i = 5; i <= 10; i++) {'id': 'n$i', 'label': '辅助论据节点 $i', 'role': 'evidence'},
        ],
        'edges': [
          {'from': 'n1', 'to': 'n2', 'label': '推高'},
          {'from': 'n2', 'to': 'n3', 'label': '传导'},
          {'from': 'n3', 'to': 'n1', 'label': '正反馈'},
          {'from': 'n4', 'to': 'n1', 'label': '抑制'},
          {'from': 'n1', 'to': 'n3', 'label': '跨层强化'},
        ],
      })!;

      await tester.pumpWidget(_wrap(ConceptMapLabWidget(spec: cyclicSpec), width: 280));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('concept-node-n3')));
      await tester.pumpAndSettle();

      expect(find.text('单位劳动成本抬升传导至售价'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('ClozeRecallLabWidget', () {
    final sampleCloze = EduLabClozeRecallSpec.tryParse({
      'type': 'cloze_recall',
      'prompt': '要约与要约邀请的核心区别',
      'sourceRef': '《商法》第3章 P.42',
      'text': '要约内容必须{{具体确定}}，并表明经受要约人承诺，要约人即受该意思表示{{约束}}。',
    })!;

    testWidgets('tapping cloze chips reveals blanks, toggles all, and fires honest self-mark callbacks', (
      tester,
    ) async {
      final reports = <String>[];
      final selfMarks = <bool>[];
      await tester.pumpWidget(
        _wrap(ClozeRecallLabWidget(spec: sampleCloze, onInteractionReport: reports.add, onSelfMark: selfMarks.add)),
      );

      expect(find.text('要约与要约邀请的核心区别'), findsOneWidget);
      expect(find.text('《商法》第3章 P.42'), findsOneWidget);
      expect(find.text('[ 点我回忆 ]'), findsNWidgets(2));
      expect(find.text('具体确定'), findsNothing);

      // Reveal first blank by tapping its chip.
      await tester.tap(find.byKey(const ValueKey('cloze-blank-0')));
      await tester.pumpAndSettle();
      expect(find.text('具体确定'), findsOneWidget);
      expect(find.text('[ 点我回忆 ]'), findsOneWidget);
      expect(reports.last, contains('1/2'));

      // Tap 「全部对照」 to reveal remaining blanks, then 「全部遮盖」 to mask again.
      await tester.tap(find.byKey(const ValueKey('cloze-toggle-all')));
      await tester.pumpAndSettle();
      expect(find.text('约束'), findsOneWidget);
      expect(find.text('全部遮盖'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('cloze-toggle-all')));
      await tester.pumpAndSettle();
      expect(find.text('具体确定'), findsNothing);
      expect(find.text('[ 点我回忆 ]'), findsNWidgets(2));

      // Honest self-assessment pills trigger both callbacks.
      await tester.tap(find.byKey(const ValueKey('cloze-self-mark-gaps')));
      await tester.pumpAndSettle();
      expect(selfMarks, [false]);
      expect(reports.last, contains('有漏点'));

      await tester.tap(find.byKey(const ValueKey('cloze-self-mark-mastered')));
      await tester.pumpAndSettle();
      expect(selfMarks, [false, true]);
      expect(reports.last, contains('记牢了'));
    });

    testWidgets('renders cleanly on narrow dark chalkboard without overflow even with long revealed clause', (
      tester,
    ) async {
      final longCloze = EduLabClozeRecallSpec.tryParse({
        'type': 'cloze_recall',
        'prompt': '长条款防溢出验证',
        'text': '核心原则是{{行政机关作出重大不利决定前应当保障当事人的陈述申辩权与听证程序权利}}，不得随意省略。',
      })!;
      await tester.pumpWidget(_wrap(ClozeRecallLabWidget(spec: longCloze), dark: true, width: 280));
      await tester.tap(find.byKey(const ValueKey('cloze-blank-0')));
      await tester.pumpAndSettle();
      expect(find.text('行政机关作出重大不利决定前应当保障当事人的陈述申辩权与听证程序权利'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('EduPredictGateCard', () {
    const challenge = EduPredictChallenge(
      question: '当边际收益等于边际成本（MR = MC）时，厂商处于什么状态？',
      options: ['总收益最大', '利润最大化（或亏损最小）', '平均成本最低'],
      correctIndex: 1,
      revealExplanation: '继续增产每多卖 1 单位增加的成本超过收益，因此 MR = MC 对应利润极值点。',
    );

    testWidgets('masks child until choice is picked, then reveals child, feedback, and explanation', (tester) async {
      final picked = <int>[];
      await tester.pumpWidget(
        _wrap(EduPredictGateCard(challenge: challenge, onPicked: picked.add, child: const Text('核心推导已展开'))),
      );

      expect(find.text('先猜一猜'), findsOneWidget);
      expect(find.text('核心推导已展开'), findsNothing);
      expect(find.byKey(const ValueKey('predict-explanation')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('predict-option-1')));
      await tester.pumpAndSettle();

      expect(picked, [1]);
      expect(find.text('核心推导已展开'), findsOneWidget);
      expect(find.byKey(const ValueKey('predict-explanation')), findsOneWidget);
      expect(find.textContaining('直觉命中'), findsOneWidget);
    });

    testWidgets('supports skip ("跳过直看") and open reflection without correctIndex on dark theme', (tester) async {
      const openChallenge = EduPredictChallenge(
        question: '在合同解释争议中，你更重视字面文义还是交易习惯？',
        options: ['严格按字面文义', '结合交易习惯与目的'],
        revealExplanation: '体系解释需综合词句、条款上下文、合同性质与目的以及诚实信用原则。',
      );

      final picked = <int>[];
      await tester.pumpWidget(
        _wrap(
          EduPredictGateCard(challenge: openChallenge, onPicked: picked.add, child: const Text('开放讨论卡片')),
          dark: true,
          width: 280,
        ),
      );

      expect(find.text('开放讨论卡片'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('predict-skip')));
      await tester.pumpAndSettle();

      expect(picked, isEmpty);
      expect(find.text('开放讨论卡片'), findsOneWidget);
      expect(find.byKey(const ValueKey('predict-explanation')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('handles counter-intuitive mismatch, reset, and nesting ClozeRecallLabWidget', (tester) async {
      final cloze = EduLabClozeRecallSpec.tryParse({
        'type': 'cloze_recall',
        'prompt': '边际分析要点',
        'text': '竞争厂商均衡条件为 {{MR = MC}}。',
      })!;
      final picked = <int>[];

      await tester.pumpWidget(
        _wrap(
          EduPredictGateCard(
            challenge: challenge,
            onPicked: picked.add,
            child: ClozeRecallLabWidget(spec: cloze),
          ),
        ),
      );

      expect(find.text('边际分析要点'), findsNothing);

      // Pick mismatched option 0.
      await tester.tap(find.byKey(const ValueKey('predict-option-0')));
      await tester.pumpAndSettle();

      expect(picked, [0]);
      expect(find.textContaining('反直觉发现'), findsOneWidget);
      expect(find.text('边际分析要点'), findsOneWidget);

      // Reset masks child again.
      await tester.tap(find.byKey(const ValueKey('predict-reset')));
      await tester.pumpAndSettle();
      expect(find.text('边际分析要点'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
