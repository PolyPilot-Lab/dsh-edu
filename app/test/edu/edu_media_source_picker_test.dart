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
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

final _samplePhotoBytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);

// Observe the public API before image_picker 1.2.4 can forward
// pickMultiImage(limit: 1) to pickImage, which the OHOS override cannot do.
class _RecordingImagePicker extends Fake implements ImagePicker {
  final sources = <ImageSource>[];
  final multiLimits = <int?>[];

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async {
    sources.add(source);
    return XFile.fromData(_samplePhotoBytes, name: 'question.png', path: 'question.png');
  }

  @override
  Future<List<XFile>> pickMultiImage({
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    int? limit,
    bool requestFullMetadata = true,
  }) async {
    multiLimits.add(limit);
    return [];
  }
}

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

    for (final (source, error, notice) in [
      ('拍照', PlatformException(code: 'camera_access_denied'), '相机权限'),
      ('拍照', PlatformException(code: 'camera_unavailable'), '当前无法打开相机'),
      ('拍照', MissingPluginException(), '不支持相机'),
      ('从相册选择', PlatformException(code: 'photo_access_denied'), '相册权限'),
      ('从相册选择', PlatformException(code: 'gallery_unavailable'), '当前无法打开相册'),
      ('从相册选择', MissingPluginException(), '暂不支持打开相册'),
    ]) {
      testWidgets('shows $notice inside intake and preserves the undo SnackBar', (tester) async {
        await _setViewport(tester, const Size(390, 844));
        final camera = source == '拍照';
        final picker = _RecordingPicker(cameraError: camera ? error : null, galleryError: camera ? null : error);
        await tester.pumpWidget(
          _wrapHost(
            builder: (context) => ElevatedButton(
              onPressed: () {
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('撤销删除'), duration: Duration(minutes: 1)));
                showEduMaterialIntakeSheet(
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
        await tester.tap(find.text('图片'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('拍照或选图'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(source));
        await tester.pumpAndSettle();

        expect(
          find.descendant(of: find.byType(EduMaterialIntakeSheet), matching: find.textContaining(notice)).hitTestable(),
          findsOneWidget,
        );
        expect(find.text('撤销删除'), findsOneWidget);
        expect(picker.takePhotoCalls, camera ? 1 : 0);
        expect(picker.pickImagesLimits, camera ? isEmpty : equals([1]));
        expect(tester.takeException(), isNull);
      });
    }

    for (final size in [const Size(844, 390), const Size(640, 320)]) {
      testWidgets('all choices stay reachable after rotation to $size with large text', (tester) async {
        await _setViewport(tester, size.flipped);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final picker = _RecordingPicker();
        await tester.pumpWidget(
          _wrapHost(
            builder: (context) => ElevatedButton(
              onPressed: () => pickEduIntakePhoto(context, picker, desktopOverride: false),
              child: const Text('选图'),
            ),
          ),
        );
        await tester.tap(find.text('选图'));
        await tester.pumpAndSettle();
        await tester.binding.setSurfaceSize(size);
        await tester.pumpAndSettle();

        expect(tester.widget<BottomSheet>(find.byType(BottomSheet)).showDragHandle, isFalse);
        for (final option in ['拍照', '从相册选择', '取消']) {
          final label = find.text(option);
          await tester.ensureVisible(label);
          await tester.pumpAndSettle();
          expect(label.hitTestable(), findsOneWidget);
        }
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(picker.takePhotoCalls, 0);
        expect(picker.pickImagesLimits, isEmpty);
        expect(tester.takeException(), isNull);
      });
    }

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

    testWidgets('a failed file replacement shows the reason and keeps the original file', (tester) async {
      await _setViewport(tester, const Size(390, 844));
      var picks = 0;
      EduIntakeResult? result;
      await tester.pumpWidget(
        _wrapHost(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              result = await showEduMaterialIntakeSheet(
                context,
                onPickFile: () async {
                  picks++;
                  if (picks == 1) return (name: 'practice.txt', bytes: Uint8List.fromList('1. 2 + 2 = ?'.codeUnits));
                  if (picks == 2) throw const EduIntakePickFailure('新文件超过大小限制');
                  return null;
                },
              );
            },
            child: const Text('打开导入'),
          ),
        ),
      );
      for (final label in ['打开导入', '选择文件', '更换']) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }
      expect(find.text('新文件超过大小限制').hitTestable(), findsOneWidget);
      expect(find.text('practice.txt'), findsOneWidget);
      await tester.tap(find.text('更换'));
      await tester.pumpAndSettle();
      expect(find.text('新文件超过大小限制'), findsNothing);
      await tester.tap(find.text('开始试做'));
      await tester.pumpAndSettle();
      expect(result?.sourceName, 'practice.txt');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a failed re-selection keeps the original photo ready for intake', (tester) async {
      await _setViewport(tester, const Size(390, 844));
      final picker = _RecordingPicker(
        galleryResults: [DraftAttachment.sniff('worksheet_p3.png', _samplePhotoBytes)],
        cameraError: PlatformException(code: 'camera_access_denied'),
      );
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
      await tester.tap(find.text('图片'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('拍照或选图'));
      await tester.pumpAndSettle();

      expect(find.text('拍照'), findsOneWidget);
      expect(find.text('从相册选择'), findsOneWidget);

      await tester.tap(find.text('从相册选择'));
      await tester.pumpAndSettle();

      expect(picker.pickImagesLimits, [1]);
      expect(picker.takePhotoCalls, 0);
      expect(find.text('worksheet_p3.png'), findsOneWidget);

      await tester.tap(find.text('重选'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('拍照'));
      await tester.pumpAndSettle();
      expect(find.textContaining('相机权限'), findsOneWidget);
      expect(find.text('worksheet_p3.png'), findsOneWidget);
      expect(picker.pickImagesLimits, [1]);
      expect(picker.takePhotoCalls, 1);

      await tester.tap(find.text('重选'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu_media_source_cancel')));
      await tester.pumpAndSettle();
      expect(find.textContaining('相机权限'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(picker.pickImagesLimits, [1]);
      expect(picker.takePhotoCalls, 1);

      picker.galleryResults[0] = DraftAttachment.sniff('empty.png', Uint8List(0));
      await tester.tap(find.text('重选'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('从相册选择'));
      await tester.pumpAndSettle();
      expect(find.textContaining('empty.png'), findsOneWidget);
      expect(find.text('worksheet_p3.png'), findsOneWidget);
      expect(picker.pickImagesLimits, [1, 1]);

      await tester.tap(find.text('开始试做'));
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
      await tester.tap(find.text('图片'));
      await pumpFrames(tester, 6);
      await tester.tap(find.text('拍照或选图'));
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

      await tester.tap(find.byKey(const ValueKey('edu-drawer-more-actions')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu-drawer-add-subject')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edu_intake_toggle_optional_upload')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('图片'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('拍照或选图'));
      await tester.pumpAndSettle();

      expect(find.text('拍照'), findsOneWidget);
      expect(find.text('从相册选择'), findsOneWidget);

      await tester.tap(find.text('拍照'));
      await tester.pumpAndSettle();

      expect(picker.takePhotoCalls, 1);
      expect(picker.pickImagesLimits, isEmpty);
      expect(find.text('unexpected_gallery.png'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.textContaining('未能读取'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('AttachmentPicker single-image OHOS compatibility', () {
    for (final ohos in [false, true]) {
      test('limit 1 calls pickImage directly, larger limits keep multi-selection (OHOS $ohos)', () async {
        final api = _RecordingImagePicker();
        final picker = ohos ? OhosAttachmentPicker(imagePicker: api) : DeviceAttachmentPicker(imagePicker: api);
        final images = await picker.pickImages(limit: 1);
        expect(api.sources, [ImageSource.gallery]);
        expect(api.multiLimits, isEmpty);
        expect(images.single.name, 'question.png');
        expect(images.single.bytes, _samplePhotoBytes);

        await picker.pickImages(limit: 3);
        expect(api.sources, [ImageSource.gallery]);
        expect(api.multiLimits, [3]);
      });
    }
  });
}
