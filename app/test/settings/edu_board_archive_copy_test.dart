import 'dart:async';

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
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../phone/support.dart' show FixedActiveHost, FixedHosts;
import '../shell/golden_harness.dart';

class _Archive extends EduBoardArchive {
  _Archive([this.prefix = '']);
  final String prefix;
  Completer<void>? loading;
  late final boards = [
    for (final session in [null, 'A', 'B'])
      EduBoardSnapshot.fromDoc(
        parseEduBoard('{"id":"same","title":"${prefix}Board $session","steps":[{"body":"${prefix}Notes $session"}]}')!,
        sessionId: session,
      ),
  ];

  @override
  Future<EduBoardSnapshot?> loadSnapshot(String id, {String? sessionId}) async {
    await loading?.future;
    return boards.singleWhere((board) => board.id == id && board.sessionId == sessionId);
  }

  @override
  Future<List<EduBoardSnapshot>> listSnapshots({String? subject, bool includePayload = false}) async => [
    for (final board in boards) board.copyWith(rawBoardJson: ''),
  ];
}

void main() {
  testWidgets('settings copies only the selected host and session, including across pending reads', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 2600);
    addTearDown(tester.view.reset);
    final archive = _Archive();
    final remote = _Archive('Remote ');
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
          eduBoardArchiveProvider.overrideWith((ref) => ref.watch(activeHostProvider).isLocal ? archive : remote),
        ],
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edu-settings-board-archive')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Board B'));
    await tester.pumpAndSettle();
    expect(copied, contains('Notes B'));
    expect(copied, isNot(contains('Notes A')));
    expect(copied, isNot(contains('Notes null')));
    copied = null;
    final container = ProviderScope.containerOf(tester.element(find.byType(SettingsScreen)), listen: false);
    await tester.tap(find.byKey(const ValueKey('edu-settings-board-archive')));
    await tester.pumpAndSettle();
    archive.loading = Completer<void>();
    await tester.tap(find.text('Board B'));
    await tester.pump();
    container.read(activeHostProvider.notifier).select(const HostRef.ssh('lab'));
    await tester.pumpAndSettle();
    archive.loading!.complete();
    await tester.pumpAndSettle();
    expect(copied, isNull);
    expect(find.text('Board B'), findsNothing);
    await tester.tap(find.text('Remote Board B'));
    await tester.pumpAndSettle();
    expect(copied, contains('Remote Notes B'));
  });
}
