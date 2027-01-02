import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/star_prompt.dart';
import 'package:dsh_app/ui/chat/trajectory_sheet.dart';
import 'package:dsh_app/ui/chat/widgets/tool_row.dart';
import 'package:dsh_app/ui/edu/edu_sprint_bar.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:dsh_app/ui/edu/edu_study_event_pill.dart';
import 'package:dsh_app/ui/onboarding/welcome_page.dart';
import 'package:dsh_app/ui/settings/about_page.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/test_fonts.dart';

class _MarkerExtension extends ThemeExtension<_MarkerExtension> {
  const _MarkerExtension(this.tag);

  final String tag;

  @override
  _MarkerExtension copyWith({String? tag}) => _MarkerExtension(tag ?? this.tag);

  @override
  _MarkerExtension lerp(_MarkerExtension? other, double t) => t < 0.5 ? this : (other ?? this);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('parseEduStudyToolEvent', () {
    test('parses ledger.mjs assist (done, running, failed, and JSON arguments)', () {
      final done = parseEduStudyToolEvent(
        toolName: 'bash',
        commandOrArgs: r'node "$DSH_HOME/skills/dsh-edu/scripts/ledger.mjs" assist --key "高数/第3题" --note "分部积分卡住"',
        output: '{"ok": true, "item": {"key": "高数/第3题", "status": "assisted_or_gap", "assisted": true}}',
        running: false,
      );
      expect(done, isNotNull);
      expect(done!.kind, EduStudyEventKind.assist);
      expect(done.title, '◐ 看过提示 · 高数/第3题');
      expect(done.detail, contains('分部积分卡住'));
      expect(done.tone, EduStudyEventTone.warm);
      expect(done.itemKey, '高数/第3题');

      final running = parseEduStudyToolEvent(
        toolName: 'bash',
        commandOrArgs: '{"command": "node ledger.mjs assist --key \\"高数/第3题\\""}',
        running: true,
      );
      expect(running, isNotNull);
      expect(running!.kind, EduStudyEventKind.assist);
      expect(running.running, isTrue);
      expect(running.tone, EduStudyEventTone.neutral);
      expect(running.title, contains('高数/第3题'));

      final failed = parseEduStudyToolEvent(
        toolName: 'bash',
        commandOrArgs: 'node ledger.mjs assist --key "高数/第3题"',
        output: '{"ok": false, "error": "Timed out waiting for ledger lock"}',
        running: false,
        failed: true,
      );
      expect(failed, isNotNull);
      expect(failed!.failed, isTrue);
      expect(failed.tone, EduStudyEventTone.alert);
      expect(failed.detail, contains('ledger lock'));
    });

    test('parses ledger.mjs view', () {
      final event = parseEduStudyToolEvent(
        toolName: 'bash',
        commandOrArgs: 'node /root/.dsh/skills/dsh-edu/scripts/ledger.mjs view --key "商法/要约辨析" --source "讲义P18"',
        output: '{"ok": true, "item": {"key": "商法/要约辨析", "status": "viewed"}}',
        running: false,
      );
      expect(event, isNotNull);
      expect(event!.kind, EduStudyEventKind.view);
      expect(event.title, '◐ 已看原页 · 商法/要约辨析');
      expect(event.detail, contains('讲义P18'));
      expect(event.tone, EduStudyEventTone.neutral);
    });

    test('parses ledger.mjs check across independent_pass, self_checked, needs_review, and guard block', () {
      final pass = parseEduStudyToolEvent(
        toolName: 'bash',
        commandOrArgs:
            'node ledger.mjs check --key "高数/第3题v2" --result independent_pass --variant-of "高数/第3题" --structure "换元积分"',
        output: '{"ok": true, "item": {"key": "高数/第3题v2", "status": "independent_pass"}}',
        running: false,
      );
      expect(pass, isNotNull);
      expect(pass!.kind, EduStudyEventKind.check);
      expect(pass.title, '✓ 已过关 · 高数/第3题v2');
      expect(pass.tone, EduStudyEventTone.success);
      expect(pass.detail, contains('高数/第3题'));
      expect(pass.detail, contains('换元积分'));

      final selfChecked = parseEduStudyToolEvent(
        toolName: 'bash',
        commandOrArgs: 'node ledger.mjs check --key "商法/要约辨析" --result=self_checked',
        output: '{"ok": true, "item": {"key": "商法/要约辨析", "status": "self_checked"}}',
        running: false,
      );
      expect(selfChecked, isNotNull);
      expect(selfChecked!.title, '✓ 已自核 · 商法/要约辨析');
      expect(selfChecked.tone, EduStudyEventTone.success);

      final assistedSelfCheck = parseEduStudyToolEvent(
        toolName: 'bash',
        commandOrArgs: 'node ledger.mjs self-check --key "商法/要约辨析" --result ok',
        output: '{"ok": true, "item": {"key": "商法/要约辨析", "status": "assisted_or_gap", "assisted": true}}',
        running: false,
      );
      expect(assistedSelfCheck, isNotNull);
      expect(assistedSelfCheck!.title, '◐ 看过提示 · 商法/要约辨析');
      expect(assistedSelfCheck.tone, EduStudyEventTone.warm);

      final viewedSelfCheck = parseEduStudyToolEvent(
        toolName: 'bash',
        commandOrArgs: 'node ledger.mjs self-check --key "商法/要约辨析" --result ok',
        output:
            '{"ok": true, "item": {"key": "商法/要约辨析", "status": "assisted_or_gap", "assisted": false, "seenAnswer": true}}',
        running: false,
      );
      expect(viewedSelfCheck, isNotNull);
      expect(viewedSelfCheck!.title, '◐ 已看原页或答案 · 商法/要约辨析');
      expect(viewedSelfCheck.tone, EduStudyEventTone.warm);

      final viewedAndAssistedSelfCheck = parseEduStudyToolEvent(
        toolName: 'bash',
        commandOrArgs: 'node ledger.mjs self-check --key "商法/要约辨析" --result ok',
        output:
            '{"ok": true, "item": {"key": "商法/要约辨析", "status": "assisted_or_gap", "assisted": true, "seenAnswer": true}}',
        running: false,
      );
      expect(viewedAndAssistedSelfCheck, isNotNull);
      expect(viewedAndAssistedSelfCheck!.title, '◐ 看过提示和答案 · 商法/要约辨析');
      expect(viewedAndAssistedSelfCheck.tone, EduStudyEventTone.warm);

      final gapCheck = parseEduStudyToolEvent(
        toolName: 'bash',
        commandOrArgs: 'node ledger.mjs check --key "高数/第3题" --result assisted_or_gap',
        output:
            '{"ok": true, "item": {"key": "高数/第3题", "status": "assisted_or_gap", "assisted": false, "seenAnswer": false}}',
        running: false,
      );
      expect(gapCheck, isNotNull);
      expect(gapCheck!.title, '◐ 有漏待换题 · 高数/第3题');
      expect(gapCheck.tone, EduStudyEventTone.warm);

      final opaqueAssistedOrGap = parseEduStudyToolEvent(
        toolName: 'bash',
        commandOrArgs: 'node ledger.mjs self-check --key "商法/要约辨析" --result ok',
        output: '{"ok": true, "item": {"key": "商法/要约辨析", "status": "assisted_or_gap"}}',
        running: false,
      );
      expect(opaqueAssistedOrGap, isNotNull);
      expect(opaqueAssistedOrGap!.title, '◐ 待换题重做 · 商法/要约辨析');
      expect(opaqueAssistedOrGap.tone, EduStudyEventTone.warm);

      final needsReview = parseEduStudyToolEvent(
        toolName: 'bash',
        commandOrArgs: 'node ledger.mjs check --key "商法/要约辨析" --result needs_review',
        output: '{"ok": true, "item": {"key": "商法/要约辨析", "status": "needs_review"}}',
        running: false,
      );
      expect(needsReview, isNotNull);
      expect(needsReview!.title, '◐ 待复测 · 商法/要约辨析');
      expect(needsReview.tone, EduStudyEventTone.warm);

      final blocked = parseEduStudyToolEvent(
        toolName: 'bash',
        commandOrArgs: 'node ledger.mjs check --key "高数/第3题" --result independent_pass',
        output: '{"ok": false, "blocked": "assisted_attempt", "message": "本轮已查看提示，不能直接记独立过"}',
        running: false,
      );
      expect(blocked, isNotNull);
      expect(blocked!.failed, isTrue);
      expect(blocked.tone, EduStudyEventTone.alert);
      expect(blocked.title, '看过提示或答案后需换题重做 · 高数/第3题');
      expect(blocked.detail, contains('不能直接记独立过'));
    });

    test('parses ledger.mjs pass and retest subcommands', () {
      final pass = parseEduStudyToolEvent(
        toolName: 'exec',
        commandOrArgs: 'DSH_HOME=/tmp/dsh node ledger.mjs pass --key "线代/变式2" --variant-of "线代/第2题"',
        output: '{"ok": true, "item": {"key": "线代/变式2", "status": "independent_pass"}}',
        running: false,
      );
      expect(pass, isNotNull);
      expect(pass!.kind, EduStudyEventKind.pass);
      expect(pass.title, '✓ 已过关 · 线代/变式2');
      expect(pass.tone, EduStudyEventTone.success);
      expect(pass.detail, contains('线代/第2题'));

      final retestOk = parseEduStudyToolEvent(
        toolName: 'bash',
        commandOrArgs: 'node ledger.mjs retest --key "概率/第5题v2" --variant-of "概率/第5题"',
        output: '{"ok": true, "item": {"key": "概率/第5题v2", "status": "independent_pass"}}',
        running: false,
      );
      expect(retestOk, isNotNull);
      expect(retestOk!.kind, EduStudyEventKind.retest);
      expect(retestOk.title, '✓ 复测通过 · 概率/第5题v2');
      expect(retestOk.tone, EduStudyEventTone.success);

      final retestGap = parseEduStudyToolEvent(
        toolName: 'bash',
        commandOrArgs: 'node ledger.mjs retest --key "概率/第5题v2"',
        output: '{"ok": true, "item": {"key": "概率/第5题v2", "status": "needs_review"}}',
        running: false,
      );
      expect(retestGap, isNotNull);
      expect(retestGap!.title, '◐ 还有漏点，待巩固 · 概率/第5题v2');
      expect(retestGap.tone, EduStudyEventTone.warm);
    });

    test('blocked results describe the ledger reason without assuming a hint was used', () {
      for (final (command, reason, item, title) in [
        ('retest --result pass', 'not_independent_pass', 'null', '请先独立过关再复测'),
        ('retest --result pass', 'not_independent_pass', '{"status":"needs_review"}', '请先独立过关再复测'),
        ('retest --result pass', 'assisted_attempt', '{"assisted":true}', '看过提示后需换题重做'),
        ('retest --result pass', 'assisted_attempt', '{"seenAnswer":true}', '看过原页或答案后需换题重做'),
        ('retest --result pass', 'assisted_attempt', '{"status":" VIEWED "}', '看过原页或答案后需换题重做'),
        ('retest --result pass', 'assisted_attempt', '{"assisted":true,"seenAnswer":true}', '看过提示和答案后需换题重做'),
        (
          'retest --result pass',
          'assisted_attempt',
          '{"status":"assisted_or_gap","assisted":false,"seenAnswer":false}',
          '这道题需换新题独立重做',
        ),
        ('retest --result pass', 'assisted_attempt', 'null', '看过提示或答案后需换题重做'),
        ('pass', 'same_key_variant', 'null', '变式题号不能与原题相同'),
        ('check --result independent_pass', 'used_variant', '{"status":"self_checked"}', '这道变式已做过，请换题'),
        ('check --result independent_pass', 'used_variant', '{"status":"viewed"}', '这道变式已有记录，请换题'),
        ('check --result independent_pass', 'used_variant', '{"status":"missing_source"}', '这道变式已有记录，请换题'),
        ('pass', 'unknown_reason', 'null', '学习记录暂未保存'),
        ('check --result independent_pass', 'unknown_reason', 'null', '学习记录暂未保存'),
        ('retest --result pass', 'unknown_reason', 'null', '复测记录暂未保存'),
      ]) {
        final event = parseEduStudyToolEvent(
          toolName: 'bash',
          commandOrArgs: 'node ledger.mjs $command --key "高数/第3题"',
          output: '{"ok":false,"blocked":"$reason","item":$item,"message":"账本说明"}',
          running: false,
        )!;
        expect(event.title, '$title · 高数/第3题', reason: '$reason $item');
        expect(event.detail, '账本说明');
        expect(event.failed, isTrue);
        expect(event.tone, EduStudyEventTone.alert);
      }
    });

    test('parses ledger.mjs missing and list subcommands', () {
      final missingNoKey = parseEduStudyToolEvent(
        toolName: 'bash',
        commandOrArgs: 'node ledger.mjs missing',
        output: '{"ok": true}',
        running: false,
      );
      expect(missingNoKey, isNotNull);
      expect(missingNoKey!.kind, EduStudyEventKind.missing);
      expect(missingNoKey.title, '？ 缺少参考 · 留草稿待核对');
      expect(missingNoKey.tone, EduStudyEventTone.warm);

      final missingWithKey = parseEduStudyToolEvent(
        toolName: 'bash',
        commandOrArgs: 'node ledger.mjs missing --key "线代/第7题" --note "讲义图片缺失"',
        output: '{"ok": true, "item": {"key": "线代/第7题", "status": "missing_source"}}',
        running: false,
      );
      expect(missingWithKey, isNotNull);
      expect(missingWithKey!.title, '？ 缺少参考 · 线代/第7题 · 留草稿待核对');
      expect(missingWithKey.detail, contains('讲义图片缺失'));

      final listPending = parseEduStudyToolEvent(
        toolName: 'bash',
        commandOrArgs: r'node "$DSH_HOME/skills/dsh-edu/scripts/ledger.mjs" list --pending --subject "高数"',
        output: '{"ok": true, "count": 4, "items": []}',
        running: false,
      );
      expect(listPending, isNotNull);
      expect(listPending!.kind, EduStudyEventKind.list);
      expect(listPending.title, '已查看高数记录 · 4 题待复测');
      expect(listPending.detail, '科目筛选：高数 · 仅查看待复测题目');
      expect(listPending.tone, EduStudyEventTone.neutral);

      final listFailed = parseEduStudyToolEvent(
        toolName: 'bash',
        commandOrArgs: 'node ledger.mjs list',
        output: '{"ok": false}',
        running: false,
      );
      expect(listFailed, isNotNull);
      expect(listFailed!.title, '读取学习记录失败');
      expect(listFailed.detail, '未能读取学习记录');
      expect(listFailed.tone, EduStudyEventTone.alert);

      final resetDone = parseEduStudyToolEvent(
        toolName: 'bash',
        commandOrArgs: 'node ledger.mjs reset --key "高数/第3题"',
        output: '{"ok": true}',
        running: false,
      );
      expect(resetDone, isNotNull);
      expect(resetDone!.title, '已清理学习记录 · 高数/第3题');
    });

    test('parses verify-math via ledger subcommand, standalone script, and direct tool', () {
      final viaLedger = parseEduStudyToolEvent(
        toolName: 'bash',
        commandOrArgs: 'node ledger.mjs verify-math --expr "diff(x^2, x)" --expected "2*x"',
        output: '{"ok": true, "verified": true}',
        running: false,
      );
      expect(viaLedger, isNotNull);
      expect(viaLedger!.kind, EduStudyEventKind.verifyMath);
      expect(viaLedger.title, '✓ 符号核验通过');
      expect(viaLedger.tone, EduStudyEventTone.success);
      expect(viaLedger.detail, contains('diff(x^2, x)'));

      final mismatch = parseEduStudyToolEvent(
        toolName: 'bash',
        commandOrArgs: 'python3 /root/.dsh/skills/dsh-edu/scripts/verify_math.py --lhs "x^2" --rhs "2*x"',
        output: '{"ok": true, "verified": false, "message": "符号化简不等价"}',
        running: false,
      );
      expect(mismatch, isNotNull);
      expect(mismatch!.kind, EduStudyEventKind.verifyMath);
      expect(mismatch.title, '✕ 符号核验未通过');
      expect(mismatch.tone, EduStudyEventTone.alert);
      expect(mismatch.failed, isTrue);

      final directTool = parseEduStudyToolEvent(
        toolName: 'verify-math',
        commandOrArgs: '{"expr": "integrate(2*x, x)", "expected": "x^2"}',
        running: true,
      );
      expect(directTool, isNotNull);
      expect(directTool!.kind, EduStudyEventKind.verifyMath);
      expect(directTool.title, '正在符号核验');
      expect(directTool.tone, EduStudyEventTone.neutral);
      expect(directTool.running, isTrue);
    });

    test('returns null for non-study tools and ordinary shell commands', () {
      expect(
        parseEduStudyToolEvent(toolName: 'bash', commandOrArgs: 'git status --short', running: false),
        isNull,
      );
      expect(
        parseEduStudyToolEvent(toolName: 'bash', commandOrArgs: 'flutter test test/shell/', running: false),
        isNull,
      );
      expect(
        parseEduStudyToolEvent(
          toolName: 'bash',
          commandOrArgs: 'cat /root/.dsh/skills/dsh-edu/scripts/ledger.mjs',
          running: false,
        ),
        isNull,
      );
      expect(
        parseEduStudyToolEvent(
          toolName: 'bash',
          commandOrArgs: 'grep "assist" ledger.mjs',
          running: false,
        ),
        isNull,
      );
      expect(
        parseEduStudyToolEvent(
          toolName: 'read',
          commandOrArgs: '{"path": "skills/dsh-edu/scripts/ledger.mjs"}',
          running: false,
        ),
        isNull,
      );
      expect(
        parseEduStudyToolEvent(toolName: 'web_search', commandOrArgs: '{"query": "verify-math"}', running: false),
        isNull,
      );
      expect(
        parseEduStudyToolEvent(toolName: 'bash', commandOrArgs: '', running: false),
        isNull,
      );
    });
  });

