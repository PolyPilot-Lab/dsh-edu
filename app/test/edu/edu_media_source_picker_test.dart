import 'dart:io';

import 'package:dsh_app/desktop/platform.dart';
import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/edu_edition.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/edu/edu_material_intake_sheet.dart';
import 'package:dsh_app/ui/edu/edu_media_source_picker.dart';
import 'package:dsh_app/ui/edu/edu_study_desk.dart';
import 'package:dsh_app/ui/shell/sessions_drawer.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

final _samplePhotoBytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);

class _RecordingPicker implements AttachmentPicker {
  _RecordingPicker({this.cameraResult, this.galleryResults = const [], this.cameraError, this.galleryError});

  final DraftAttachment? cameraResult;
  final List<DraftAttachment> galleryResults;
  final Object? cameraError;
  final Object? galleryError;

  int takePhotoCalls = 0;
  final List<int> pickImagesLimits = <int>[];

  @override
  Future<DraftAttachment?> takePhoto() async {
    takePhotoCalls += 1;
    if (cameraError case final error?) throw error;
    return cameraResult;
  }

  @override
  Future<List<DraftAttachment>> pickImages({required int limit}) async {
    pickImagesLimits.add(limit);
    if (galleryError case final error?) throw error;
    return galleryResults;
  }

  @override
  Future<PickedAttachments> pickFiles({int limit = maxAttachments, int heldBytes = 0}) async =>
      const PickedAttachments([]);

  @override
  Future<String?> pickTextFile({int maxBytes = 64 * 1024}) async => null;
}

class _MemoryBookshelfRepo extends EduBookshelfRepository {
  EduBookshelfState _state = EduBookshelfState.empty;

  @override
  Future<EduBookshelfState> load() async => _state;

  @override
  Future<void> save(EduBookshelfState state) async => _state = state;

  @override
  Future<void> clear() async => _state = EduBookshelfState.empty;
}

Widget _wrapHost({required Widget Function(BuildContext context) builder, ThemeData? theme}) => MaterialApp(
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  locale: const Locale('zh'),
  theme: theme ?? buildLightTheme(),
  home: Scaffold(body: Builder(builder: builder)),
);

