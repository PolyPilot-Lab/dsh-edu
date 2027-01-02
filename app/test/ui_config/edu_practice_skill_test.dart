import 'package:dsh_app/ui_config/ui_config.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

String _singleBulletContaining(String skillMd, String needle) {
  final matches = skillMd.split('\n').where((line) => line.contains(needle)).toList();
  expect(matches, hasLength(1), reason: 'Expected exactly one line containing "$needle"');
  return matches.single;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('edu-practice bundle loads via manifest, is managed, and keeps turn-1 lookup prohibition scoped cleanly', () async {
    final bundle = await loadUiSkillBundle(readAssetFromDisk, eduPracticeSkillName);
    expect(bundle.name, eduPracticeSkillName);
    expect(bundle.files.keys, ['SKILL.md']);
    expect(isManagedUiSkill(bundle.skillMd), isTrue);

    final content = bundle.skillMd;
    expect(content, contains('name: edu-practice'));
    expect(content, isNot(contains('秒开')));
    expect(content, contains('verify-math'));
    expect(content, contains('independent_pass'));

    // The fast-first-turn rule must allow reading the single masked .txt intake
    // attachment while binding its prohibition to the same bullet clause.
    final fastFirstTurnLine = _singleBulletContaining(content, '已附完整题干时直接首轮开考');
    expect(fastFirstTurnLine, contains('脱敏 `.txt` 附件'));
    expect(
      fastFirstTurnLine,
      matches(RegExp(r'禁止.*终端检索.*重读本地 PDF/讲义原文件.*翻查答案.*ledger\.mjs')),
    );

    final missingLine = _singleBulletContaining(content, '缺少必要配图');
    expect(missingLine, contains('missing'));
    expect(missingLine, contains('核实前不要判分'));
    expect(missingLine, contains('换结构新题'));
  });

  test('dsh-edu skill stays aligned with edu-practice on unverified references and turn-1 lookups', () async {
    final bundle = await loadUiSkillBundle(readAssetFromDisk, eduSkillName);
    expect(bundle.name, eduSkillName);
    expect(isManagedUiSkill(bundle.skillMd), isTrue);

    final content = bundle.skillMd;
    // Must not collapse usable unverified-reference stems into immediate turn-1 missing writes.
    expect(content, isNot(contains('缺参考答案、缺讲义正文或图片模糊时，只调')));

    final missingSplitLine = _singleBulletContaining(content, '缺少必要配图或缺少讲义/题干正文');
    expect(missingSplitLine, contains('missing_source'));
    expect(missingSplitLine, contains('缺参考 · 留草稿待核对'));
    expect(missingSplitLine, contains('核实前不要判分'));

    final fastTurnLine = _singleBulletContaining(content, '首轮禁止');
    expect(fastTurnLine, contains('脱敏 `.txt` 附件'));
    expect(
      fastTurnLine,
      matches(RegExp(r'首轮禁止.*终端检索.*重读本地 PDF/讲义原文件.*翻查参考答案.*ledger\.mjs')),
    );
    expect(fastTurnLine, contains('换结构新题'));
  });
}
