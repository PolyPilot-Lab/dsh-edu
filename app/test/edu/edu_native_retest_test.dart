import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/state/compose_inbox.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/edu/edu_micro_retest_sheet.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

class _Shelf extends EduBookshelfNotifier {
  @override
  EduBookshelfState build() => const EduBookshelfState(
    books: [
      EduSubjectBook(
        id: 'math',
        name: '高数',
        ledgerSubject: '数学',
        updatedAt: '2026-12-30',
        materials: [
          EduMaterialRecord(
            id: 'paper',
            fileName: '练习.csv',
            format: 'csv',
            importedAt: '2026-12-30',
            pages: [EduSourcePageRecord(pageNumber: 1, text: '题目,答案,解析\n请计算 2 加 3 的结果？,5,秘密解析')],
          ),
        ],
      ),
    ],
  );
}

class _Workspaces extends WorkspacesController {
  @override
  WorkspacesState build() => const WorkspacesState();
}

void main() {
  final now = DateTime.utc(2027, 1, 2);
  late File file;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final dir = Directory.systemTemp.createTempSync('native-retest-');
    addTearDown(() => dir.deleteSync(recursive: true));
    file = File('${dir.path}/ledger.json');
  });
  StudyLedgerItem saved() => StudyLedger.parse(file.readAsStringSync()).items.single;

  Future<void> tap(WidgetTester tester, Key key) async {
    final target = find.byKey(key);
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await pumpFrames(tester);
  }

  Future<ProviderContainer> open(WidgetTester tester, {bool seen = false}) async {
    file.writeAsStringSync(
      jsonEncode({
        'v': 1,
        'items': [
          {
            'key': '数学/练习.csv·第1题',
            'sessionId': 'original',
            'status': 'independent_pass',
            'nextReviewAt': now.toIso8601String(),
            'updatedAt': '2027-01-01',
            'sourceRef': '参考答案：5',
            'seenAnswer': seen,
          },
        ],
      }),
    );
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: EduBookshelfDrawerHost(now: now, onClose: () {}),
        ),
        overrides: [
          ...ChatHarness(connected: false, session: 'other').overrides,
          studyLedgerFileProvider.overrideWith((_) => file),
          eduBookshelfProvider.overrideWith(_Shelf.new),
          workspacesProvider.overrideWith(_Workspaces.new),
          eduBoardSnapshotsProvider.overrideWith((_) async => []),
        ],
      ),
    );
    await pumpFrames(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(EduBookshelfDrawerHost)));
    await tap(tester, const ValueKey('edu-drawer-tab-pending'));
    await tap(tester, const ValueKey('edu-pending-retest-math'));
    return container;
  }

  for (final answer in [null, '4', '5']) {
    testWidgets('verdict $answer survives immediate close without changing the owning chat', (tester) async {
      await open(tester);
      expect(find.text('请计算 2 加 3 的结果？'), findsOneWidget);
      if (answer == null) {
        await tap(tester, EduMicroRetestSheet.revealButtonKey);
      } else {
        await tester.enterText(find.byKey(EduMicroRetestSheet.answerFieldKey), answer);
        await tap(tester, EduMicroRetestSheet.submitButtonKey);
      }
      await tester.tap(find.byTooltip('关闭微复测'));
      await pumpFrames(tester);
      expect(saved().sessionId, 'original');
      expect(saved().reviewStage, answer == '5' ? 1 : 0);
      expect(saved().seenAnswer, answer != '5');
      expect(saved().status, answer == '5' ? StudyItemStatus.independentPass : StudyItemStatus.needsReview);
      expect(saved().nextReviewAt, answer == '5' ? '2027-01-05T00:00:00.000Z' : null);
    });
  }

  testWidgets('exposed cards cannot replay the original or insert prompts', (tester) async {
    final container = await open(tester, seen: true);
    expect(find.byType(EduMicroRetestSheet), findsNothing);
    expect(container.read(composeInboxProvider), isEmpty);
    expect(saved().seenAnswer, isTrue);
  });

  testWidgets('a switch during lock contention retires feedback and the pending write', (tester) async {
    final container = await open(tester);
    expect(find.textContaining('参考答案：5'), findsNothing);
    final before = file.readAsStringSync();
    final lock = File('${file.path}.lock')..writeAsStringSync('busy');
    await tap(tester, EduMicroRetestSheet.revealButtonKey);
    container.read(currentSessionProvider.notifier).select('next');
    lock.deleteSync();
    await pumpFrames(tester);
    expect(find.textContaining('秘密解析'), findsNothing);
    expect(file.readAsStringSync(), before);
  });

  testWidgets('a failed write blocks the solution and permits retry', (tester) async {
    await open(tester);
    final before = file.readAsStringSync();
    file.writeAsStringSync('broken');
    await tap(tester, EduMicroRetestSheet.revealButtonKey);
    expect(find.textContaining('记录未保存'), findsOneWidget);
    expect(find.textContaining('秘密解析'), findsNothing);
    expect(file.readAsStringSync(), 'broken');
    file.writeAsStringSync(before);
    await tap(tester, EduMicroRetestSheet.revealButtonKey);
    expect(saved().seenAnswer, isTrue);
  });

  testWidgets('closing while the ledger lock is held cancels a pending reveal', (tester) async {
    await open(tester);
    final before = file.readAsStringSync();
    final lock = File('${file.path}.lock')..writeAsStringSync('busy');
    await tap(tester, EduMicroRetestSheet.revealButtonKey);
    await tester.tap(find.byTooltip('关闭微复测'));
    await pumpFrames(tester);
    lock.deleteSync();
    await pumpFrames(tester);
    expect(file.readAsStringSync(), before);
  });
}
