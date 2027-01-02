import 'dart:io';
import 'dart:ui';

import 'package:dsh_app/desktop/desktop_file_drop.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a final drop requires its own finite, visible hit even after hover', () {
    final service = DesktopFileDropService.instance;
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
}
