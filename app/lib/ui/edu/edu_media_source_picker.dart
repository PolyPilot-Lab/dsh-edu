import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../desktop/platform.dart';
import '../../state/attachments.dart' show AttachmentPicker, attachmentProblem;
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_material_intake_sheet.dart' show EduIntakePickFailure;
import 'edu_studio_tokens.dart';

enum _EduMediaSource { camera, gallery }

/// Picks a single study photo for EDU material intake across mobile and desktop.
///
/// On desktop (`isDesktop`), skips the unavailable camera option and opens the
/// image picker directly (`limit: 1`). On mobile, presents an explicit
/// 「拍照」 / 「从相册选择」 choice. Cancellation returns `null`. Platform errors
/// throw [EduIntakePickFailure] for the intake panel to display. Neither
/// cancellation nor failure opens another source.
Future<({String name, Uint8List bytes})?> pickEduIntakePhoto(
  BuildContext context,
  AttachmentPicker picker, {
  bool? desktopOverride,
}) async {
  final desktop = desktopOverride ?? isDesktop;
  final _EduMediaSource? source;
  if (desktop) {
    source = _EduMediaSource.gallery;
  } else {
    if (!context.mounted) return null;
    source = await _showEduMediaSourceSheet(context);
  }
  if (source == null) return null;

  try {
    final picked = switch (source) {
      _EduMediaSource.camera => await picker.takePhoto(),
      _EduMediaSource.gallery => (await picker.pickImages(limit: 1)).firstOrNull,
    };
    if (picked == null) return null;
    final problem = attachmentProblem(picked);
    if (problem != null) throw EduIntakePickFailure(problem);
    return (name: picked.name, bytes: picked.bytes);
  } on PlatformException catch (error) {
    throw EduIntakePickFailure(_mediaErrorNotice(source, error.code));
  } on MissingPluginException {
    throw EduIntakePickFailure(_mediaUnavailableNotice(source));
  }
}

String _mediaErrorNotice(_EduMediaSource source, String code) {
  final lower = code.toLowerCase();
  final denied = lower.contains('denied') || lower.contains('permission');
  return switch (source) {
    _EduMediaSource.camera => denied ? '未获得相机权限，请开启权限或改用「从相册选择」。' : '当前无法打开相机，请改用「从相册选择」。',
    _EduMediaSource.gallery => denied ? '未获得相册权限，请开启权限后重试。' : '当前无法打开相册，请稍后重试。',
  };
}

String _mediaUnavailableNotice(_EduMediaSource source) => switch (source) {
  _EduMediaSource.camera => '当前设备不支持相机，请改用「从相册选择」。',
  _EduMediaSource.gallery => '当前环境暂不支持打开相册。',
};

Future<_EduMediaSource?> _showEduMediaSourceSheet(BuildContext context) {
  final reduced = AppMotion.reduced(context);
  return showModalBottomSheet<_EduMediaSource>(
    context: context,
    isScrollControlled: true,
    showDragHandle: false,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    elevation: 0,
    sheetAnimationStyle: reduced
        ? AnimationStyle.noAnimation
        : const AnimationStyle(
            duration: AppMotion.sheetIn,
            reverseDuration: AppMotion.sheetOut,
            curve: AppMotion.sheetRise,
            reverseCurve: AppMotion.sheetFall,
          ),
    builder: (sheetContext) => const _EduMediaSourceSheet(),
  );
}

class _EduMediaSourceSheet extends StatelessWidget {
  const _EduMediaSourceSheet();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = EduStudioPalette.of(context);

    return Material(
      color: palette.canvas,
      shape: SquircleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(AppShape.xl)),
        side: BorderSide(color: palette.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(AppSpace.lg, 10, AppSpace.lg, AppSpace.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: palette.inkTertiary.withValues(alpha: 0.32),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: AppSpace.md),
              Text(
                '选择题目图片来源',
                style: theme.textTheme.titleSmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: AppSpace.md),
              _MediaSourceOption(
                key: const ValueKey('edu_media_source_camera'),
                icon: AppIcons.camera,
                title: '拍照',
                subtitle: '直接拍下纸质原题、习题册或板书',
                palette: palette,
                onTap: () => Navigator.of(context).pop(_EduMediaSource.camera),
              ),
              const SizedBox(height: AppSpace.sm),
              _MediaSourceOption(
                key: const ValueKey('edu_media_source_gallery'),
                icon: AppIcons.gallery,
                title: '从相册选择',
                subtitle: '选取手机里已保存的试卷或题目截图',
                palette: palette,
                onTap: () => Navigator.of(context).pop(_EduMediaSource.gallery),
              ),
              const SizedBox(height: AppSpace.sm),
              TextButton(
                key: const ValueKey('edu_media_source_cancel'),
                onPressed: () => Navigator.of(context).pop(),
                style: TextButton.styleFrom(
                  foregroundColor: palette.inkSecondary,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: const SquircleBorder(borderRadius: AppShape.radiusMd),
                ),
                child: const Text('取消'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MediaSourceOption extends StatelessWidget {
  const _MediaSourceOption({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.palette,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final EduStudioPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: palette.card,
      shape: AppShape.outlined(palette.hairline, radius: AppShape.md),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: 13),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: ShapeDecoration(
                  color: palette.accentContainer,
                  shape: const SquircleBorder(borderRadius: AppShape.radiusSm),
                ),
                child: Icon(icon, size: 20, color: palette.accent),
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleSmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: palette.inkSecondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              Icon(AppIcons.disclosure, size: 16, color: palette.inkTertiary),
            ],
          ),
        ),
      ),
    );
  }
}
