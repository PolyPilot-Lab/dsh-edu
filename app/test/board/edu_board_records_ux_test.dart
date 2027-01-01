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

    test('upsertSnapshotPreservingInk enriches record metadata without clobbering existing handwritten ink', () async {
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
      final merged = await archive.upsertSnapshotPreservingInk(fresh);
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
    testWidgets('renders summary, step progress, ink count, lab badge, source file badge, and time without overflow', (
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
              labLabels: ['切线可动实验'],
              sourceFileName: '高数期末模拟卷A.pdf',
              updatedAtLabel: '5分钟前',
              sessionId: 's1',
            ),
          ],
        ),
      ];

      for (final brightness in Brightness.values) {
        for (final width in [260.0, 280.0, 340.0]) {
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
                  textScaler: TextScaler.linear(width == 280.0 ? 1.35 : 1.0),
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
          expect(find.byKey(const ValueKey('edu-board-summary-b-rich')), findsOneWidget);
          expect(find.textContaining('答案 x=4'), findsNothing);
          expect(find.bySemanticsLabel(RegExp('答案 x=4')), findsNothing);
          expect(find.byKey(const ValueKey('edu-board-progress-b-rich')), findsOneWidget);
          expect(find.text('已讲 2/5步'), findsOneWidget);
          expect(find.byKey(const ValueKey('edu-board-ink-b-rich')), findsOneWidget);
          expect(find.text('8笔'), findsOneWidget);
          expect(find.byKey(const ValueKey('edu-board-lab-b-rich')), findsOneWidget);
          expect(find.text('切线可动实验'), findsOneWidget);
          expect(find.byKey(const ValueKey('edu-board-source-b-rich')), findsOneWidget);
          expect(find.text('PDF'), findsOneWidget);
          expect(find.text('高数期末模拟卷A.pdf'), findsOneWidget);
          expect(find.byKey(const ValueKey('edu-board-time-b-rich')), findsOneWidget);
          expect(find.text('5分钟前'), findsOneWidget);
        }
      }
    });
  });
}
