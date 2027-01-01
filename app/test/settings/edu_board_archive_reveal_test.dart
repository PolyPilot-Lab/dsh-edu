import 'package:dsh_app/board/edu_board_archive.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/settings/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../phone/support.dart' show FixedActiveHost, FixedHosts;
import '../shell/golden_harness.dart';

class _Archive extends EduBoardArchive {
  final snapshot = EduBoardSnapshot.fromDoc(
    parseEduBoard('''
      {"id":"board","title":"分步复习","steps":[
        {"id":"q","kind":"problem","body":"原题"},
        {"id":"n","kind":"note","body":"检查单位","cues":[{"kind":"link","toStepId":"a","note":"隐藏批注"}]},
        {"id":"a","kind":"result","body":"答案是4","why":"隐藏解析"}
      ]}
    ''')!,
    revealedCount: 2,
  );

  @override
  Future<EduBoardSnapshot?> loadSnapshot(String id, {String? sessionId}) async =>
      id == snapshot.id && sessionId == snapshot.sessionId ? snapshot : null;
}

void main() {
  testWidgets('settings copies only the revealed steps of the loaded board', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 2600);
    addTearDown(tester.view.reset);
    final archive = _Archive();
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(
      goldenApp(
        home: const SettingsScreen(),
        brightness: Brightness.light,
        overrides: [
          activeHostProvider.overrideWith(() => FixedActiveHost(HostRef.local)),
          hostsProvider.overrideWith(FixedHosts.new),
          localRuntimeProvider.overrideWith(
            () => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus)),
          ),
          settingsProvider.overrideWith(() => FakeSettings(const AppSettings(loaded: true))),
          eduEditionProvider.overrideWithValue(true),
          studyLedgerProvider.overrideWith((_) async => StudyLedger.empty),
          eduBoardArchiveProvider.overrideWithValue(archive),
          // A stale index must not override the progress in the loaded payload.
          eduBoardSnapshotsProvider.overrideWith(
            (_) async => [archive.snapshot.copyWith(rawBoardJson: '', revealedCount: 3)],
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-settings-board-archive')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分步复习'));
    await tester.pumpAndSettle();
    expect(copied, contains('原题'));
    expect(copied, contains('检查单位'));
    expect(copied, isNot(contains('答案是4')));
    expect(copied, isNot(contains('隐藏解析')));
    expect(copied, isNot(contains('隐藏批注')));
  });
}
