// Verifies the always-on native whiteboard (dsh-board) section written into
// managed AGENTS.md across Android, iOS, and HarmonyOS, as well as the bundled
// dsh-edu skill examples. Mirrors dsh_ui_skill_examples_test.dart for dsh-board.

import 'dart:io';

import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_stream.dart';
import 'package:flutter_test/flutter_test.dart';

const _eduSkillMd = 'assets/skills/dsh-edu/SKILL.md';
const _kotlin = 'android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/runtime/GuestSetup.kt';
const _swift = 'ios/Runner/EngineChannel.swift';
const _arkts = 'ohos/entry/src/main/ets/runtime/RuntimeController.ets';

final _boardFence = RegExp(r'^```dsh-board\r?\n([\s\S]*?)\r?\n```\s*$', multiLine: true);

List<String> _trimBlank(List<String> lines) {
  final out = [...lines];
  while (out.isNotEmpty && out.first.trim().isEmpty) {
    out.removeAt(0);
  }
  while (out.isNotEmpty && out.last.trim().isEmpty) {
    out.removeLast();
  }
  return out;
}

List<String> _kotlinSection(String name) {
  final source = File(_kotlin).readAsStringSync();
  final start = source.indexOf('private val $name = ');
  final end = source.indexOf('.trimMargin()', start);
  expect(start, greaterThanOrEqualTo(0), reason: name);
  final margin = RegExp(r'^\s*(?:""")?\s*\|(.*?)(?:"""\)?)?$');
  return _trimBlank([
    for (final line in source.substring(start, end).split('\n'))
      if (margin.firstMatch(line) case final m?) m.group(1)!,
  ]);
}

List<String> _swiftEduBoardSection() {
  final lines = File(_swift).readAsStringSync().split('\n');
  final heading = lines.indexWhere((l) => l.trim() == '## 教学互动白板（dsh-board）');
  expect(heading, greaterThan(0), reason: 'missing Chinese dsh-board heading in EngineChannel.swift');
  var open = heading - 1;
  while (open >= 0 && !lines[open].trim().endsWith('"""')) {
    open--;
  }
  expect(open, greaterThanOrEqualTo(0), reason: 'missing opening triple quote in EngineChannel.swift');
  final close = lines.indexWhere((l) => l.trim() == '"""', heading + 1);
  expect(close, greaterThan(heading), reason: 'missing closing triple quote in EngineChannel.swift');
  final indent = lines[close].indexOf('"""');
  return _trimBlank([
    for (final line in lines.sublist(open + 1, close))
      line.length <= indent ? line.trim() : line.substring(indent),
  ]);
}

List<String> _arktsEduBoardSection() {
  final source = File(_arkts).readAsStringSync();
  const marker = "text += '\\n## 教学互动白板（dsh-board）";
  final start = source.indexOf(marker);
  expect(start, greaterThanOrEqualTo(0), reason: 'missing Chinese dsh-board section in RuntimeController.ets');
  final end = source.indexOf(';\n', start);
  expect(end, greaterThan(start));
  final literal = RegExp(r"'((?:[^'\\]|\\.)*)'");
  final text = [
    for (final m in literal.allMatches(source.substring(start, end)))
      m.group(1)!.replaceAllMapped(RegExp(r'\\(.)'), (e) => e.group(1) == 'n' ? '\n' : e.group(1)!),
  ].join();
  return _trimBlank(text.split('\n'));
}

int _expectParseableBoards(String text, String where) {
  var count = 0;
  for (final match in _boardFence.allMatches(text)) {
    count++;
    final payload = match.group(1)!;
    final at = '$where, board $count';
    final doc = parseEduBoard(payload, fallbackId: 'test-$count');
    expect(doc, isNotNull, reason: '$at failed parseEduBoard');
    expect(doc!.steps, isNotEmpty, reason: '$at has no steps');
    expect(doc.steps.first.body.trim(), isNotEmpty, reason: '$at step 1 missing body');
    expect(doc.steps.first.say?.trim() ?? '', isNotEmpty, reason: '$at step 1 missing say');
    final streamSnap = parseStreamingEduBoard('```dsh-board\n$payload\n```', fallbackId: 'test-$count');
    expect(streamSnap, isNotNull, reason: '$at failed parseStreamingEduBoard');
    expect(streamSnap!.completedStepCount, greaterThanOrEqualTo(1), reason: at);
  }
  return count;
}

void main() {
  group('managed AGENTS.md dsh-board section', () {
    test('stays identical across Android, iOS, and HarmonyOS', () {
      final kotlin = _kotlinSection('DSH_EDU_BOARD_SECTION');
      expect(kotlin.first, '## 教学互动白板（dsh-board）');
      expect(_swiftEduBoardSection(), kotlin);
      expect(_arktsEduBoardSection(), kotlin);
    });

    test('stays concise, forbids HTML/file detours, points to dsh-edu, and has valid streaming example', () {
      for (final (name, lines) in [
        ('DSH_EDU_BOARD_SECTION', _kotlinSection('DSH_EDU_BOARD_SECTION')),
        ('DSH_EDU_BOARD_SECTION_EN', _kotlinSection('DSH_EDU_BOARD_SECTION_EN')),
      ]) {
        final text = lines.join('\n');
        expect(text, contains('`dsh-edu`'), reason: name);
        expect(text, contains('board.html'), reason: name);
        expect(text, contains('steps[0]'), reason: name);
        expect(_expectParseableBoards(text, name), 1, reason: name);
        expect(text.length, lessThan(name.endsWith('EN') ? 2200 : 1100), reason: '$name: ${text.length}');
      }
    });
  });

  group('bundled dsh-edu SKILL.md whiteboard protocol', () {
    test('documents fast first-step streaming, forbids HTML files, and ships parseable examples', () {
      final skill = File(_eduSkillMd).readAsStringSync();
      expect(skill, contains('board.html'));
      expect(skill, contains('steps[0]'));
      expect(_expectParseableBoards(skill, _eduSkillMd), greaterThanOrEqualTo(2));
    });
  });
}
