import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('edu-practice skill mandates fast first turn without file/shell lookup when stem is supplied', () {
    final skillFile = File('assets/skills/edu-practice/SKILL.md');
    expect(skillFile.existsSync(), isTrue);

    final content = skillFile.readAsStringSync();
    expect(content, contains('name: edu-practice'));
    expect(content, contains('已附完整题干时直接首轮开考'));
    expect(content, contains('缺少必要配图'));
    expect(content, contains('核实前不要判分'));
    expect(content, isNot(contains('秒开')));
    expect(content, contains('禁止'));
    expect(content, contains('重读本地 PDF/讲义原文件'));
    expect(content, contains('verify-math'));
    expect(content, contains('independent_pass'));
  });
}