  group('EduStudyEventPill widget', () {
    for (final brightness in Brightness.values) {
      testWidgets('renders quietly and expands details on tap (${brightness.name})', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 640);
        addTearDown(tester.view.reset);

        final baseTheme = brightness == Brightness.dark ? buildDarkTheme() : buildLightTheme();
        final studioTheme = withTestFonts(applyEduStudioTheme(baseTheme));

        final assistEvent = parseEduStudyToolEvent(
          toolName: 'bash',
          commandOrArgs: 'node ledger.mjs assist --key "高数/第3题" --note "分部积分 u 与 dv 选反"',
          output: '{"ok": true, "item": {"key": "高数/第3题", "status": "assisted_or_gap"}}',
          running: false,
        )!;
        final verifyEvent = parseEduStudyToolEvent(
          toolName: 'bash',
          commandOrArgs: 'node ledger.mjs verify-math --expr "diff(x^2,x)" --expected "2*x"',
          output: '{"ok": true, "verified": true}',
          running: false,
        )!;
        final missingEvent = parseEduStudyToolEvent(
          toolName: 'bash',
          commandOrArgs: 'node ledger.mjs missing',
          output: '{"ok": true}',
          running: false,
        )!;
        final runningEvent = parseEduStudyToolEvent(
          toolName: 'bash',
          commandOrArgs: 'node ledger.mjs verify-math --expr "x+x" --expected "2*x"',
          running: true,
        )!;
        final alertEvent = parseEduStudyToolEvent(
          toolName: 'bash',
          commandOrArgs: 'node ledger.mjs pass --key "高数/第3题"',
          output: '{"ok": false, "blocked": "assisted_attempt", "message": "本轮受助不可直记独立过"}',
          running: false,
        )!;

        await tester.pumpWidget(
          MaterialApp(
            theme: studioTheme,
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    EduStudyEventPill(event: assistEvent),
                    EduStudyEventPill(event: verifyEvent),
                    EduStudyEventPill(event: missingEvent),
                    EduStudyEventPill(event: runningEvent),
                    EduStudyEventPill(event: alertEvent),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('◐ 看过提示 · 高数/第3题'), findsOneWidget);
        expect(find.text('✓ 符号核验通过'), findsOneWidget);
        expect(find.text('？ 缺少参考 · 留草稿待核对'), findsOneWidget);
        expect(find.text('正在符号核验'), findsOneWidget);
        expect(find.text('看过提示或答案后需换题重做 · 高数/第3题'), findsOneWidget);

        // Collapsed by default: no developer terminal details visible.
        expect(find.textContaining('node ledger.mjs assist'), findsNothing);
        expect(find.textContaining('分部积分 u 与 dv 选反'), findsNothing);

        // Tapping reveals the note & raw details calmly.
        await tester.tap(find.text('◐ 看过提示 · 高数/第3题'));
        await tester.pumpAndSettle();
        expect(find.text('备注：分部积分 u 与 dv 选反'), findsOneWidget);
        expect(find.textContaining('node ledger.mjs assist'), findsOneWidget);

        // Tapping again collapses cleanly.
        await tester.tap(find.text('◐ 看过提示 · 高数/第3题'));
        await tester.pumpAndSettle();
        expect(find.textContaining('node ledger.mjs assist'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('applyEduStudioTheme & tokens', () {
    test('preserves DshColors, DshSurfaces, DshThemeStyle, and extra extensions in light and dark', () {
      for (final dark in [false, true]) {
        final base = dark ? buildDarkTheme(glassBlur: false) : buildLightTheme(glassBlur: false);
        final withCustom = base.copyWith(
          extensions: [...base.extensions.values, const _MarkerExtension('keep-me')],
        );
        final studio = applyEduStudioTheme(withCustom);

        final colors = studio.extension<DshColors>();
        final surfaces = studio.extension<DshSurfaces>();
        final style = studio.extension<DshThemeStyle>();
        final palette = studio.extension<EduStudioPalette>();
        final marker = studio.extension<_MarkerExtension>();

        expect(colors, isNotNull);
        expect(surfaces, isNotNull);
        expect(style, isNotNull);
        expect(palette, isNotNull);
        expect(marker?.tag, 'keep-me');
        expect(surfaces!.blurEnabled, isFalse);

        if (!dark) {
          expect(palette!.canvas, const Color(0xFFF2E5BC));
          expect(palette.accent, const Color(0xFFAF3A03));
          expect(palette.mastery, palette.accent);
          expect(palette.teacherRed, palette.accent);
          expect(palette.amber, palette.accent);
          expect(studio.scaffoldBackgroundColor, palette.canvas);
          expect(studio.colorScheme.primary, palette.accent);
        } else {
          expect(palette!.canvas, const Color(0xFF071820));
          expect(palette.card, const Color(0xFF112833));
          expect(palette.ink, const Color(0xFFF0F6F7));
          expect(palette.accent, const Color(0xFF30FF91));
          expect(palette.teacherRed, const Color(0xFFFF7A6B));
          expect(studio.scaffoldBackgroundColor, const Color(0xFF071820));
          expect(studio.colorScheme.primary, const Color(0xFF30FF91));
          expect(surfaces.glowSecondary.g, greaterThan(surfaces.glowSecondary.r));
          expect(style!.composerFill, palette.card.withValues(alpha: 0.76));
          expect(style.backdropGrain, isNotNull);
          expect(studio.focusColor, palette.accent.withValues(alpha: 0.20));
        }

        // High-contrast accessibility checks on studio canvas & desk card.
        final scheme = studio.colorScheme;
        for (final ground in [palette.canvas, palette.card]) {
          expect(contrastRatio(scheme.onSurface, ground), greaterThanOrEqualTo(10.0));
          expect(contrastRatio(scheme.onSurfaceVariant, ground), greaterThanOrEqualTo(6.0));
          expect(contrastRatio(colors!.textTertiary, ground), greaterThanOrEqualTo(4.5));
          expect(contrastRatio(scheme.primary, ground), greaterThanOrEqualTo(4.5));
        }
        expect(contrastRatio(scheme.onPrimary, scheme.primary), greaterThanOrEqualTo(4.5));
        expect(contrastRatio(scheme.onPrimaryContainer, scheme.primaryContainer), greaterThanOrEqualTo(7.0));
      }
    });

    test('eduSubjectSpineColor returns 8 distinct harmonious hues and wraps cleanly', () {
      final lightHues = [for (var i = 0; i < 8; i++) eduSubjectSpineColor(i)];
      final darkHues = [for (var i = 0; i < 8; i++) eduSubjectSpineColor(i, dark: true)];
      expect(lightHues.toSet(), hasLength(8));
      expect(darkHues.toSet(), hasLength(8));
      expect(eduSubjectSpineColor(8), lightHues[0]);
      expect(eduSubjectSpineColor(-1), lightHues[7]);
      expect(eduSubjectSpineColor(11, dark: true), darkHues[3]);
    });
  });

  group('WelcomePage & AboutPage EDU framing', () {
    testWidgets('WelcomePage shows personal-tutor pillars in edu mode (including 320dp 2x) and keeps eduEdition=false untouched', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [eduEditionProvider.overrideWithValue(true)],
          child: MaterialApp(
            theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
            locale: AppLocale.zhCN,
            supportedLocales: AppLocale.supported,
            localizationsDelegates: L10n.localizationsDelegates,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: WelcomePage(onStart: () {}),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(find.byKey(const ValueKey('edu-welcome-highlights')), findsOneWidget);
      expect(find.text('私人互动自习室'), findsOneWidget);
      expect(find.text('互动白板边写边讲'), findsOneWidget);
      expect(find.text('原卷导入遮答案'), findsOneWidget);
      expect(find.text('闭卷换题复测'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Upstream full edition (eduEdition == false) stays untouched.
      await tester.pumpWidget(
        ProviderScope(
          overrides: [eduEditionProvider.overrideWithValue(false)],
          child: MaterialApp(
            theme: withTestFonts(buildLightTheme()),
            locale: AppLocale.zhCN,
            supportedLocales: AppLocale.supported,
            localizationsDelegates: L10n.localizationsDelegates,
            home: WelcomePage(onStart: () {}),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(find.byKey(const ValueKey('edu-welcome-highlights')), findsNothing);
      expect(find.text('私人互动自习室'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AboutPage renders calm personal-tutor studio card in edu mode (zh & en)', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);

      for (final locale in [AppLocale.zhCN, AppLocale.en]) {
        AppLocale.use(locale);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              eduEditionProvider.overrideWithValue(true),
              starPromptGateProvider.overrideWithValue(false),
            ],
            child: MaterialApp(
              theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
              locale: locale,
              supportedLocales: AppLocale.supported,
              localizationsDelegates: L10n.localizationsDelegates,
              home: const AboutPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('about-edu-studio-card')), findsOneWidget);
        if (locale == AppLocale.zhCN) {
          expect(find.text('私人互动自习室'), findsOneWidget);
          expect(find.text('互动白板边写边讲'), findsOneWidget);
          expect(find.text('原卷导入遮答案'), findsOneWidget);
          expect(find.text('闭卷换题复测'), findsOneWidget);
        } else {
          expect(find.text('Personal Study Studio'), findsOneWidget);
          expect(find.text('Interactive whiteboard tutoring'), findsOneWidget);
          expect(find.text('Original pages, answers covered'), findsOneWidget);
          expect(find.text('Honest independent retesting'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      }
      AppLocale.use(AppLocale.zhCN);
    });
  });

  group('Wave-3B QA regressions (EduSprintBar, ToolGroup, TraceUsageFooter)', () {
    testWidgets('EduSprintBar avoids overflow at 665.9dp x 1.25x textScale and with long subject in wide layout', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(666, 300);
      addTearDown(tester.view.reset);

      const state = EduSprintSessionState(
        subject: '高等数学（上）期末总复习冲刺专练超级长科目名',
        totalMinutes: 30,
        remainingSeconds: 24 * 60,
        currentIndex: 2,
        totalQuestions: 8,
        independentPassed: 2,
        assistedCount: 1,
        nextQuestionPreview: '已知切线斜率，反求切点坐标与常数项',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.25)),
            child: child!,
          ),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 665.9,
                child: EduSprintBar(
                  state: state,
                  onTogglePause: () {},
                  onDefer: () {},
                  onNext: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Wide layout at 720dp x 1.0x with a very long subject name also has zero overflow.
      tester.view.physicalSize = const Size(740, 300);
      await tester.pumpWidget(
        MaterialApp(
          theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 720,
                child: EduSprintBar(
                  state: state,
                  onTogglePause: () {},
                  onDefer: () {},
                  onNext: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('ToolGroup uses calm academic summary when edu=true and keeps raw summary when edu=false', (
      tester,
    ) async {
      final studyTools = [
        const ToolChatItem(
          callId: 'c1',
          name: 'bash',
          arguments: '{"command":"node ledger.mjs assist --key \\"高数/1\\""}',
          status: ToolStatus.succeeded,
        ),
        const ToolChatItem(
          callId: 'c2',
          name: 'bash',
          arguments: '{"command":"node ledger.mjs verify-math --expr \\"2+2\\" --expected \\"4\\""}',
          status: ToolStatus.succeeded,
        ),
        const ToolChatItem(
          callId: 'c3',
          name: 'read',
          arguments: '{"path":"notes.md"}',
          status: ToolStatus.succeeded,
        ),
      ];
      final generalTools = [
        const ToolChatItem(callId: 'g1', name: 'read', arguments: '{"path":"a.md"}', status: ToolStatus.succeeded),
        const ToolChatItem(callId: 'g2', name: 'read', arguments: '{"path":"b.md"}', status: ToolStatus.succeeded),
        const ToolChatItem(callId: 'g3', name: 'bash', arguments: '{"command":"ls"}', status: ToolStatus.succeeded),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: Scaffold(
            body: Column(
              children: [
                ToolGroup(tools: studyTools, edu: true, onRespond: (_, _) async {}),
                ToolGroup(tools: generalTools, edu: true, onRespond: (_, _) async {}),
                ToolGroup(tools: generalTools, edu: false, onRespond: (_, _) async {}),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('完成了 3 项学习记录与核验'), findsOneWidget);
      expect(find.text('整理了 3 处学习资料与记录'), findsOneWidget);
      expect(find.text('执行 1 条命令 · 读了 2 个文件'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('TraceUsageFooter hides cost/token/cache telemetry in edu=true and preserves them in edu=false', (
      tester,
    ) async {
      final start = DateTime(2026, 12, 31, 10, 0, 0);
      final trace = TurnTrace(
        turn: 1,
        startSeq: 1,
        start: start,
        endSeq: 4,
        end: start.add(const Duration(seconds: 12)),
        endReason: const TurnEndReason('completed'),
        spans: [
          TraceSpan(
            seq: 1,
            step: 1,
            kind: TraceKind.model,
            start: start,
            end: start.add(const Duration(seconds: 8)),
            firstToken: start.add(const Duration(seconds: 1)),
            provider: 'deepseek-official',
            model: 'deepseek-v4-pro',
            usage: const TokenUsage(
              inputTokens: 12000,
              outputTokens: 600,
              cacheReadTokens: 8000,
              reasoningTokens: 200,
            ),
            hasText: true,
          ),
          TraceSpan(
            seq: 2,
            step: 1,
            kind: TraceKind.tool,
            start: start.add(const Duration(seconds: 8)),
            end: start.add(const Duration(seconds: 12)),
            callId: 't1',
            toolName: 'bash',
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: withTestFonts(applyEduStudioTheme(buildLightTheme())),
          locale: AppLocale.zhCN,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          home: Scaffold(
            body: Column(
              children: [
                TraceUsageFooter(key: const ValueKey('edu-footer'), trace: trace, edu: true),
                TraceUsageFooter(key: const ValueKey('dev-footer'), trace: trace, edu: false),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final eduFooter = find.byKey(const ValueKey('edu-footer'));
      expect(find.descendant(of: eduFooter, matching: find.text('本轮用时')), findsOneWidget);
      expect(find.descendant(of: eduFooter, matching: find.text('讲解步骤')), findsOneWidget);
      expect(find.descendant(of: eduFooter, matching: find.text('核验与资料')), findsOneWidget);
      expect(find.descendant(of: eduFooter, matching: find.textContaining('¥')), findsNothing);
      expect(find.descendant(of: eduFooter, matching: find.textContaining('缓存命中')), findsNothing);
      expect(find.descendant(of: eduFooter, matching: find.textContaining('tokens')), findsNothing);

      final devFooter = find.byKey(const ValueKey('dev-footer'));
      expect(find.descendant(of: devFooter, matching: find.text('缓存命中')), findsOneWidget);
      expect(find.descendant(of: devFooter, matching: find.text('输入')), findsOneWidget);
      expect(find.descendant(of: devFooter, matching: find.text('输出')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
