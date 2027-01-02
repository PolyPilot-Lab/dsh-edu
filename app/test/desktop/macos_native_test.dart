import 'dart:io';

import 'package:dsh_app/desktop/local_computer.dart';
import 'package:dsh_app/desktop/native/files_channel.dart';
import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/desktop/ui/desktop_bits.dart' show DesktopHover;
import 'package:dsh_app/desktop/ui/window_controls.dart';
import 'package:dsh_app/desktop/window.dart';
import 'package:dsh_app/state/edu_desk_theme.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:dsh_app/ui/shell/page_frame.dart';
import 'package:dsh_app/ui/chat/model_sheet.dart' show ModelChip;
import 'package:dsh_app/ui/shell/session_search_page.dart' show SessionSearchPage;
import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import '../chat/support/harness.dart' show mockClipboard;
import '../shell/adaptive/support.dart' show freezeClocks, thawClocks;
import 'support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('desk search fills the space before model and opens search, and active sessions restore board', (
    tester,
  ) async {
    useDesktop(tester, DesktopWindow.minimumSize);
    freezeClocks();
    addTearDown(thawClocks);
    mockClipboard(tester);
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      desktopApp(overrides: [...desktopOverrides(session: null), eduEditionProvider.overrideWithValue(true)]),
    );
    Future<void> settleFrames() async {
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 48));
      }
    }

    await settleFrames();
    final search = find.byKey(const ValueKey('desktop-title-search'));
    double checkRow() {
      expect(search, findsOneWidget);
      final field = tester.getRect(search);
      final model = tester.getRect(find.byType(ModelChip).first);
      // Desktop Home Desk already renders the whiteboard card, so the header omits the duplicate board button.
      expect(find.byKey(const ValueKey('chat-edu-board')), findsNothing);
      expect(field.height, 44);
      expect(field.top, model.top);
      expect(field.bottom, model.bottom);
      expect(model.left - field.right, greaterThan(0));
      return field.width;
    }

    final initialWidth = checkRow();
    final container = ProviderScope.containerOf(tester.element(search), listen: false);
    for (final paper in EduPaper.values) {
      await container.read(eduPaperProvider.notifier).select(paper);
      await settleFrames();
      final palette = EduStudioPalette.forPaper(paper);
      final bar = tester.widget<DesktopHover>(search);
      expect(bar.rest, palette.searchStyle.fill);
      expect(bar.border?.color, palette.searchStyle.hairline);
      expect(checkRow(), initialWidth);
    }

    await tester.tap(find.byTooltip('收起侧栏').first);
    await settleFrames();
    expect(checkRow(), greaterThan(initialWidth));
    await tester.tap(search);
    await settleFrames();
    expect(find.byType(SessionSearchPage), findsOneWidget);

    // Popping search and entering an active session restores the header whiteboard button aligned with ModelChip.
    Navigator.of(tester.element(find.byType(SessionSearchPage))).pop();
    await settleFrames();
    container.read(currentSessionProvider.notifier).select('a');
    await settleFrames();
    final model = tester.getRect(find.byType(ModelChip).first);
    final board = tester.getRect(find.byKey(const ValueKey('chat-edu-board')));
    expect(board.top, model.top);
    expect(board.bottom, model.bottom);
  });

  testWidgets('macOS uses one transparent toolbar with traffic lights clear of root navigation', (tester) async {
    useDesktop(tester, DesktopWindow.minimumSize);
    freezeClocks();
    addTearDown(thawClocks);
    mockClipboard(tester);
    SharedPreferences.setMockInitialValues({
      'desktop.window_bounds': ['0', '0', '880', '600'],
    });
    final window = DesktopWindow.instance;
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('window_manager'), (call) async {
      calls.add(call);
      return false;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('dev.leanflutter.plugins/screen_retriever'), (_) async {
      return {
        'displays': [
          {
            'id': 'main',
            'size': {'width': 1280.0, 'height': 800.0},
          },
        ],
      };
    });
    // Keep the tray out of this test without starting a real menu-bar plugin.
    window.debugUseNativeWindowsTray = true;
    messenger.setMockMethodCallHandler(const MethodChannel('dsh/windows'), (_) async => false);
    addTearDown(() {
      windowManager.removeListener(window);
      window.debugReset();
    });
    await window.init();
    expect(calls.singleWhere((c) => c.method == 'setTitleBarStyle').arguments, {
      'titleBarStyle': 'hidden',
      'windowButtonVisibility': true,
    });

    await tester.pumpWidget(
      desktopApp(overrides: [...desktopOverrides(), windowControlsProvider.overrideWithValue(window)]),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey('desktop-window-close')), findsNothing);
    final fold = find.byTooltip('收起侧栏');
    final toggle = tester.getRect(fold);
    expect(toggle.left >= macControlsWidth || toggle.top >= macControlsHeight, isTrue);
    await tester.dragFrom(const Offset(160, 20), const Offset(50, 0));
    await tester.pump();
    expect(calls.map((c) => c.method), contains('startDragging'));

    // A root route replaces DesktopFrame entirely, so its back button has no Flutter toolbar above it.
    final navigator = Navigator.of(tester.element(fold), rootNavigator: true);
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final media = windowMedia(const MediaQueryData(size: DesktopWindow.minimumSize));
    expect(media.padding.top, macControlsHeight);
    expect(media.viewPadding.top, macControlsHeight);
    expect(media.padding.left, 0);
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => MediaQuery(
          data: media,
          child: const AppPage(title: '测试页面'),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final back = find.byTooltip('返回');
    final rect = tester.getRect(back);
    debugDefaultTargetPlatformOverride = null;
    expect(rect.left, greaterThanOrEqualTo(macControlsWidth));
    expect(rect.top, lessThan(macControlsHeight));
    await tester.tap(back);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(fold.hitTestable(), findsOneWidget);
    await tester.tap(fold);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byTooltip('展开侧栏'), findsOneWidget);
  }, skip: !Platform.isMacOS);

  test('macOS uses a writable npm prefix', () {
    final place = LocalHostPlace.ofThisComputer();
    expect(place.home.path, Platform.environment['HOME']);
    final path = place.environment['PATH']!.split(':');
    expect(path.first, endsWith('/Resources/node/bin'));
    expect(path, contains('${place.home.path}/.local/bin'));
    const codex = '/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS';
    if (File('$codex/codex').existsSync()) {
      expect(path.indexOf(codex), greaterThan(path.indexOf('${place.home.path}/.local/bin')));
      expect(path.where((dir) => dir == codex), hasLength(1));
    }
    if (!Platform.environment.keys.any((key) => key.toLowerCase() == 'npm_config_prefix')) {
      expect(place.environment['NPM_CONFIG_PREFIX'], '${place.home.path}/.local');
    }
  }, skip: !Platform.isMacOS);

  test('download names stay inside the DSH-Go folder and preserve spaces', () async {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final downloads = await Directory.systemTemp.createTemp('dsh downloads ');
    messenger.setMockMethodCallHandler(channel, (call) async => downloads.path);
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      await downloads.delete(recursive: true);
    });
    final input = await File('${downloads.path}/input').writeAsString('DSH Go');
    final result = await handleFilesChannel('saveToDownloads', {'path': input.path, 'name': '../文件 #1.txt'});
    final saved = File('${downloads.path}/DSH-Go/文件 #1.txt');
    expect(result, saved.path);
    expect(await saved.readAsString(), 'DSH Go');
  }, skip: !Platform.isMacOS);
}
