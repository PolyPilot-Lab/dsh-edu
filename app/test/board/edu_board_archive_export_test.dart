import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_exporter.dart';
import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;

const _sampleBoardJson = r'''
{
  "id": "calc-tangent-01",
  "title": "导数切线与定积分",
  "subject": "高等数学",
  "ledgerKey": "calc.derivative.tangent",
  "reveal": "step",
  "columns": [
    {
      "id": "c1",
      "title": "一、切线方程推导",
      "steps": [
        {
          "id": "s1",
          "kind": "problem",
          "title": "求曲线切线",
          "body": "求 **f(x) = x^2** 在 `x_0 = 1` 处的切线方程。",
          "formula": "f(x) = x^2, \\quad x_0 = 1",
          "lab": {"type": "tangent", "coefficient": 1, "power": 2, "at": 1}
        },
        {
          "id": "s2",
          "kind": "derivation",
          "title": "求导并代入点斜式",
          "body": "先对原函数求导得到斜率，再用点斜式写出切线。",
          "formula": "f'(x) = 2x \\implies y - 1 = 2(x - 1)",
          "why": "切点必须在曲线上，切勿把曲线外一点直接代入导数当切点！",
          "cues": [{"kind": "circle", "note": "注意切点在曲线上"}]
        }
      ]
    },
    {
      "id": "c2",
      "title": "二、积分几何意义",
      "steps": [
        {
          "id": "s3",
          "kind": "result",
          "title": "中点矩形逼近面积",
          "body": "当分段数增大时，中点黎曼和趋近于精确积分。",
          "formula": "\\int_0^2 3x^2\\,dx = 8",
          "lab": {"type": "integral", "coefficient": 3, "power": 2, "lower": 0, "upper": 2, "divisions": 8}
        }
      ]
    }
  ]
}
''';

List<EduInkStroke> _buildSampleStrokes() {
  final ink = EduInkController();
  // 1. Blue freehand stroke near step 1
  ink.begin(const Offset(80, 90), EduBoardTool.bluePen, 1.0);
  ink.move(const Offset(110, 95));
  ink.move(const Offset(150, 102));
  ink.move(const Offset(190, 98));
  ink.end();

  // 2. Red arrow stroke pointing at step 2 formula
  ink.begin(const Offset(90, 320), EduBoardTool.redPen, 1.0, shape: EduStrokeShape.arrow);
  ink.move(const Offset(210, 360));
  ink.end();

  // 3. Highlighter stroke across step 3
  ink.begin(const Offset(490, 110), EduBoardTool.highlighter, 1.0);
  ink.move(const Offset(560, 112));
  ink.move(const Offset(640, 110));
  ink.end();

  // 4. Unassigned margin scratch stroke far outside cards
  ink.begin(const Offset(1400, 900), EduBoardTool.bluePen, 1.0);
  ink.move(const Offset(1440, 920));
  ink.end();

  return ink.strokes;
}

