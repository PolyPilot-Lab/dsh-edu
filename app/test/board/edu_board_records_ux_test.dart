import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/ui/edu/edu_bookshelf_drawer.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fonts.dart';

const _sampleBoardJson = r'''
{
  "id": "board-calc-01",
  "title": "导数与切线直觉",
  "subject": "高等数学",
  "reveal": "step",
  "columns": [
    {
      "id": "c1",
      "title": "概念与推导",
      "steps": [
        {
          "id": "s1",
          "kind": "problem",
          "title": "观察切线斜率变化",
          "body": "求 $f(x)=x^2$ 在 $x_0=1$ 处的切线方程。",
          "source": { "file": "高数期末模拟卷A.pdf", "page": "P.3" },
          "lab": { "type": "tangent", "coefficient": 1, "power": 2, "at": 1 }
        },
        {
          "id": "s2",
          "kind": "derivation",
          "title": "幂函数求导法则",
          "body": "把指数搬到前面得到 $f'(x)=2x$。"
        },
        {
          "id": "s3",
          "kind": "result",
          "title": "写出点斜式切线",
          "body": "过 $(1,1)$ 且斜率为 $2$，得 $y=2x-1$。"
        }
      ]
    }
  ]
}
''';

String _boardWithLockedExtras({int step = 1}) {
  final board = jsonDecode(_sampleBoardJson) as Map;
  final steps = (board['columns'][0]['steps'] as List).cast<Map>();
  steps[step]['source'] = steps.first.remove('source');
  steps[step]['source']['file'] = '答案 x=4.pdf';
  steps[step]['lab'] = steps.first.remove('lab');
  return jsonEncode(board);
}

