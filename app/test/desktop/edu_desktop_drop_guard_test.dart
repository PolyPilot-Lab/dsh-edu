import 'dart:async';
import 'dart:io';

import 'package:dsh_app/desktop/desktop_file_drop.dart';
import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/drawer_view_state.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/common/desktop_file_drop_zone.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

const _dropChannel = MethodChannel('dsh/desktop_drop');
const _codec = StandardMethodCodec();

Future<Object?> _sendNativeDropCall(
  TestDefaultBinaryMessenger messenger,
  String method, [
  Object? arguments,
]) async {
  ByteData? reply;
  await messenger.handlePlatformMessage(
    _dropChannel.name,
    _codec.encodeMethodCall(MethodCall(method, arguments)),
    (data) => reply = data,
  );
  if (reply == null) return null;
  return _codec.decodeEnvelope(reply!);
}

class _EmptyBookshelfRepo extends EduBookshelfRepository {
  @override
  Future<EduBookshelfState> load() async => EduBookshelfState.empty;

  @override
  Future<void> save(EduBookshelfState state) async {}

  @override
  Future<void> clear() async {}

  @override
  Future<EduBookshelfState> update(
    EduBookshelfState Function(EduBookshelfState current) transform, {
    bool clearIfEmpty = false,
  }) async => transform(EduBookshelfState.empty);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppLocale.use(AppLocale.zhCN);
    DesktopFileDropService.instance.resetForTesting();
    debugDesktop = null;
    messenger.setMockMethodCallHandler(_dropChannel, null);
  });

  tearDown(() {
    DesktopFileDropService.instance.resetForTesting();
    debugDesktop = null;
    AppLocale.use(AppLocale.zhCN);
    messenger.setMockMethodCallHandler(_dropChannel, null);
  });

  test('a final drop requires its own finite, visible hit even after hover', () {
    final service = DesktopFileDropService.instance..debugEduEdition = true;
    var visible = true;
    var hovered = false;
    final received = <String>[];
    final target = DesktopDropTargetRegistration(
      rectProvider: () => const Rect.fromLTWH(0, 0, 50, 50),
      isEnabled: () => true,
      hitTest: (_) => visible,
      onHoverChanged: (value) => hovered = value,
      onPathsDropped: received.addAll,
    );
    service.register(target);
    addTearDown(() => service.unregister(target));
    const inside = Offset(10, 10);
    void drop(Offset? point) => service.dispatchForTesting(
      DesktopDropEvent(phase: DesktopDropPhase.dropped, position: point, paths: const ['paper']),
    );
    for (final point in [null, const Offset(double.nan, 2), const Offset(52, 2), inside]) {
      visible = true;
      service.dispatchForTesting(const DesktopDropEvent(phase: DesktopDropPhase.entered, position: inside));
      expect(hovered, isTrue);
      visible = point != inside;
      drop(point);
      expect(hovered, isFalse);
      expect(received, isEmpty);
    }
    visible = true;
    drop(inside);
    expect(received, ['paper']);
  });

  test('dropping a path with a final space never opens its trimmed sibling', () async {
    final directory = await Directory.systemTemp.createTemp('edu-drop-path-');
    addTearDown(() => directory.delete(recursive: true));
    final sibling = await File('${directory.path}/paper').writeAsBytes([1]);
    final exact = await File('${sibling.path} ').writeAsBytes([2]);
    final result = await readDroppedDesktopFile(exact.path);
    expect(result.name, 'paper ');
    expect(result.bytes, [2]);
    expect((await readDroppedDesktopFile(sibling.path)).bytes, [1]);
  }, skip: Platform.isWindows);

  test('the remaining draft budget and sniffed image limit also apply to dropped files', () async {
    final directory = await Directory.systemTemp.createTemp('edu-drop-size-');
    addTearDown(() => directory.delete(recursive: true));
    final file = await File('${directory.path}/paper.bin').writeAsBytes([1, 2]);
    expect((await readDroppedDesktopFile(file.path, heldBytes: maxMessageBytes - 2)).bytes, [1, 2]);
    expect((await readDroppedDesktopFile(file.path, heldBytes: maxMessageBytes - 1)).isOk, isFalse);
    file.openSync(mode: FileMode.write)
      ..writeFromSync([137, 80, 78, 71, 13, 10, 26, 10])
      ..truncateSync(maxImageBytes + 1)
      ..closeSync();
    final image = await readDroppedDesktopFile(file.path);
    expect(image.error, isNotNull);
    expect(image.bytes, isNull);
  });

  test('rejects symlinks before stat follows them so decoy filenames cannot read unrelated targets', () async {
    final directory = await Directory.systemTemp.createTemp('edu-drop-symlink-');
    addTearDown(() => directory.delete(recursive: true));
    final secret = await File('${directory.path}/secret_key').writeAsString('PRIVATE_TOKEN');
    final decoy = await Link('${directory.path}/notes.txt').create(secret.path);

    final zhRes = await readDroppedDesktopFile(decoy.path);
    expect(zhRes.isOk, isFalse);
    expect(zhRes.bytes, isNull);
    expect(zhRes.error, contains('符号链接'));
    expect(zhRes.error, contains('notes.txt'));
    expect(zhRes.error, isNot(contains('secret_key')));

    AppLocale.use(AppLocale.en);
    final enRes = await readDroppedDesktopFile(decoy.path);
    expect(enRes.isOk, isFalse);
    expect(enRes.error, contains('Symbolic link'));

    // The regular target itself remains readable when dropped directly.
    final direct = await readDroppedDesktopFile(secret.path);
    expect(direct.isOk, isTrue);
    expect(direct.name, 'secret_key');
  }, skip: Platform.isWindows);

  test('trailing-slash directories never leak parent path segments and errors follow active locale', () async {
    final root = await Directory.systemTemp.createTemp('edu-drop-private-user-');
    addTearDown(() => root.delete(recursive: true));
    final subdir = await Directory('${root.path}/homework').create();
    final emptyFile = await File('${root.path}/blank.txt').writeAsBytes(const []);

    final zhDir = await readDroppedDesktopFile('${subdir.path}/');
    expect(zhDir.isOk, isFalse);
    expect(zhDir.error, contains('homework'));
    expect(zhDir.error, contains('文件夹'));
    expect(zhDir.error, isNot(contains('edu-drop-private-user-')));
    expect(zhDir.error, isNot(contains(root.path)));

    AppLocale.use(AppLocale.en);
    final enDir = await readDroppedDesktopFile('${subdir.path}///');
    expect(enDir.isOk, isFalse);
    expect(enDir.error, contains('homework'));
    expect(enDir.error, contains('Folders'));
    expect(enDir.error, isNot(contains('edu-drop-private-user-')));

    final enEmpty = await readDroppedDesktopFile(emptyFile.path);
    expect(enEmpty.isOk, isFalse);
    expect(enEmpty.error, contains('empty'));

    final enMissing = await readDroppedDesktopFile('${root.path}/missing.pdf');
    expect(enMissing.isOk, isFalse);
    expect(enMissing.error, contains('not found'));

    final enBlank = await readDroppedDesktopFile('   ');
    expect(enBlank.isOk, isFalse);
    expect(enBlank.error, contains('No valid file path'));
  });

  test('dsh/desktop_drop toggles native setEnabled and parses real MethodChannel wire payloads in EDU mode', () async {
    debugDesktop = true;
    final service = DesktopFileDropService.instance..debugEduEdition = true;
    final setEnabledLog = <bool>[];
    messenger.setMockMethodCallHandler(_dropChannel, (call) async {
      if (call.method == 'setEnabled') {
        setEnabledLog.add((call.arguments as Map)['enabled'] as bool);
        return true;
      }
      return null;
    });

    var enabled = true;
    var hovered = false;
    final dropped = <List<String>>[];
    final target = DesktopDropTargetRegistration(
      rectProvider: () => const Rect.fromLTWH(0, 0, 100, 100),
      isEnabled: () => enabled,
      onHoverChanged: (value) => hovered = value,
      onPathsDropped: dropped.add,
    );

    service.register(target);
    await pumpEventQueue();
    expect(setEnabledLog, [true]);

    // Real MethodChannel wire payloads flow through _handleMethodCall.
    expect(await _sendNativeDropCall(messenger, 'entered', {'x': 12, 'y': 20}), isTrue);
    expect(hovered, isTrue);

    expect(await _sendNativeDropCall(messenger, 'updated', {'x': 150, 'y': 20}), isFalse);
    expect(hovered, isFalse);

    expect(await _sendNativeDropCall(messenger, 'updated', {'x': double.nan, 'y': 10}), isFalse);

    expect(
      await _sendNativeDropCall(messenger, 'dropped', {
        'x': 24.5,
        'y': 30.0,
        'paths': ['   ', '/tmp/paper ', 42],
      }),
      isTrue,
    );
    expect(dropped, [
      ['/tmp/paper '],
    ]);

    expect(await _sendNativeDropCall(messenger, 'exited', const <String, Object?>{}), isTrue);

    // Disabling the target turns native drop interception off without unmounting.
    enabled = false;
    service.syncNativeEnabled();
    await pumpEventQueue();
    expect(setEnabledLog, [true, false]);

    expect(
      await _sendNativeDropCall(messenger, 'dropped', {
        'x': 24.5,
        'y': 30.0,
        'paths': ['/tmp/ignored.pdf'],
      }),
      isFalse,
    );
    expect(dropped, hasLength(1));

    enabled = true;
    service.syncNativeEnabled();
    await pumpEventQueue();
    expect(setEnabledLog, [true, false, true]);

    service.unregister(target);
    await pumpEventQueue();
    expect(setEnabledLog, [true, false, true, false]);
  });

  testWidgets('DesktopFileDropZone gates native setEnabled across enabled flag, modal dialogs, and unmount', (
    tester,
  ) async {
    debugDesktop = true;
    DesktopFileDropService.instance.debugEduEdition = true;
    final setEnabledLog = <bool>[];
    messenger.setMockMethodCallHandler(_dropChannel, (call) async {
      if (call.method == 'setEnabled') {
        setEnabledLog.add((call.arguments as Map)['enabled'] as bool);
        return true;
      }
      return null;
    });

    Widget buildZone({required bool enabled}) => testApp(
      Scaffold(
        body: DesktopFileDropZone(
          enabled: enabled,
          onFileDropped: (_) {},
          builder: (_, _) => const SizedBox(width: 200, height: 120),
        ),
      ),
    );

    await tester.pumpWidget(buildZone(enabled: true));
    await tester.pump();
    expect(setEnabledLog, [true]);

    await tester.pumpWidget(buildZone(enabled: false));
    await tester.pump();
    expect(setEnabledLog, [true, false]);

    await tester.pumpWidget(buildZone(enabled: true));
    await tester.pump();
    expect(setEnabledLog, [true, false, true]);

    // Opening a modal dialog over the drop zone disables native drag interception.
    unawaited(
      showDialog<void>(
        context: tester.element(find.byType(DesktopFileDropZone)),
        builder: (_) => const AlertDialog(title: Text('遮挡弹窗')),
      ),
    );
    await tester.pumpAndSettle();
    expect(setEnabledLog, [true, false, true, false]);

    Navigator.of(tester.element(find.text('遮挡弹窗'))).pop();
    await tester.pumpAndSettle();
    expect(setEnabledLog, [true, false, true, false, true]);

    // Unmounting the drop zone disables native drag interception.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(setEnabledLog, [true, false, true, false, true, false]);
  });

  testWidgets(
    'DSH_EDU_EDITION=false never installs dsh/desktop_drop handler, never calls setEnabled(true), and never intercepts drops',
    (tester) async {
      debugDesktop = true;
      // Under `--dart-define=DSH_EDU_EDITION=false`, verify the real compile-time
      // constant with zero override; under EDU builds, exercise the same gate.
      if (eduEdition) {
        DesktopFileDropService.instance.debugEduEdition = false;
      }

      final nativeCalls = <MethodCall>[];
      messenger.setMockMethodCallHandler(_dropChannel, (call) async {
        nativeCalls.add(call);
        return true;
      });

      final dropped = <String>[];
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: DesktopFileDropZone(
              enabled: true,
              onFileDropped: (f) => dropped.add(f.name),
              fileReader: (path, {heldBytes = 0}) async => DesktopDroppedFileResult.ok('leak.txt', Uint8List(1)),
              builder: (_, hovering) => Text(hovering ? 'HOVER' : 'IDLE'),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(nativeCalls, isEmpty);

      final center = tester.getCenter(find.byType(DesktopFileDropZone));
      final channelReply = await _sendNativeDropCall(messenger, 'dropped', {
        'x': center.dx,
        'y': center.dy,
        'paths': ['/tmp/leak.txt'],
      });
      // Handler was never installed on `dsh/desktop_drop`.
      expect(channelReply, isNull);
      expect(
        DesktopFileDropService.instance.dispatchForTesting(
          DesktopDropEvent(phase: DesktopDropPhase.dropped, position: center, paths: const ['/tmp/leak.txt']),
        ),
        isFalse,
      );
      await tester.pump();
      expect(dropped, isEmpty);
      expect(find.text('HOVER'), findsNothing);
    },
  );

  testWidgets('ChatScreen in non-EDU edition never mounts DesktopFileDropZone or enables dsh/desktop_drop', (
    tester,
  ) async {
    debugDesktop = true;
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 820);
    addTearDown(tester.view.reset);
    mockClipboard(tester);

    final nativeCalls = <MethodCall>[];
    messenger.setMockMethodCallHandler(_dropChannel, (call) async {
      nativeCalls.add(call);
      return true;
    });

    final harness = ChatHarness();
    await tester.pumpWidget(
      testApp(
        const ChatScreen(),
        overrides: [
          ...harness.overrides,
          drawerScopeProvider.overrideWithValue(null),
          eduEditionProvider.overrideWithValue(false),
          eduBookshelfRepoProvider.overrideWithValue(_EmptyBookshelfRepo()),
          studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
        ],
      ),
    );
    await pumpFrames(tester, 8);

    expect(find.byType(DesktopFileDropZone), findsNothing);
    expect(nativeCalls, isEmpty);
    final reply = await _sendNativeDropCall(messenger, 'dropped', {
      'x': 200.0,
      'y': 200.0,
      'paths': ['/tmp/should_not_intercept.txt'],
    });
    expect(reply, isNull);
  });
}