void main() {
  group('EduBoardArchive', () {
    late Directory tempRoot;
    late EduBoardArchive archive;
    late DateTime fakeNow;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('edu_board_archive_test_');
      fakeNow = DateTime.utc(2026, 5, 1, 10, 0, 0);
      archive = EduBoardArchive(
        rootDir: () async => Directory('${tempRoot.path}${Platform.pathSeparator}edu_boards'),
        clock: () => fakeNow,
      );
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('atomic saveSnapshot, loadSnapshot, and clean on-disk layout', () async {
      final doc = parseEduBoard(_sampleBoardJson)!;
      final ink = EduInkController(_buildSampleStrokes());
      final snap = EduBoardSnapshot.fromDoc(
        doc,
        rawBoardJson: _sampleBoardJson,
        sessionId: 'sess-101',
        inkJson: ink.encodeJson(),
        revealedCount: 2,
        surface: EduBoardSurface.gridPaper,
        updatedAt: '2026-05-01T10:00:00.000Z',
      );

      final saved = await archive.saveSnapshot(snap);
      expect(saved.id, 'calc-tangent-01');
      expect(saved.stepCount, 3);
      expect(saved.inkStrokeCount, 4);
      expect(saved.hasInk, isTrue);
      expect(saved.hasBoardPayload, isTrue);

      final loaded = await archive.loadSnapshot('calc-tangent-01', sessionId: snap.sessionId);
      expect(loaded, equals(saved));
      expect(loaded!.parseBoardDoc()!.steps, hasLength(3));
      expect(loaded.decodeInkStrokes(), hasLength(4));

      // Verify atomic layout: index.json + boards/<safeId>.json with zero leftover .tmp files.
      final archiveDir = Directory('${tempRoot.path}${Platform.pathSeparator}edu_boards');
      final indexFile = File('${archiveDir.path}${Platform.pathSeparator}index.json');
      final boardsDir = Directory('${archiveDir.path}${Platform.pathSeparator}boards');
      expect(indexFile.existsSync(), isTrue);
      expect(boardsDir.existsSync(), isTrue);

      final indexData = jsonDecode(indexFile.readAsStringSync()) as Map<String, Object?>;
      final entries = indexData['entries']! as List<Object?>;
      expect(entries, hasLength(1));
      final entryMap = entries.first! as Map<String, Object?>;
      expect(entryMap.containsKey('rawBoardJson'), isFalse);
      expect(entryMap.containsKey('inkJson'), isFalse);

      final allFiles = archiveDir.listSync(recursive: true).whereType<File>().toList();
      expect(allFiles.where((f) => f.path.endsWith('.tmp')), isEmpty);
    });

    test('listSnapshots sorts newest-first, filters by subject, and supports includePayload', () async {
      await archive.saveSnapshot(
        const EduBoardSnapshot(
          id: 'math-1',
          title: '微积分一',
          subject: '高等数学',
          rawBoardJson: _sampleBoardJson,
          stepCount: 3,
          updatedAt: '2026-05-01T08:00:00.000Z',
        ),
      );
      await archive.saveSnapshot(
        const EduBoardSnapshot(
          id: 'phys-1',
          title: '牛顿力学',
          subject: 'Physics',
          rawBoardJson: '{"title":"牛顿力学","steps":[{"title":"F=ma","body":"牛顿第二定律"}]}',
          stepCount: 1,
          updatedAt: '2026-05-01T12:00:00.000Z',
        ),
      );
      await archive.saveSnapshot(
        const EduBoardSnapshot(
          id: 'math-2',
          title: '微积分二',
          subject: '高等数学',
          rawBoardJson: _sampleBoardJson,
          stepCount: 3,
          updatedAt: '2026-05-01T10:00:00.000Z',
        ),
      );

      final all = await archive.listSnapshots();
      expect(all.map((s) => s.id).toList(), ['phys-1', 'math-2', 'math-1']);
      // Default index listing omits heavy payloads.
      expect(all.first.rawBoardJson, isEmpty);

      final mathOnly = await archive.listSnapshots(subject: '  高等数学 ');
      expect(mathOnly.map((s) => s.id).toList(), ['math-2', 'math-1']);

      final physicsCaseInsensitive = await archive.listSnapshots(subject: 'physics', includePayload: true);
      expect(physicsCaseInsensitive, hasLength(1));
      expect(physicsCaseInsensitive.single.id, 'phys-1');
      expect(physicsCaseInsensitive.single.rawBoardJson, contains('牛顿第二定律'));
    });

    test('updateInk, updateRevealedCount, and deleteSnapshot update payload and index atomically', () async {
      await archive.saveSnapshot(
        const EduBoardSnapshot(
          id: 'board-u1',
          title: '更新测试',
          subject: '线代',
          rawBoardJson: _sampleBoardJson,
          stepCount: 3,
          revealedCount: 1,
          updatedAt: '2026-05-01T09:00:00.000Z',
        ),
      );

      final ink = EduInkController(_buildSampleStrokes());
      fakeNow = DateTime.utc(2026, 5, 1, 11, 30, 0);
      final inkUpdated = await archive.updateInk('board-u1', ink.encodeJson(), ink.strokes.length);
      expect(inkUpdated, isNotNull);
      expect(inkUpdated!.inkStrokeCount, 4);
      expect(inkUpdated.updatedAt, '2026-05-01T11:30:00.000Z');

      fakeNow = DateTime.utc(2026, 5, 1, 11, 45, 0);
      final revealUpdated = await archive.updateRevealedCount('board-u1', 3);
      expect(revealUpdated, isNotNull);
      expect(revealUpdated!.revealedCount, 3);
      expect(revealUpdated.inkStrokeCount, 4);

      // Clamps negative reveal counts to 0 and returns null for unknown IDs.
      final clamped = await archive.updateRevealedCount('board-u1', -5);
      expect(clamped!.revealedCount, 0);
      expect(await archive.updateInk('missing-id', '[]', 0), isNull);
      expect(await archive.updateRevealedCount('missing-id', 2), isNull);

      // Verify index matches latest metadata.
      final listed = await archive.listSnapshots();
      expect(listed.single.inkStrokeCount, 4);
      expect(listed.single.revealedCount, 0);

      // Delete removes both file and index entry.
      expect(await archive.deleteSnapshot('board-u1'), isTrue);
      expect(await archive.deleteSnapshot('board-u1'), isFalse);
      expect(await archive.loadSnapshot('board-u1'), isNull);
      expect(await archive.listSnapshots(), isEmpty);
    });

    test('path traversal IDs are strictly sanitized and cannot escape boards/', () async {
      expect(() => EduBoardArchive.sanitizeBoardId('   '), throwsArgumentError);

      final trickyIds = [
        '../../etc/passwd',
        '../index.json',
        r'..\..\windows\system32\config',
        '/absolute/path/evil',
        '...',
        'a/b',
        'a_b',
        '高数-微积分/第一讲',
      ];

      final sanitizedSet = <String>{};
      for (final id in trickyIds) {
        final safe = EduBoardArchive.sanitizeBoardId(id);
        expect(safe, matches(RegExp(r'^[A-Za-z0-9_-]+$')));
        expect(safe.contains('..'), isFalse);
        expect(safe.contains('/'), isFalse);
        expect(safe.contains(r'\'), isFalse);
        expect(sanitizedSet.add(safe), isTrue, reason: 'No hash collisions for $id');

        await archive.saveSnapshot(
          EduBoardSnapshot(
            id: id,
            title: 'Board $id',
            rawBoardJson: '{}',
            updatedAt: fakeNow.toIso8601String(),
          ),
        );
      }

      // Every single saved board round-trips cleanly and lives strictly inside edu_boards/boards/.
      for (final id in trickyIds) {
        final loaded = await archive.loadSnapshot(id);
        expect(loaded, isNotNull);
        expect(loaded!.id, id);
      }

      // Nothing leaked into tempRoot outside edu_boards/, and index.json is still valid JSON.
      final topEntries = tempRoot.listSync();
      expect(topEntries, hasLength(1));
      expect(topEntries.single.path, endsWith('edu_boards'));

      final indexFile = File('${tempRoot.path}${Platform.pathSeparator}edu_boards${Platform.pathSeparator}index.json');
      final decodedIndex = jsonDecode(indexFile.readAsStringSync()) as Map<String, Object?>;
      expect((decodedIndex['entries']! as List).length, trickyIds.length);
    });

    test('evicts oldest snapshots beyond maxSnapshots and cleans up payload files', () async {
      final bounded = EduBoardArchive(
        rootDir: () async => Directory('${tempRoot.path}${Platform.pathSeparator}bounded'),
        maxSnapshots: 4,
      );

      for (var i = 1; i <= 7; i++) {
        await bounded.saveSnapshot(
          EduBoardSnapshot(
            id: 'b$i',
            title: 'Board $i',
            rawBoardJson: '{}',
            updatedAt: DateTime.utc(2026, 5, 1, 0, i, 0).toIso8601String(),
          ),
        );
      }

      final listed = await bounded.listSnapshots();
      expect(listed.map((s) => s.id).toList(), ['b7', 'b6', 'b5', 'b4']);
      expect(await bounded.loadSnapshot('b1'), isNull);
      expect(await bounded.loadSnapshot('b3'), isNull);
      expect(await bounded.loadSnapshot('b4'), isNotNull);

      final boardsDir = Directory(
        '${tempRoot.path}${Platform.pathSeparator}bounded${Platform.pathSeparator}boards',
      );
      expect(boardsDir.listSync().whereType<File>().length, 4);
    });

    test('rejects payloads exceeding sanity byte caps', () async {
      final oversizedBoard = 'x' * (EduBoardArchive.maxRawBoardBytes + 1);
      await expectLater(
        archive.saveSnapshot(
          EduBoardSnapshot(
            id: 'too-big',
            title: 'Too Big',
            rawBoardJson: oversizedBoard,
            updatedAt: fakeNow.toIso8601String(),
          ),
        ),
        throwsArgumentError,
      );

      final oversizedInk = 'y' * (EduBoardArchive.maxInkJsonBytes + 1);
      await expectLater(
        archive.saveSnapshot(
          EduBoardSnapshot(
            id: 'too-big-ink',
            title: 'Too Big Ink',
            rawBoardJson: '{}',
            inkJson: oversizedInk,
            updatedAt: fakeNow.toIso8601String(),
          ),
        ),
        throwsArgumentError,
      );
    });

    test('rebuilds index automatically if index.json is corrupted or missing', () async {
      await archive.saveSnapshot(
        const EduBoardSnapshot(
          id: 'recover-1',
          title: '自愈板书',
          subject: '物理',
          rawBoardJson: '{}',
          updatedAt: '2026-05-01T10:00:00.000Z',
        ),
      );

      final indexFile = File(
        '${tempRoot.path}${Platform.pathSeparator}edu_boards${Platform.pathSeparator}index.json',
      );
      indexFile.writeAsStringSync('{corrupt-json!!!');

      final rebuilt = await archive.listSnapshots();
      expect(rebuilt, hasLength(1));
      expect(rebuilt.single.id, 'recover-1');
      expect(rebuilt.single.subject, '物理');
    });

    test('migrateLegacyInk migrates valid ink safely, ignores corrupt data, and preserves newer ink', () async {
      // Corrupt or empty legacy data is a safe no-op.
      expect(
        await archive.migrateLegacyInk('legacy-bad', legacyInkJson: '{not valid json', legacyReveal: null),
        isNull,
      );
      expect(await archive.listSnapshots(), isEmpty);

      // Valid legacy strokes + reveal create a new snapshot seamlessly.
      final legacyInk = EduInkController(_buildSampleStrokes()).encodeJson();
      final migrated = await archive.migrateLegacyInk(
        'legacy-board-1',
        legacyInkJson: legacyInk,
        legacyReveal: 3,
        title: '旧版板书',
        subject: '高数',
      );
      expect(migrated, isNotNull);
      expect(migrated!.inkStrokeCount, 4);
      expect(migrated.revealedCount, 3);
      expect(migrated.decodeInkStrokes(), hasLength(4));

      // Existing snapshot without ink inherits legacy ink without losing board JSON.
      await archive.saveSnapshot(
        const EduBoardSnapshot(
          id: 'existing-no-ink',
          title: '已有板书',
          subject: '线代',
          rawBoardJson: _sampleBoardJson,
          stepCount: 3,
          revealedCount: 0,
          updatedAt: '2026-05-01T09:00:00.000Z',
        ),
      );
      final merged = await archive.migrateLegacyInk(
        'existing-no-ink',
        legacyInkJson: legacyInk,
        legacyReveal: 2,
      );
      expect(merged, isNotNull);
      expect(merged!.rawBoardJson, _sampleBoardJson);
      expect(merged.inkStrokeCount, 4);
      expect(merged.revealedCount, 2);

      // Calling migrateLegacyInk again with older single-stroke data must NOT overwrite existing 4 strokes.
      final singleInk = EduInkController()
        ..begin(const Offset(10, 10), EduBoardTool.bluePen, 1.0)
        ..move(const Offset(40, 40))
        ..end();
      final untouched = await archive.migrateLegacyInk(
        'existing-no-ink',
        legacyInkJson: singleInk.encodeJson(),
        legacyReveal: 1,
      );
      expect(untouched!.inkStrokeCount, 4);
      expect(untouched.revealedCount, 2);

      // Passing stepCount repairs an existing 0-step snapshot without clobbering existing ink/reveal.
      final repaired = await archive.migrateLegacyInk(
        'legacy-board-1',
        legacyInkJson: singleInk.encodeJson(),
        legacyReveal: 1,
        stepCount: 4,
      );
      expect(repaired, isNotNull);
      expect(repaired!.stepCount, 4);
      expect(repaired.inkStrokeCount, 4);
      expect(repaired.revealedCount, 3);

      // Passing stepCount when creating a snapshot without rawBoardJson records it directly.
      final freshWithStepCount = await archive.migrateLegacyInk(
        'legacy-board-steps',
        legacyInkJson: legacyInk,
        legacyReveal: 2,
        stepCount: 5,
      );
      expect(freshWithStepCount, isNotNull);
      expect(freshWithStepCount!.stepCount, 5);

      final withPayload = await archive.migrateLegacyInk(
        'calc-tangent-01',
        legacyReveal: 1,
        rawBoardJson: _sampleBoardJson,
        stepCount: 4,
      );
      expect(withPayload!.stepCount, 3);

      // Existing non-zero stepCount is preserved even when a different stepCount is supplied.
      final preservedSteps = await archive.migrateLegacyInk(
        'existing-no-ink',
        legacyInkJson: singleInk.encodeJson(),
        legacyReveal: 1,
        stepCount: 9,
      );
      expect(preservedSteps!.stepCount, 3);
    });

    for (final existing in [true, false]) {
      test('unparseable legacy payload allows a valid same-size replay (existing=$existing)', () async {
        const invalid = EduBoardSnapshot(
          id: 'calc-tangent-01',
          title: '旧卡片',
          rawBoardJson: '{"type":"step","body":"x"}',
          updatedAt: '2026-05-01T09:00:00.000Z',
          stepCount: 0,
          revealedCount: 0,
        );
        expect(invalid.parseBoardDoc(), isNull);
        if (existing) await archive.saveSnapshot(invalid);
        final ink = EduInkController(_buildSampleStrokes()).encodeJson();
        final migrated = await archive.migrateLegacyInk(
          invalid.id,
          rawBoardJson: invalid.rawBoardJson,
          legacyInkJson: ink,
          legacyReveal: 1,
          stepCount: 3,
        );
        expect(migrated!.rawBoardJson, invalid.rawBoardJson);
        final saved = await archive.saveDocument(invalid.copyWith(rawBoardJson: _sampleBoardJson, stepCount: 3));
        expect(saved?.parseBoardDoc()?.steps, hasLength(3));
        expect(saved!.decodeInkStrokes(), hasLength(4));
        expect(migrated.stepCount, 0);
      });
    }

    test('serializes concurrent save, updateInk, and updateRevealedCount cleanly', () async {
      final ink = EduInkController(_buildSampleStrokes());
      await Future.wait([
        archive.saveSnapshot(
          const EduBoardSnapshot(
            id: 'concurrent-1',
            title: '并发测试',
            subject: '高数',
            rawBoardJson: _sampleBoardJson,
            stepCount: 3,
            revealedCount: 1,
            updatedAt: '2026-05-01T10:00:00.000Z',
          ),
        ),
        archive.updateInk('concurrent-1', ink.encodeJson(), ink.strokes.length),
        archive.updateRevealedCount('concurrent-1', 3),
      ]);

      final loaded = await archive.loadSnapshot('concurrent-1');
      expect(loaded, isNotNull);
      expect(loaded!.inkStrokeCount, 4);
      expect(loaded.revealedCount, 3);
      final listed = await archive.listSnapshots();
      expect(listed, hasLength(1));
      expect(listed.single.inkStrokeCount, 4);
      expect(listed.single.revealedCount, 3);
    });
  });

  group('EduBoardExporter', () {
    test('exportBoardToMarkdown outputs crisp study sheet with formulas, pitfalls, labs, and ink summary', () {
      final doc = parseEduBoard(_sampleBoardJson)!;
      final strokes = _buildSampleStrokes();

      final md = exportBoardToMarkdown(
        doc,
        strokes: strokes,
        ledgerStatusBadge: '已掌握（独立通关）',
        studentNotes: '考前重点复习点斜式与黎曼和中点误差。',
      );

      expect(md, contains('# 导数切线与定积分'));
      expect(md, contains('**学科：** 高等数学'));
      expect(md, contains('**掌握状态：** 已掌握（独立通关）'));
      expect(md, contains('`calc.derivative.tangent`'));
      expect(md, contains('## 一、切线方程推导'));
      expect(md, contains('### 第 1 步 · 【原题】求曲线切线'));
      expect(md, contains('### 第 2 步 · 【推导】求导并代入点斜式'));
      expect(md, contains('\$\$\nf(x) = x^2, \\quad x_0 = 1\n\$\$'));
      expect(md, contains('\$\$\n\\int_0^2 3x^2\\,dx = 8\n\$\$'));
      expect(md, contains('> **易错点 / 为什么：** 切点必须在曲线上，切勿把曲线外一点直接代入导数当切点！'));
      expect(md, contains('## 易错点与关键提醒汇总'));
      expect(md, contains('切线可动实验'));
      expect(md, contains('定积分逼近实验'));
      expect(md, contains('## 我的学习笔记'));
      expect(md, contains('考前重点复习点斜式与黎曼和中点误差。'));
      expect(md, contains('## 手写批注摘要'));
      expect(md, contains('**4 笔**手写批注'));
      expect(md, contains('蓝笔 2 笔'));
      expect(md, contains('红笔 1 笔'));
      expect(md, contains('荧光笔 1 笔'));
      expect(md, contains('箭头标注 1 处'));
      expect(md, contains('空白草稿区'));
    });

    test('exportBoardToHtml is offline-safe, print-ready, adapts surfaces, and renders SVG ink paths + arrows', () {
      final doc = parseEduBoard(_sampleBoardJson)!;
      final strokes = _buildSampleStrokes();

      final htmlLight = exportBoardToHtml(
        doc,
        strokes: strokes,
        surface: EduBoardSurface.whiteboard,
        ledgerStatusBadge: '巩固中',
        studentNotes: '手写推导清晰。',
      );

      // Zero-network CSP & no external URLs or scripts.
      expect(htmlLight, contains('<!DOCTYPE html>'));
      expect(htmlLight, contains("connect-src 'none'"));
      expect(htmlLight, contains("script-src 'none'"));
      expect(htmlLight, contains("default-src 'none'"));
      expect(htmlLight, contains('@media print'));
      expect(htmlLight, isNot(contains('<script')));
      expect(htmlLight, isNot(contains('https://')));
      expect(htmlLight, isNot(contains('http://')));

      // Content and surface palette.
      expect(htmlLight, contains('class="surface-whiteboard"'));
      expect(htmlLight, contains('#FAF9F5'));
      expect(htmlLight, contains('导数切线与定积分'));
      expect(htmlLight, contains('巩固中'));
      expect(htmlLight, contains('切点必须在曲线上'));
      expect(htmlLight, contains('手写推导清晰。'));

      // Inline vector SVG with blue, red, highlighter paths + 2 arrow wing paths!
      expect(htmlLight, contains('<svg class="ink-overlay-svg"'));
      expect(htmlLight, contains('viewBox="'));
      expect(htmlLight, contains('data-ink-kind="blue"'));
      expect(htmlLight, contains('fill="#1F4EC4"'));
      expect(htmlLight, contains('data-ink-kind="red"'));
      expect(htmlLight, contains('fill="#D9402B"'));
      expect(htmlLight, contains('data-ink-kind="highlighter"'));
      expect(htmlLight, contains('stroke="#FFDF59"'));
      expect(htmlLight, contains('mix-blend-mode:multiply'));

      final arrowWings = RegExp(r'data-ink-role="arrow-wing"').allMatches(htmlLight).length;
      expect(arrowWings, 2, reason: 'Arrow stroke should render both arrowhead wings as SVG paths');

      // Chalkboard theme uses dark green board and chalk ink colors.
      final htmlChalk = exportBoardToHtml(
        doc,
        strokes: strokes,
        surface: EduBoardSurface.chalkboard,
      );
      expect(htmlChalk, contains('class="surface-chalkboard"'));
      expect(htmlChalk, contains('#182822'));
      expect(htmlChalk, contains('fill="#7FD0FF"'));
      expect(htmlChalk, contains('fill="#FF9080"'));

      // Grid paper theme includes notebook margin rule.
      final htmlGrid = exportBoardToHtml(
        doc,
        strokes: const [],
        surface: EduBoardSurface.gridPaper,
      );
      expect(htmlGrid, contains('class="surface-gridPaper"'));
      expect(htmlGrid, contains('#F6F9FC'));
      expect(htmlGrid, isNot(contains('<svg class="ink-overlay-svg"')));
    });

    test('exportBoardToHtml escapes all untrusted text against XSS across every field', () {
      const xssScript = '<script>alert("xss")</script>';
      const xssImg = '<img src=x onerror=alert(1)>';
      const xssAttr = '"><svg onload=alert(2)>';

      const hostileStep = EduBoardStep(
        id: 'step_$xssAttr',
        columnIndex: 0,
        order: 0,
        kind: EduStepKind.note,
        title: 'Title $xssScript',
        body: 'Body **$xssImg** and `$xssScript`',
        formula: 'x < y & z > 0 $xssScript',
        why: 'Pitfall $xssAttr',
        cues: [
          EduBoardCue(
            id: 'c1',
            kind: EduCueKind.circle,
            stepId: 's1',
            note: 'Cue $xssImg',
          ),
        ],
      );
      const hostileDoc = EduBoardDoc(
        id: 'doc_$xssAttr',
        title: 'Board $xssScript',
        subject: 'Subj $xssImg',
        ledgerKey: 'key_$xssAttr',
        columns: [
          EduBoardColumn(
            id: 'col_$xssAttr',
            title: 'Col $xssScript',
            steps: [hostileStep],
          ),
        ],
        steps: [hostileStep],
      );

      final html = exportBoardToHtml(
        hostileDoc,
        strokes: [
          EduInkStroke(
            kind: EduInkKind.blue,
            width: 3.0,
            points: const [Offset(50, 50)], // single-point tap + vector SVG guide labels with hostile text
          ),
        ],
        ledgerStatusBadge: 'Badge $xssScript',
        studentNotes: 'Notes $xssImg & $xssAttr',
      );

      expect(html, isNot(contains('<script>')));
      expect(html, isNot(contains('<img ')));
      expect(html, isNot(contains('<svg onload=')));
      expect(html, contains('&lt;script&gt;alert(&quot;xss&quot;)&lt;/script&gt;'));
      expect(html, contains('&lt;img src=x onerror=alert(1)&gt;'));
      expect(html, contains('&quot;&gt;&lt;svg onload=alert(2)&gt;'));
      // Single-point stroke renders cleanly as a circle element.
      expect(html, contains('<circle cx="50" cy="50"'));

      // Structural HTML DOM check: zero injected <script>, <img>, or event-handler attributes.
      final dom = html_parser.parse(html);
      expect(dom.querySelectorAll('script'), isEmpty);
      expect(dom.querySelectorAll('img'), isEmpty);
      expect(dom.querySelectorAll('svg'), hasLength(1));
      for (final el in dom.querySelectorAll('*')) {
        for (final attrName in el.attributes.keys) {
          expect(
            attrName.toString().toLowerCase().startsWith('on'),
            isFalse,
            reason: 'Found unsafe event attribute $attrName on <${el.localName}>',
          );
        }
      }
      final card = dom.querySelector('article.step-card');
      expect(card?.attributes['data-step-id'], 'step_$xssAttr');
    });

    test('exportBoardToHtml filters non-finite stroke coordinates safely', () {
      final doc = eduSampleBoard();
      final html = exportBoardToHtml(
        doc,
        strokes: [
          EduInkStroke(
            kind: EduInkKind.red,
            width: 4.0,
            points: const [Offset(double.nan, 10), Offset(40, 50), Offset(120, 90), Offset(double.infinity, 20)],
          ),
        ],
      );
      expect(html, isNot(contains('NaN')));
      expect(html, isNot(contains('Infinity')));
      expect(html, contains('data-ink-kind="red"'));
    });
  });
}
