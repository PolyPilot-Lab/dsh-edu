import 'dart:async';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_exporter.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_store.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/board/edu_board_block.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_study.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _source = '''
{"id":"board","title":"Test","columns":[
  {"title":"Start","steps":[
    {"id":"q","kind":"problem","body":"Question"},
    {"id":"h","kind":"hint","body":"Hidden hint"},
    {"id":"a","kind":"result","body":"Hidden result","why":"Hidden explanation"}
  ]},
  {"title":"Hidden chapter","steps":[{"id":"end","kind":"concept","body":"Last card"}]}
]}
''';

const _protected = '''
{"id":"protected","title":"Test","steps":[
  {"id":"a","kind":"result","title":"Hidden title","body":"Hidden answer","formula":"Hidden formula"}
]}
''';

class _Study extends EduBoardStudy {
  _Study() : super(ProviderContainer(), null);

  final requests = <String>[];
  final writes = <Completer<bool>>[];
  final credited = <String>[];

  @override
  Future<bool> reveal(EduBoardDoc doc, EduBoardStep step) {
    requests.add(step.id);
    final write = Completer<bool>();
    writes.add(write);
    return write.future;
  }
}

Widget _wrap(Widget home) => ProviderScope(
  child: MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: const Locale('zh'),
    theme: buildLightTheme(),
    home: home,
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Study study;
  final doc = parseEduBoard(_source)!;
  final archive = EduBoardArchive(rootDir: () async => throw StateError('Use the preferences fallback'));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    study = _Study();
    addTearDown(study.container.dispose);
  });

  Future<void> open(
    WidgetTester tester,
    EduBoardDoc board, {
    List<EduBoardCue> cues = const [],
    bool streaming = false,
  }) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _wrap(
        EduBoardPage(
          doc: board,
          study: study,
          archive: archive,
          isStreaming: streaming,
          initialCues: cues,
          onAssistReveal: (step) => study.credited.add(step.id),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  EduBoardCanvas canvas(WidgetTester tester) => tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));

  testWidgets('first result stays hidden on a failed write and can be retried', (tester) async {
    await open(tester, parseEduBoard(_protected)!);
    expect(find.byType(EduBoardCanvas), findsNothing);
    expect(study.requests, ['a']);
    study.writes.single.complete(false);
    await tester.pumpAndSettle();
    expect(find.byType(EduBoardCanvas), findsNothing);
    expect(study.credited, isEmpty);
    await tester.tap(find.byKey(const ValueKey('edu-board-retry-reveal')));
    await tester.pumpAndSettle();
    expect(study.requests, ['a', 'a']);
    study.writes.last.complete(true);
    await tester.pumpAndSettle();
    expect(canvas(tester).layout.steps.keys, ['a']);
    expect(study.credited, ['a']);
  });

  for (final control in ['edu-board-chapter-1', 'edu-board-reveal-all']) {
    testWidgets('$control waits for every crossed hint and result and shares pending writes', (tester) async {
      await open(tester, doc);
      final button = find.byKey(ValueKey(control));
      await tester.tap(button);
      await tester.tap(button);
      await tester.pump();
      expect(study.requests, ['h']);
      expect(canvas(tester).layout.steps.keys, ['q']);
      expect(canvas(tester).activeStepId, 'q');
      study.writes.single.complete(true);
      await tester.pump();
      expect(study.requests, ['h', 'a']);
      expect(canvas(tester).layout.steps.keys, isNot(contains('a')));
      study.writes.last.complete(true);
      await tester.pumpAndSettle();
      expect(canvas(tester).layout.steps.keys, ['q', 'h', 'a', 'end']);
      expect(study.credited, ['h', 'a']);
      if (control == 'edu-board-chapter-1') expect(canvas(tester).activeStepId, 'end');
    });
  }

  testWidgets('restored progress cannot bypass the ledger', (tester) async {
    await EduBoardStore.saveRevealedCount(doc.id, 4);
    await open(tester, doc);
    expect(study.requests, ['h']);
    expect(canvas(tester).layout.steps.keys, ['q']);
    study.writes.single.complete(false);
    await tester.pumpAndSettle();
    expect(canvas(tester).layout.steps.keys, ['q']);
    expect(study.credited, isEmpty);
  });

  testWidgets('a teacher cue cannot focus a hidden later card after its write was rejected', (tester) async {
    await open(
      tester,
      doc,
      cues: const [EduBoardCue(id: 'jump', kind: EduCueKind.focus, stepId: 'end')],
    );
    expect(study.requests, ['h']);
    expect(canvas(tester).activeStepId, 'q');
    study.writes.single.complete(false);
    await tester.pumpAndSettle();
    expect(canvas(tester).activeStepId, 'q');
    expect(canvas(tester).layout.steps.keys, ['q']);
  });

  testWidgets('a stale stream approval cannot reveal or credit steps on the next board', (tester) async {
    await open(tester, visibleBoardForExport(doc, 1), streaming: true);
    await open(tester, doc, streaming: true);
    expect(study.requests, ['h']);
    expect(canvas(tester).layout.steps.keys, ['q']);
    await open(tester, doc.copyWith(id: 'elsewhere'));
    study.writes.single.complete(true);
    await tester.pumpAndSettle();
    expect(canvas(tester).layout.steps.keys, ['q']);
    expect(study.credited, isEmpty);
    expect(study.requests, ['h']);
  });

  testWidgets('chat preview suppresses the first protected title, formula and body', (tester) async {
    await tester.pumpWidget(_wrap(const Scaffold(body: EduBoardBlock(source: _protected))));
    await tester.pumpAndSettle();
    expect(find.textContaining('Hidden'), findsNothing);
    expect(find.byKey(const ValueKey('edu-board-open')), findsOneWidget);
  });

  test('both study sheet formats contain only visible steps, columns and cue notes', () {
    final withCue = parseEduBoard(
      _source.replaceFirst(
        '"body":"Question"',
        '"body":"Question","cues":[{"kind":"circle","stepId":"a","note":"Hidden cue"}]',
      ),
    )!;
    final visible = visibleBoardForExport(withCue, 1);
    for (final text in [exportBoardToMarkdown(visible), exportBoardToHtml(visible)]) {
      expect(text, contains('Question'));
      expect(text, isNot(contains('Hidden')));
      expect(text, isNot(contains('Last card')));
    }
    expect(exportBoardToMarkdown(visibleBoardForExport(withCue, 4)), contains('Hidden cue'));
  });
}