Future<void> _setViewport(WidgetTester tester, Size size) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('pickEduIntakePhoto', () {
    testWidgets('mobile shows 拍照 and 从相册选择 and invokes takePhoto when 拍照 is chosen', (tester) async {
      await _setViewport(tester, const Size(390, 844));
      final picker = _RecordingPicker(
        cameraResult: DraftAttachment.sniff('camera_q1.png', _samplePhotoBytes),
        galleryResults: [DraftAttachment.sniff('gallery_q1.png', _samplePhotoBytes)],
      );
      ({String name, Uint8List bytes})? picked;

      await tester.pumpWidget(
        _wrapHost(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              picked = await pickEduIntakePhoto(context, picker, desktopOverride: false);
            },
            child: const Text('选图'),
          ),
        ),
      );

      await tester.tap(find.text('选图'));
      await tester.pumpAndSettle();

      expect(find.text('拍照'), findsOneWidget);
      expect(find.text('从相册选择'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('拍照'));
      await tester.pumpAndSettle();

      expect(picker.takePhotoCalls, 1);
      expect(picker.pickImagesLimits, isEmpty);
      expect(picked?.name, 'camera_q1.png');
      expect(picked?.bytes, _samplePhotoBytes);
    });

    testWidgets('mobile invokes pickImages(limit: 1) when 从相册选择 is chosen', (tester) async {
      await _setViewport(tester, const Size(390, 844));
      final picker = _RecordingPicker(
        cameraResult: DraftAttachment.sniff('camera_q1.png', _samplePhotoBytes),
        galleryResults: [DraftAttachment.sniff('album_q2.png', _samplePhotoBytes)],
      );
      ({String name, Uint8List bytes})? picked;

      await tester.pumpWidget(
        _wrapHost(
          theme: buildDarkTheme(),
          builder: (context) => ElevatedButton(
            onPressed: () async {
              picked = await pickEduIntakePhoto(context, picker, desktopOverride: false);
            },
            child: const Text('选图'),
          ),
        ),
      );

      await tester.tap(find.text('选图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('从相册选择'));
      await tester.pumpAndSettle();

      expect(picker.takePhotoCalls, 0);
      expect(picker.pickImagesLimits, [1]);
      expect(picked?.name, 'album_q2.png');
      expect(picked?.bytes, _samplePhotoBytes);
      expect(tester.takeException(), isNull);
    });

    testWidgets('mobile returns null without falling back to pickImages when camera capture is cancelled', (
      tester,
    ) async {
      await _setViewport(tester, const Size(390, 844));
      final picker = _RecordingPicker(
        cameraResult: null,
        galleryResults: [DraftAttachment.sniff('should_not_be_used.png', _samplePhotoBytes)],
      );
      var completed = false;
      ({String name, Uint8List bytes})? picked;

      await tester.pumpWidget(
        _wrapHost(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              picked = await pickEduIntakePhoto(context, picker, desktopOverride: false);
              completed = true;
            },
            child: const Text('选图'),
          ),
        ),
      );

      await tester.tap(find.text('选图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('拍照'));
      await tester.pumpAndSettle();

      expect(completed, isTrue);
      expect(picked, isNull);
      expect(picker.takePhotoCalls, 1);
      expect(picker.pickImagesLimits, isEmpty);
    });

    testWidgets('mobile returns null without calling either picker when bottom sheet is dismissed', (tester) async {
      await _setViewport(tester, const Size(390, 844));
      final picker = _RecordingPicker(
        cameraResult: DraftAttachment.sniff('cam.png', _samplePhotoBytes),
        galleryResults: [DraftAttachment.sniff('gal.png', _samplePhotoBytes)],
      );
      ({String name, Uint8List bytes})? picked;
      var completions = 0;

      await tester.pumpWidget(
        _wrapHost(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              picked = await pickEduIntakePhoto(context, picker, desktopOverride: false);
              completions += 1;
            },
            child: const Text('选图'),
          ),
        ),
      );

      // Dismiss via explicit 取消 button.
      await tester.tap(find.text('选图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      expect(completions, 1);
      expect(picked, isNull);
      expect(picker.takePhotoCalls, 0);
      expect(picker.pickImagesLimits, isEmpty);

      // Dismiss via tapping the modal scrim outside the sheet.
      await tester.tap(find.text('选图'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      expect(completions, 2);
      expect(picked, isNull);
      expect(picker.takePhotoCalls, 0);
      expect(picker.pickImagesLimits, isEmpty);
    });

    testWidgets('mobile camera PlatformException shows clear notice, returns null, and does not open gallery', (
      tester,
    ) async {
      await _setViewport(tester, const Size(390, 844));
      final picker = _RecordingPicker(
        cameraError: PlatformException(code: 'camera_access_denied', message: 'denied'),
        galleryResults: [DraftAttachment.sniff('should_not_be_used.png', _samplePhotoBytes)],
      );
      ({String name, Uint8List bytes})? picked;
      var completed = false;

      await tester.pumpWidget(
        _wrapHost(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              picked = await pickEduIntakePhoto(context, picker, desktopOverride: false);
              completed = true;
            },
            child: const Text('选图'),
          ),
        ),
      );

      await tester.tap(find.text('选图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('拍照'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(completed, isTrue);
      expect(picked, isNull);
      expect(picker.takePhotoCalls, 1);
      expect(picker.pickImagesLimits, isEmpty);
      expect(find.textContaining('相机权限'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('mobile camera MissingPluginException shows clear notice and returns null safely', (tester) async {
      await _setViewport(tester, const Size(390, 844));
      final picker = _RecordingPicker(cameraError: MissingPluginException('no camera'));
      ({String name, Uint8List bytes})? picked;

      await tester.pumpWidget(
        _wrapHost(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              picked = await pickEduIntakePhoto(context, picker, desktopOverride: false);
            },
            child: const Text('选图'),
          ),
        ),
      );

      await tester.tap(find.text('选图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('拍照'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(picked, isNull);
      expect(picker.takePhotoCalls, 1);
      expect(picker.pickImagesLimits, isEmpty);
      expect(find.textContaining('不支持相机'), findsOneWidget);
    });

    testWidgets('desktop directly calls pickImages(limit: 1) without presenting camera sheet', (tester) async {
      await _setViewport(tester, const Size(1024, 768));
      final picker = _RecordingPicker(
        cameraResult: DraftAttachment.sniff('camera_never.png', _samplePhotoBytes),
        galleryResults: [DraftAttachment.sniff('desktop_scan.png', _samplePhotoBytes)],
      );
      ({String name, Uint8List bytes})? picked;

      await tester.pumpWidget(
        _wrapHost(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              picked = await pickEduIntakePhoto(context, picker, desktopOverride: true);
            },
            child: const Text('桌面选图'),
          ),
        ),
      );

      await tester.tap(find.text('桌面选图'));
      await tester.pumpAndSettle();

      expect(find.text('拍照'), findsNothing);
      expect(find.text('从相册选择'), findsNothing);
      expect(picker.takePhotoCalls, 0);
      expect(picker.pickImagesLimits, [1]);
      expect(picked?.name, 'desktop_scan.png');
      expect(picked?.bytes, _samplePhotoBytes);
    });

    testWidgets('gallery PlatformException shows clear notice and returns null safely', (tester) async {
      await _setViewport(tester, const Size(390, 844));
      final picker = _RecordingPicker(
        galleryError: PlatformException(code: 'photo_access_denied', message: 'denied'),
      );
      ({String name, Uint8List bytes})? picked;

      await tester.pumpWidget(
        _wrapHost(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              picked = await pickEduIntakePhoto(context, picker, desktopOverride: false);
            },
            child: const Text('选图'),
          ),
        ),
      );

      await tester.tap(find.text('选图'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('从相册选择'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(picked, isNull);
      expect(picker.takePhotoCalls, 0);
      expect(picker.pickImagesLimits, [1]);
      expect(find.textContaining('相册权限'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('integrates cleanly with EduMaterialIntakeSheet for mobile gallery selection', (tester) async {
      await _setViewport(tester, const Size(390, 844));
      final picker = _RecordingPicker(galleryResults: [DraftAttachment.sniff('worksheet_p3.png', _samplePhotoBytes)]);
      EduIntakeResult? intakeResult;

      await tester.pumpWidget(
        _wrapHost(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              intakeResult = await showEduMaterialIntakeSheet(
                context,
                onPickPhoto: () => pickEduIntakePhoto(context, picker, desktopOverride: false),
              );
            },
            child: const Text('打开导入'),
          ),
        ),
      );

      await tester.tap(find.text('打开导入'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('拍照/选图'));
      await tester.pumpAndSettle();

      expect(find.text('拍照'), findsOneWidget);
      expect(find.text('从相册选择'), findsOneWidget);

      await tester.tap(find.text('从相册选择'));
      await tester.pumpAndSettle();

      expect(picker.pickImagesLimits, [1]);
      expect(picker.takePhotoCalls, 0);
      expect(find.text('worksheet_p3.png'), findsOneWidget);

      await tester.tap(find.text('遮答案先试做'));
      await tester.pumpAndSettle();

      expect(intakeResult?.sourceName, 'worksheet_p3.png');
      expect(intakeResult?.imageBytes, _samplePhotoBytes);
      expect(tester.takeException(), isNull);
    });
  });

  group('ChatScreen and SessionsDrawer call-site wiring', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      debugDesktop = false;
      addTearDown(() => debugDesktop = null);
    });

    testWidgets('ChatScreen intake onPickPhoto lets mobile users pick from gallery', (tester) async {
      usePhoneView(tester);
      mockClipboard(tester);
      final picker = _RecordingPicker(galleryResults: [DraftAttachment.sniff('chat_album.png', _samplePhotoBytes)]);
      final harness = ChatHarness();
      await tester.pumpWidget(
        testApp(
          const ChatScreen(),
          overrides: [
            for (final override in harness.overrides)
              if (override.origin != attachmentPickerProvider) override,
            attachmentPickerProvider.overrideWithValue(picker),
            eduBookshelfRepoProvider.overrideWithValue(_MemoryBookshelfRepo()),
            studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
          ],
        ),
      );
      await pumpFrames(tester, 8);

      tester.widget<EduStudyDesk>(find.byType(EduStudyDesk)).onImportMaterial!();
      await pumpFrames(tester, 6);
      await tester.tap(find.text('拍照/选图'));
      await pumpFrames(tester, 6);

      expect(find.text('拍照'), findsOneWidget);
      expect(find.text('从相册选择'), findsOneWidget);

      await tester.tap(find.text('从相册选择'));
      await pumpFrames(tester, 6);

      expect(picker.takePhotoCalls, 0);
      expect(picker.pickImagesLimits, [1]);
      expect(find.text('chat_album.png'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('SessionsDrawer intake onPickPhoto does not fall back to gallery on camera cancel', (tester) async {
      await _setViewport(tester, const Size(390, 844));
      final picker = _RecordingPicker(
        cameraResult: null,
        galleryResults: [DraftAttachment.sniff('unexpected_gallery.png', _samplePhotoBytes)],
      );
      final container = ProviderContainer(
        overrides: [
          eduEditionProvider.overrideWithValue(true),
          eduBookshelfRepoProvider.overrideWithValue(_MemoryBookshelfRepo()),
          studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
          attachmentPickerProvider.overrideWithValue(picker),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            locale: const Locale('zh'),
            theme: buildLightTheme(),
            home: Scaffold(
              body: SizedBox(width: 320, child: EduBookshelfDrawerHost(onClose: () {})),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('edu-drawer-add-subject')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('拍照/选图'));
      await tester.pumpAndSettle();

      expect(find.text('拍照'), findsOneWidget);
      expect(find.text('从相册选择'), findsOneWidget);

      await tester.tap(find.text('拍照'));
      await tester.pumpAndSettle();

      expect(picker.takePhotoCalls, 1);
      expect(picker.pickImagesLimits, isEmpty);
      expect(find.text('unexpected_gallery.png'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('AttachmentPicker single-image OHOS compatibility', () {
    const photoChannel = MethodChannel('plugins.flutter.io/image_picker');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late Directory tempDir;
    late List<MethodCall> calls;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('dsh-edu-single-image-');
      calls = <MethodCall>[];
      final sampleFile = File('${tempDir.path}/question.png');
      await sampleFile.writeAsBytes(_samplePhotoBytes);
      messenger.setMockMethodCallHandler(photoChannel, (call) async {
        calls.add(call);
        if (call.method == 'pickImage') return sampleFile.path;
        fail('Expected single-image pickImage call, got ${call.method}');
      });
    });

    tearDown(() async {
      messenger.setMockMethodCallHandler(photoChannel, null);
      await tempDir.delete(recursive: true);
    });

    test('DeviceAttachmentPicker and OhosAttachmentPicker delegate limit: 1 to pickImage', () async {
      for (final picker in const <AttachmentPicker>[DeviceAttachmentPicker(), OhosAttachmentPicker()]) {
        calls.clear();
        final images = await picker.pickImages(limit: 1);
        expect(calls.map((c) => c.method), ['pickImage']);
        expect(images, hasLength(1));
        expect(images.single.name, 'question.png');
        expect(images.single.bytes, _samplePhotoBytes);
      }
    });
  });
}