void main() {
  group('EduBoardArchive rich explanation records', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('edu_board_records_ux_');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('fromDoc auto-derives summary, labLabels, sourceFileName, and persists them in index.json', () async {
      final doc = parseEduBoard(_sampleBoardJson)!;
      final archive = EduBoardArchive(rootDir: () async => tempDir);

      final snap = EduBoardSnapshot.fromDoc(
        doc,
        rawBoardJson: _sampleBoardJson,
        sessionId: 'sess-1',
        revealedCount: 2,
        updatedAt: '2027-01-01T06:00:00Z',
      );
      expect(snap.summary, '观察切线斜率变化 → 幂函数求导法则');
      expect(snap.labLabels, ['切线可动实验']);
      expect(snap.sourceFileName, '高数期末模拟卷A.pdf');
      expect(snap.sourceFileExt, 'PDF');

      await archive.saveSnapshot(snap);

      // Listing from compact index.json retains all rich record metadata without loading payloads.
      final listed = await archive.listSnapshots();
      expect(listed, hasLength(1));
      final meta = listed.single;
      expect(meta.summary, '观察切线斜率变化 → 幂函数求导法则');
      expect(meta.labLabels, ['切线可动实验']);
      expect(meta.sourceFileName, '高数期末模拟卷A.pdf');
      expect(meta.sourceFileExt, 'PDF');
      expect(meta.revealedCount, 2);
      expect(meta.stepCount, 3);
      expect(meta.sessionId, 'sess-1');
    });

    test('summary and index never expose a locked step or an assisted result', () async {
      final raw = _sampleBoardJson.replaceAll('幂函数求导法则', '推导机密').replaceAll('写出点斜式切线', '答案 x=4');
      final doc = parseEduBoard(raw)!;
      final snap = EduBoardSnapshot.fromDoc(doc, rawBoardJson: raw);
      expect(snap.summary, contains('观察切线斜率变化'));
      expect(snap.summary, isNot(contains('推导机密')));
      expect(snap.summary, isNot(contains('答案 x=4')));
      expect(summarizeEduBoardDoc(doc, revealedCount: 3), isNot(contains('答案 x=4')));
      expect(summarizeEduBoardDoc(doc, revealedCount: 0), isNull);
      final hintFirst = parseEduBoard(raw.replaceFirst('"problem"', '"hint"'))!;
      expect(summarizeEduBoardDoc(hintFirst, revealedCount: 1), isNull);

      final archive = EduBoardArchive(rootDir: () async => tempDir);
      await archive.saveSnapshot(snap);
      final index = File('${tempDir.path}/index.json');
      expect(await index.readAsString(), isNot(contains('答案 x=4')));
      await archive.updateRevealedCount(doc.id, 0);
      expect((await archive.listSnapshots()).single.summary, isNull);
      expect((await archive.loadSnapshot(doc.id))!.summary, isNull);
    });

    test('prediction answers stay out of previews, including cached version 2 records', () async {
      final doc = parseEduBoard('''{
        "id":"prediction", "title":"预测", "steps":[{
          "id":"s1", "kind":"problem", "body":"隐藏解答", "say":"隐藏提示",
          "predict":{"question":"选哪个？", "options":["甲","乙"], "correctIndex":0}
        }]
      }''')!;
      expect(doc.steps.single.predict, isNotNull);
      final archive = EduBoardArchive(rootDir: () async => tempDir);
      final snapshot = EduBoardSnapshot.fromDoc(doc);
      expect(snapshot.summary, isNull);
      await archive.saveSnapshot(snapshot);
      final index = File('${tempDir.path}/index.json');
      final payload = Directory('${tempDir.path}/boards').listSync().whereType<File>().single;
      for (final file in [index, payload]) {
        final stored = jsonDecode(await file.readAsString()) as Map;
        final entry = file == index ? stored['entries'][0] : stored['snapshot'];
        entry['visiblePreview'] = {'version': 2, 'revealedCount': 1, 'summary': '隐藏解答'};
        await file.writeAsString(jsonEncode(stored));
      }
      expect((await archive.listSnapshots()).single.summary, isNull);
      expect((await archive.loadSnapshot(doc.id))!.summary, isNull);
      expect(await index.readAsString(), isNot(contains('隐藏')));
    });

    test('source and lab preview follow progress in both directions and exclude assisted steps', () async {
      final raw = _boardWithLockedExtras();
      final snap = EduBoardSnapshot.fromDoc(parseEduBoard(raw)!, rawBoardJson: raw);
      final archive = EduBoardArchive(rootDir: () async => tempDir);
      final index = File('${tempDir.path}/index.json');
      await archive.saveSnapshot(snap);
      Future<void> checkLocked() async {
        for (final record in [(await archive.listSnapshots()).single, (await archive.loadSnapshot(snap.id))!]) {
          expect(record.summary, contains('观察切线斜率变化'));
          expect(record.sourceFileName, isNull);
          expect(record.sourceFileExt, isNull);
          expect(record.labLabels, isEmpty);
        }
        expect(await index.readAsString(), isNot(contains('答案 x=4')));
        expect(await index.readAsString(), isNot(contains('切线可动实验')));
      }

      await checkLocked();
      await archive.updateRevealedCount(snap.id, 2);
      final visible = (await archive.listSnapshots()).single;
      expect(visible.sourceFileName, '答案 x=4.pdf');
      expect(visible.sourceFileExt, 'PDF');
      expect(visible.labLabels, ['切线可动实验']);
      expect(visible.copyWith(revealedCount: 1).sourceFileName, isNull);
      expect(visible.copyWith(revealedCount: 1).labLabels, isEmpty);
      await archive.updateRevealedCount(snap.id, 1);
      await checkLocked();
      final assisted = _boardWithLockedExtras(step: 2);
      final result = EduBoardSnapshot.fromDoc(parseEduBoard(assisted)!, rawBoardJson: assisted, revealedCount: 3);
      expect(result.sourceFileName, isNull);
      expect(result.labLabels, isEmpty);
    });

    test('archive progress counts all 25 steps before the next column', () async {
      final data = jsonDecode(_boardWithLockedExtras()) as Map<String, Object?>;
      final columns = data['columns']! as List;
      final steps = (columns.first['steps'] as List).cast<Map>();
      columns.add({'id': 'answers', 'steps': [steps[1]]});
      columns.first['steps'] = [
        for (var i = 0; i < 25; i++) {'id': 'q$i', 'body': '第 $i 道练习'},
      ];
      final doc = parseEduBoardMap(data, archived: true)!;
      expect(doc.steps, hasLength(26));
      final archive = EduBoardArchive(rootDir: () async => tempDir);
      final snapshot = EduBoardSnapshot.fromDoc(doc);
      await archive.saveSnapshot(snapshot);
      final locked = (await archive.updateRevealedCount(doc.id, 25))!;
      final legacy = locked.toJson()..remove('visiblePreview');
      for (final record in [locked, EduBoardSnapshot.fromJson(legacy)!, (await archive.listSnapshots()).single]) {
        expect(record.sourceFileName, isNull);
        expect(record.labLabels, isEmpty);
      }
      final index = File('${tempDir.path}/index.json');
      expect(await index.readAsString(), isNot(contains('答案 x=4')));
      // A preview cached before the archive parser fix may already contain step 26.
      final payload = Directory('${tempDir.path}/boards').listSync().whereType<File>().single;
      for (final file in [index, payload]) {
        final stored = jsonDecode(await file.readAsString()) as Map;
        final entry = file == index ? stored['entries'][0] : stored['snapshot'];
        entry['visiblePreview'] = {'revealedCount': 25, 'source': '答案 x=4.pdf'};
        await file.writeAsString(jsonEncode(stored));
      }
      expect((await archive.listSnapshots()).single.sourceFileName, isNull);
      expect((await archive.loadSnapshot(doc.id))!.sourceFileName, isNull);
      expect(await index.readAsString(), isNot(contains('答案 x=4')));
      await archive.updateRevealedCount(doc.id, 26);
      final next = (await archive.listSnapshots()).single;
      expect(next.sourceFileName, '答案 x=4.pdf');
      expect(next.labLabels, ['切线可动实验']);
      await archive.updateRevealedCount(doc.id, 25);
      expect((await archive.loadSnapshot(doc.id))!.sourceFileName, isNull);
    });

    test('same-ID replacements use the new reveal boundary, while appends and reopens preserve progress', () async {
      final archive = EduBoardArchive(rootDir: () async => tempDir);
      final original = parseEduBoard(_sampleBoardJson)!;
      final ink = (EduInkController()..begin(Offset.zero, EduBoardTool.bluePen, 1)..end()).encodeJson();
      await archive.saveSnapshot(EduBoardSnapshot.fromDoc(original, inkJson: ink, revealedCount: 2));
      final replacement = EduBoardSnapshot.fromDoc(parseEduBoard(_boardWithLockedExtras())!);
      // An unverified chat replay cannot replace the archived body. A live replacement can.
      expect(await archive.saveDocument(replacement), isNull);
      expect(await archive.saveDocument(replacement, liveUpdate: true), isNotNull);
      final restored = (await archive.loadSnapshot(original.id))!;
      expect(restored.revealedCount, 1);
      expect(restored.inkJson, ink);
      expect(restored.sourceFileName, isNull);
      expect((await archive.listSnapshots()).single.labLabels, isEmpty);
      expect(await File('${tempDir.path}/index.json').readAsString(), isNot(contains('答案 x=4')));

      await archive.updateRevealedCount(original.id, 2);
      final data = jsonDecode(_boardWithLockedExtras()) as Map;
      data['columns'][0]['steps'].add({'id': 's4', 'body': '补充练习'});
      final extended = EduBoardSnapshot.fromDoc(parseEduBoard(jsonEncode(data))!);
      await archive.saveDocument(extended);
      await archive.saveDocument(replacement);
      final reopened = (await archive.loadSnapshot(original.id))!;
      expect(reopened.stepCount, 4);
      expect(reopened.revealedCount, 2);
      expect(reopened.inkJson, ink);
      expect(reopened.sourceFileName, '答案 x=4.pdf');
    });

    test('upgrade rebuilds metadata from visible steps without trusting a legacy index or payload', () async {
      final archive = EduBoardArchive(rootDir: () async => tempDir);
      final snap = EduBoardSnapshot.fromDoc(parseEduBoard(_sampleBoardJson)!, rawBoardJson: _sampleBoardJson);
      await archive.saveSnapshot(snap);
      final index = File('${tempDir.path}/index.json');
      final payload = Directory('${tempDir.path}/boards').listSync().whereType<File>().single;
      for (final file in [index, payload]) {
        final data = jsonDecode(await file.readAsString()) as Map;
        final record = (file == index ? data['entries'][0] : data['snapshot']) as Map;
        record
          ..remove('visiblePreview')
          ..['visibleSummary'] = '旧摘要 答案 x=4'
          ..['sourceFileName'] = '答案 x=4.png'
          ..['sourceFileExt'] = 'PNG'
          ..['labLabels'] = ['旧标签 答案 x=4'];
        await file.writeAsString(jsonEncode(data));
      }
      for (final restored in [(await archive.listSnapshots()).single, (await archive.loadSnapshot(snap.id))!]) {
        expect(restored.summary, snap.summary);
        expect(restored.sourceFileName, '高数期末模拟卷A.pdf');
        expect(restored.sourceFileExt, 'PDF');
        expect(restored.labLabels, ['切线可动实验']);
      }
      expect(await index.readAsString(), isNot(contains('答案 x=4')));
    });

    test('saveDocument enriches record metadata without clobbering existing handwritten ink', () async {
      final doc = parseEduBoard(_sampleBoardJson)!;
      final archive = EduBoardArchive(rootDir: () async => tempDir);
      final ink = EduInkController([
        EduInkStroke(
          kind: EduInkKind.red,
          width: 3,
          points: const [Offset(10, 20), Offset(60, 80)],
        ),
      ]);
      final encodedInk = ink.encodeJson();

      await archive.saveSnapshot(
        EduBoardSnapshot(
          id: doc.id,
          title: doc.title,
          subject: doc.subject,
          rawBoardJson: _sampleBoardJson,
          sessionId: 'sess-9',
          inkJson: encodedInk,
          inkStrokeCount: 1,
          revealedCount: 3,
          stepCount: 3,
          updatedAt: '2027-01-01T05:00:00Z',
        ),
      );

      // Background auto-archive arrives without ink and with lower reveal -> keeps ink & reveal=3, adds summary/labs/source.
      final fresh = EduBoardSnapshot.fromDoc(
        doc,
        rawBoardJson: _sampleBoardJson,
        sessionId: 'sess-9',
        revealedCount: 1,
        updatedAt: '2027-01-01T06:10:00Z',
      );
      final merged = (await archive.saveDocument(fresh))!;
      expect(merged.inkStrokeCount, 1);
      expect(merged.inkJson, encodedInk);
      expect(merged.revealedCount, 3);
      expect(merged.summary, isNotNull);
      expect(merged.labLabels, ['切线可动实验']);
      expect(merged.sourceFileName, '高数期末模拟卷A.pdf');
      expect(merged.sessionId, 'sess-9');
    });

    test('loads legacy index.json entries missing rich fields safely', () async {
      final indexFile = File('${tempDir.path}/index.json');
      await indexFile.writeAsString(
        jsonEncode({
          'version': 1,
          'entries': [
            {
              'id': 'legacy-1',
              'fileName': 'legacy-1.json',
              'title': '旧版白板',
              'summary': '旧缓存 → 答案 x=4',
              'sourceFileName': '答案 x=4.pdf',
              'sourceFileExt': 'PDF',
              'labLabels': ['切线可动实验'],
              'subject': '代数',
              'revealedCount': 1,
              'surface': 'chalkboard',
              'stepCount': 2,
              'inkStrokeCount': 4,
              'updatedAt': '2026-12-30T10:00:00Z',
            },
          ],
        }),
      );

      final archive = EduBoardArchive(rootDir: () async => tempDir);
      final listed = await archive.listSnapshots();
      expect(listed, hasLength(1));
      expect(listed.single.title, '旧版白板');
      expect(listed.single.summary, isNull);
      expect(listed.single.labLabels, isEmpty);
      expect(listed.single.sourceFileName, isNull);
    });
  });

  group('formatEduRecordTimeLabel', () {
    test('formats relative Chinese timestamps cleanly', () {
      final now = DateTime(2027, 1, 1, 14, 30);
      expect(formatEduRecordTimeLabel(DateTime(2027, 1, 1, 14, 30), now), '刚刚');
      expect(formatEduRecordTimeLabel(DateTime(2027, 1, 1, 14, 18), now), '12分钟前');
      expect(formatEduRecordTimeLabel(DateTime(2027, 1, 1, 9, 5), now), '今天 09:05');
      expect(formatEduRecordTimeLabel(DateTime(2026, 12, 31, 20, 0), now), '昨天');
      expect(formatEduRecordTimeLabel(DateTime(2026, 12, 29, 10, 0), now), '3天前');
      expect(formatEduRecordTimeLabel(DateTime(2026, 11, 12, 10, 0), now), '2026/11/12');
    });
  });

  group('EduBookshelfDrawerBody rich whiteboard record cards', () {
    testWidgets('locked filenames and lab badges are absent from the shelf and accessibility tree', (tester) async {
      final raw = _boardWithLockedExtras();
      final snap = EduBoardSnapshot.fromDoc(parseEduBoard(raw)!, rawBoardJson: raw);
      await tester.pumpWidget(MaterialApp(
        theme: withTestFonts(buildLightTheme()),
        home: Scaffold(
          body: EduBookshelfDrawerBody(
            subjects: [
              EduDrawerSubjectGroup(
                id: 'math',
                name: '高等数学',
                boards: [
                  EduDrawerBoardItem(
                    id: snap.id,
                    title: snap.title,
                    stepCount: snap.stepCount,
                    inkCount: snap.inkStrokeCount,
                    revealedCount: snap.revealedCount,
                    summary: snap.summary,
                    labLabels: snap.labLabels,
                    sourceFileName: snap.sourceFileName,
                  ),
                ],
              ),
            ],
            onOpenBoard: (_) {},
            chatsFallback: const SizedBox.shrink(),
          ),
        ),
      ));
      await tester.pump();
      expect(find.text(snap.title), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(snap.title)), findsWidgets);
      expect(find.textContaining('答案 x=4'), findsNothing);
      expect(find.text('切线可动实验'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('答案 x=4|切线可动实验')), findsNothing);
    });

    testWidgets('hides board details (summary, lab, source) and keeps metadata only without overflow', (
      tester,
    ) async {
      final raw = _sampleBoardJson.replaceFirst('写出点斜式切线', '答案 x=4');
      final snap = EduBoardSnapshot.fromDoc(parseEduBoard(raw)!, rawBoardJson: raw, revealedCount: 2);
      final subjects = [
        EduDrawerSubjectGroup(
          id: 'subj-math',
          name: '高等数学',
          boards: [
            EduDrawerBoardItem(
              id: 'b-rich',
              title: '导数与切线直觉',
              stepCount: 5,
              revealedCount: 2,
              inkCount: 8,
              summary: snap.summary,
              labLabels: snap.labLabels,
              sourceFileName: snap.sourceFileName,
              updatedAtLabel: '5分钟前',
              sessionId: 's1',
            ),
            // Two boards can explain the same question in one session.
            const EduDrawerBoardItem(
              id: 'b-alternative',
              title: '导数与切线直觉',
              stepCount: 3,
              inkCount: 0,
              sessionId: 's1',
            ),
          ],
        ),
      ];

      for (final brightness in Brightness.values) {
        for (final width in [232.0, 260.0, 280.0, 340.0]) {
          tester.view.devicePixelRatio = 2;
          tester.view.physicalSize = Size(width * 2, 760 * 2);
          addTearDown(tester.view.reset);

          await tester.pumpWidget(
            MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: withTestFonts(buildLightTheme()),
              darkTheme: withTestFonts(buildDarkTheme()),
              themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(width <= 280.0 ? 1.35 : 1.0),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: Scaffold(
                body: SizedBox(
                  width: width,
                  height: 760,
                  child: EduBookshelfDrawerBody(
                    subjects: subjects,
                    onOpenBoard: (_) {},
                    chatsFallback: const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull, reason: 'overflow at $width ($brightness)');
          // Detail prose, lab pills, and source file badges are omitted from both UI and semantics.
          expect(find.byKey(const ValueKey('edu-board-summary-2:s1:b-rich')), findsNothing);
          expect(find.textContaining('观察切线斜率变化'), findsNothing);
          expect(find.textContaining('答案 x=4'), findsNothing);
          expect(find.byKey(const ValueKey('edu-board-lab-2:s1:b-rich')), findsNothing);
          expect(find.text('切线可动实验'), findsNothing);
          expect(find.byKey(const ValueKey('edu-board-source-2:s1:b-rich')), findsNothing);
          expect(find.text('高数期末模拟卷A.pdf'), findsNothing);
          expect(find.bySemanticsLabel(RegExp('观察切线斜率变化|答案 x=4|切线可动实验|高数期末模拟卷A')), findsNothing);
          expect(find.bySemanticsLabel('导数与切线直觉，已讲 2/5步，8 笔手写，5分钟前'), findsOneWidget);

          // Compact metadata remains cleanly visible without duplicating the section eyebrow prefix.
          expect(find.text('导数与切线直觉'), findsNWidgets(2));
          expect(find.text('2 条白板笔记'), findsOneWidget);
          expect(tester.widget<Text>(find.byKey(const ValueKey('edu-subject-pending-subj-math'))).data, '2 条白板笔记');
          expect(find.text('已讲 2 题'), findsNothing);

          final eyebrowRow = find.ancestor(of: find.text('白板笔记'), matching: find.byType(Row)).first;
          final eyebrowCount = find.descendant(of: eyebrowRow, matching: find.text('2'));
          expect(eyebrowCount, findsOneWidget);
          expect(find.descendant(of: eyebrowRow, matching: find.textContaining('条白板笔记')), findsNothing);
          expect(
            tester.getRect(find.text('白板笔记')).right,
            lessThanOrEqualTo(tester.getRect(eyebrowCount).left - 5.5),
            reason: 'eyebrow label and count must keep horizontal spacing at $width ($brightness)',
          );

          final richProgress = find.byKey(const ValueKey('edu-board-progress-2:s1:b-rich'));
          final altProgress = find.byKey(const ValueKey('edu-board-progress-2:s1:b-alternative'));
          expect(richProgress, findsOneWidget);
          expect(altProgress, findsOneWidget);
          expect(tester.widget<Text>(richProgress).style?.fontSize, 12);
          expect(tester.widget<Text>(altProgress).style?.fontSize, 12);
          expect(find.text('已讲 2/5步'), findsOneWidget);
          expect(find.text('3步'), findsOneWidget);
          expect(find.byKey(const ValueKey('edu-board-ink-2:s1:b-rich')), findsOneWidget);
          expect(find.text('8笔'), findsOneWidget);
          expect(find.byKey(const ValueKey('edu-board-time-2:s1:b-rich')), findsOneWidget);
          expect(find.text('5分钟前'), findsOneWidget);
        }
      }
    });

    testWidgets(
      'keeps timeless partial-progress boards, high ink counts, large eyebrows, and archived rows overflow-free on narrow viewports',
      (tester) async {
        final subjects = [
          EduDrawerSubjectGroup(
            id: 'subj-narrow',
            name: '高等数学',
            boards: [
              // Timeless board with partial progress + 3-digit ink count must stack to avoid squeezing progress.
              const EduDrawerBoardItem(
                id: 'b-partial-no-time',
                title: '泰勒展开与拉格朗日余项推导',
                stepCount: 5,
                revealedCount: 2,
                inkCount: 128,
                sessionId: 's2',
              ),
              // Timeless board without partial progress + 3-digit ink count must wrap cleanly in the 1-line branch.
              const EduDrawerBoardItem(
                id: 'b-full-no-time',
                title: '格林公式边界条件讨论',
                stepCount: 14,
                inkCount: 128,
                sessionId: 's2',
              ),
              // Pad to 100 boards to stress-test 3-digit eyebrow count spacing at narrow width and large text scale.
              for (var i = 0; i < 98; i++)
                EduDrawerBoardItem(
                  id: 'b-pad-$i',
                  title: '白板条目 $i',
                  stepCount: 2,
                  inkCount: 0,
                  sessionId: 's2',
                ),
            ],
          ),
        ];
        const archivedSubjects = [
          EduDrawerArchivedSubject(
            id: 'arch-math',
            name: '高等数学（上）',
            materialCount: 1,
            boardCount: 2,
          ),
        ];

        for (final brightness in Brightness.values) {
          for (final spec in [
            (width: 232.0, scale: 1.35),
            (width: 260.0, scale: 1.35),
            (width: 264.0, scale: 1.35),
            (width: 232.0, scale: 2.0),
          ]) {
            tester.view.devicePixelRatio = 2;
            tester.view.physicalSize = Size(spec.width * 2, 760 * 2);
            addTearDown(tester.view.reset);

            await tester.pumpWidget(
              MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: withTestFonts(buildLightTheme()),
                darkTheme: withTestFonts(buildDarkTheme()),
                themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(spec.scale),
                    disableAnimations: true,
                  ),
                  child: child!,
                ),
                home: Scaffold(
                  body: SizedBox(
                    width: spec.width,
                    height: 760,
                    child: EduBookshelfDrawerBody(
                      subjects: subjects,
                      archivedSubjects: archivedSubjects,
                      onOpenBoard: (_) {},
                      chatsFallback: const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();
            expect(
              tester.takeException(),
              isNull,
              reason: 'overflow at ${spec.width}dp × ${spec.scale}x ($brightness)',
            );

            // Eyebrow renders numeric count with clean gap instead of repeating '白板笔记'.
            expect(find.text('100 条白板笔记'), findsOneWidget);
            final eyebrowRow = find.ancestor(of: find.text('白板笔记'), matching: find.byType(Row)).first;
            final eyebrowCount = find.descendant(of: eyebrowRow, matching: find.text('100'));
            expect(eyebrowCount, findsOneWidget);
            expect(find.descendant(of: eyebrowRow, matching: find.textContaining('条白板笔记')), findsNothing);
            expect(
              tester.getRect(find.text('白板笔记')).right,
              lessThanOrEqualTo(tester.getRect(eyebrowCount).left - 5.5),
            );

            // Timeless partial-progress board uses the stacked layout (progress below title) and 12dp font size.
            final partialTitle = find.text('泰勒展开与拉格朗日余项推导');
            final partialProgress = find.byKey(const ValueKey('edu-board-progress-2:s2:b-partial-no-time'));
            final partialInk = find.byKey(const ValueKey('edu-board-ink-2:s2:b-partial-no-time'));
            expect(partialTitle, findsOneWidget);
            expect(partialProgress, findsOneWidget);
            expect(partialInk, findsOneWidget);
            expect(tester.widget<Text>(partialProgress).data, '已讲 2/5步');
            expect(tester.widget<Text>(partialProgress).style?.fontSize, 12);
            expect(find.descendant(of: partialInk, matching: find.text('128笔')), findsOneWidget);
            expect(
              tester.getRect(partialProgress).top,
              greaterThanOrEqualTo(tester.getRect(partialTitle).bottom),
              reason: 'partial-progress timeless board should stack progress below title',
            );

            // Timeless non-partial board keeps progress + 3-digit ink pill without overflow.
            final fullProgress = find.byKey(const ValueKey('edu-board-progress-2:s2:b-full-no-time'));
            final fullInk = find.byKey(const ValueKey('edu-board-ink-2:s2:b-full-no-time'));
            expect(fullProgress, findsOneWidget);
            expect(fullInk, findsOneWidget);
            expect(tester.widget<Text>(fullProgress).data, '14步');
            expect(tester.widget<Text>(fullProgress).style?.fontSize, 12);
            expect(find.descendant(of: fullInk, matching: find.text('128笔')), findsOneWidget);
          }
        }

        // Verify archived subject row renders 'N 条白板笔记' cleanly at narrow width.
        tester.view.devicePixelRatio = 2;
        tester.view.physicalSize = const Size(232 * 2, 760 * 2);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: withTestFonts(buildLightTheme()),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.35),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: Scaffold(
              body: SizedBox(
                width: 232,
                height: 760,
                child: EduBookshelfDrawerBody(
                  subjects: const [],
                  archivedSubjects: archivedSubjects,
                  chatsFallback: const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('edu-archived-subjects-toggle')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('1 份资料 · 2 条白板笔记'), findsOneWidget);
        expect(find.textContaining('块白板'), findsNothing);
        expect(find.textContaining('已讲 2 题'), findsNothing);
      },
    );
  });
}
