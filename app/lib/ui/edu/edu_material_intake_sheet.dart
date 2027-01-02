// 一拍/一拖进卷弹窗 (Original Material at Your Desk — Zero-Friction Material Intake)
//
// Calm academic studio overlay supporting PDF/PPTX/DOCX/TXT picking, photo/camera
// capture, or instant text paste, paired with subject selection, live masked-answer
// question preview, and direct launch into masked practice, whiteboard lecture,
// or quick original-page reference.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../edu/edu_bookshelf_model.dart' show EduMaterialRecord;
import '../../edu/edu_exam_splitter.dart' show containsAnswerTable, isStandaloneAnswerLine;
import '../../edu/edu_mastery_tier.dart';
import '../../edu/edu_material_parser.dart';
import '../../edu/edu_workspace_bridge.dart';
import '../../state/attachments.dart' show AttachmentPicker, DraftAttachment, inlineImageType;
import '../../state/compose_inbox.dart' show ComposeOrigin, ComposeRequest;
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'edu_image_crop_sheet.dart';
import 'edu_mastery_tier_selector.dart';
import 'edu_pdf_page_picker.dart';

// The bookshelf drawer and the desk can both be live while the shelf is loading.
final eduMaterialIntakeGuardProvider = Provider((ref) => EduMaterialIntakeGuard());

final class EduMaterialIntakeGuard {
  bool _busy = false;
  int _epoch = 0;

  bool get busy => _busy;

  // A pending file read cannot reopen intake after a newer dialog has closed.
  bool Function() captureIdle() {
    final epoch = _epoch;
    return () => !_busy && epoch == _epoch;
  }

  Future<void> run(Future<void> Function() open) async {
    if (_busy) return;
    _busy = true;
    _epoch++;
    try {
      await open();
    } finally {
      _busy = false;
    }
  }
}

/// Concrete managed skills invoked via space-delimited `/<skill> ` badges on
/// material intake so both the composer badge and DSH Host's `dsh-tool-skill`
/// loader reflect the exact study workflow chosen by the learner.
const String kEduPracticeSkillName = 'edu-practice';
const String kEduBoardSkillName = 'edu-board';
const String kEduSourceSkillName = 'edu-source';

/// Resolves the concrete managed skill name for a material-intake launch [mode].
String eduIntakeSkillForMode(EduIntakeMode mode) => switch (mode) {
  EduIntakeMode.practiceMasked => kEduPracticeSkillName,
  EduIntakeMode.whiteboardLecture => kEduBoardSkillName,
  EduIntakeMode.quickReference => kEduSourceSkillName,
  EduIntakeMode.createSubjectOnly => kEduPracticeSkillName,
};

/// Only masked practice and whiteboard lecture accept a single-lesson mastery
/// tier preference; quick reference and create-subject-only never inject it.
bool eduIntakeModeSupportsMasteryTier(EduIntakeMode mode) =>
    mode == EduIntakeMode.practiceMasked || mode == EduIntakeMode.whiteboardLecture;

/// Parsed practice files must cross the same masking boundary as pasted text.
/// The bookshelf keeps the original pages. Images and files without extracted
/// text still need the Host's recognition path.
({String name, Uint8List bytes})? buildEduIntakeUploadPayload({
  required EduIntakeResult result,
  required EduAnalyzedIntake analyzed,
  String? subject,
  EduMaterialRecord? savedMaterial,
}) {
  final rawBytes = result.imageBytes;
  final fromFile = rawBytes != null && rawBytes.isNotEmpty;
  if (fromFile &&
      (result.mode != EduIntakeMode.practiceMasked || !analyzed.hasText || inlineImageType(rawBytes) != null)) {
    final rawName = (result.imageName ?? result.sourceName).trim();
    return (name: rawName.isEmpty ? '学习资料.bin' : rawName, bytes: rawBytes);
  }
  if (!fromFile && result.rawText.trim().isEmpty) return null;
  final maskedContent = EduMaterialIntakePipeline.buildIntakePrompt(
    subject: subject ?? result.subject,
    savedMaterial: savedMaterial,
    analyzed: analyzed,
    modeName: result.mode.name,
  );
  final safeSubject = result.subject.replaceAll(RegExp(r'[/\\:*?"<>|\r\n]+'), '_').trim();
  final safeSource = result.sourceName.replaceAll(RegExp(r'[/\\:*?"<>|\r\n]+'), '_').trim();
  final prefix = safeSubject.isEmpty ? '学习资料' : safeSubject;
  final suffix = safeSource.isEmpty ? '粘贴题目' : safeSource;
  final base = fromFile ? (safeSource.isEmpty ? prefix : safeSource) : '$prefix-$suffix';
  final fileName = base.toLowerCase().endsWith('.txt') ? base : '$base.txt';
  return (name: fileName, bytes: Uint8List.fromList(utf8.encode(maskedContent)));
}

ComposeRequest? buildEduIntakeRequest(
  EduIntakeResult result,
  EduAnalyzedIntake analyzed, {
  required ComposeOrigin origin,
  required String subject,
  required EduMaterialRecord? savedMaterial,
}) {
  final upload = buildEduIntakeUploadPayload(
    result: result,
    analyzed: analyzed,
    subject: subject,
    savedMaterial: savedMaterial,
  );
  if (upload == null) return null;
  final effectiveTier = eduIntakeModeSupportsMasteryTier(result.mode) ? result.masteryTier : null;
  return ComposeRequest(
    origin: origin,
    skill: eduIntakeSkillForMode(result.mode),
    attachments: [DraftAttachment.sniff(upload.name, upload.bytes)],
    note: eduIntakeLoadedToast(result),
    masteryTier: effectiveTier,
  );
}

/// A picker refusal has a user-facing reason, unlike a cancelled dialog.
Future<({String name, Uint8List bytes})?> pickEduIntakeFile(AttachmentPicker picker, {int heldBytes = 0}) async {
  final picked = await picker.pickFiles(limit: 1, heldBytes: heldBytes);
  if (picked.attachments.firstOrNull case final file?) return (name: file.name, bytes: file.bytes);
  if (picked.problem case final reason?) throw EduIntakePickFailure(reason);
  return null;
}

class EduIntakePickFailure implements Exception {
  const EduIntakePickFailure(this.reason);
  final String reason;
}

/// Concise confirmation toast shown after staging material with a study skill.
String eduIntakeLoadedToast(EduIntakeResult result) {
  final source = result.sourceName.trim().isEmpty ? '学习资料' : result.sourceName.trim();
  final modeLabel = switch (result.mode) {
    EduIntakeMode.practiceMasked => '遮答案试做',
    EduIntakeMode.whiteboardLecture => '白板精讲',
    EduIntakeMode.quickReference => '原页速查',
    EduIntakeMode.createSubjectOnly => '已建科目',
  };
  final tier = eduIntakeModeSupportsMasteryTier(result.mode) ? result.masteryTier : null;
  final tierSuffix = tier == null ? '' : ' · ${tier.label}';
  return '已载入《$source》至「${result.subject}」· $modeLabel$tierSuffix，可直接发送或补充提问';
}

/// Entry intent controlling the emphasis of [EduMaterialIntakeSheet] while
/// keeping a single unified Academic Studio UI for both material import and
/// subject creation.
enum EduIntakeIntent {
  /// Importing an exam paper, slide deck, photo, or pasted question.
  importMaterial,

  /// Creating a new subject (optionally uploading its first material in one step).
  createSubject,
}

/// How the learner wants to enter the newly imported study material.
enum EduIntakeMode {
  practiceMasked,
  whiteboardLecture,
  quickReference,
  createSubjectOnly,
}

/// Completed payload returned by [showEduMaterialIntakeSheet].
@immutable
final class EduIntakeResult {
  const EduIntakeResult({
    required this.subject,
    required this.sourceName,
    required this.rawText,
    this.imageBytes,
    this.imageName,
    required this.mode,
    this.masteryTier,
  });

  final String subject;
  final String sourceName;
  final String rawText;
  final Uint8List? imageBytes;
  final String? imageName;
  final EduIntakeMode mode;
  final EduMasteryTier? masteryTier;

  /// True when the learner attached a file, photo, or pasted text alongside the subject.
  bool get hasMaterial => rawText.trim().isNotEmpty || (imageBytes != null && imageBytes!.isNotEmpty);

  EduIntakeResult copyWith({
    String? subject,
    String? sourceName,
    String? rawText,
    Uint8List? imageBytes,
    String? imageName,
    EduIntakeMode? mode,
    EduMasteryTier? masteryTier,
    bool clearMasteryTier = false,
  }) => EduIntakeResult(
    subject: subject ?? this.subject,
    sourceName: sourceName ?? this.sourceName,
    rawText: rawText ?? this.rawText,
    imageBytes: imageBytes ?? this.imageBytes,
    imageName: imageName ?? this.imageName,
    mode: mode ?? this.mode,
    masteryTier: clearMasteryTier ? null : (masteryTier ?? this.masteryTier),
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduIntakeResult &&
          subject == other.subject &&
          sourceName == other.sourceName &&
          rawText == other.rawText &&
          listEquals(imageBytes, other.imageBytes) &&
          imageName == other.imageName &&
          mode == other.mode &&
          masteryTier == other.masteryTier;

  @override
  int get hashCode => Object.hash(
    subject,
    sourceName,
    rawText,
    imageBytes == null ? null : Object.hashAll(imageBytes!),
    imageName,
    mode,
    masteryTier,
  );

  @override
  String toString() =>
      'EduIntakeResult(subject: $subject, sourceName: $sourceName, mode: $mode, masteryTier: $masteryTier, rawTextLength: ${rawText.length}, imageName: $imageName)';
}

/// Lightweight preview metadata displayed before launching into practice or board.
@immutable
final class EduIntakePreview {
  const EduIntakePreview({
    required this.pageCount,
    required this.questionCount,
    this.inspectedPageCount,
    this.extractedTextPageCount,
    this.firstQuestionStem,
    this.warning,
  });

  factory EduIntakePreview.fromAnalyzed(EduAnalyzedIntake analyzed) => EduIntakePreview(
    pageCount: analyzed.pageCount > 0 ? analyzed.pageCount : 1,
    questionCount: analyzed.questionCount,
    inspectedPageCount: analyzed.extracted.sourcePageCount != null ? analyzed.inspectedPageCount : null,
    extractedTextPageCount: analyzed.extracted.sourcePageCount != null ? analyzed.extractedTextPageCount : null,
    firstQuestionStem: analyzed.firstQuestionStem,
    warning: analyzed.warning,
  );

  final int pageCount;
  final int questionCount;

  /// Number of source pages actually inspected when a large document hits the
  /// offline per-file page cap.
  final int? inspectedPageCount;

  /// Number of inspected source pages that yielded extractable text, when
  /// distinct from [pageCount] (e.g. mixed or scanned PDFs).
  final int? extractedTextPageCount;
  final String? firstQuestionStem;
  final String? warning;

  int get resolvedInspectedPageCount => (inspectedPageCount ?? pageCount).clamp(0, math.max(0, pageCount));

  int get resolvedExtractedTextPageCount =>
      (extractedTextPageCount ?? resolvedInspectedPageCount).clamp(0, resolvedInspectedPageCount);

  int get missingTextPageCount => math.max(0, resolvedInspectedPageCount - resolvedExtractedTextPageCount);

  bool get hasMissingTextPages => extractedTextPageCount != null && missingTextPageCount > 0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduIntakePreview &&
          pageCount == other.pageCount &&
          questionCount == other.questionCount &&
          inspectedPageCount == other.inspectedPageCount &&
          extractedTextPageCount == other.extractedTextPageCount &&
          firstQuestionStem == other.firstQuestionStem &&
          warning == other.warning;

  @override
  int get hashCode =>
      Object.hash(pageCount, questionCount, inspectedPageCount, extractedTextPageCount, firstQuestionStem, warning);

  @override
  String toString() =>
      'EduIntakePreview(pageCount: $pageCount, inspectedPageCount: $inspectedPageCount, '
      'extractedTextPageCount: $extractedTextPageCount, '
      'questionCount: $questionCount, firstQuestionStem: $firstQuestionStem, warning: $warning)';
}

/// Shared preview builder for both `ChatScreen` and `EduBookshelfDrawerHost` so
/// cropped/picked images (including PNG/JPG outputs from PDF page picking)
/// bypass document text parsing instead of reporting unsupported formats.
EduIntakePreview previewEduIntakeMaterial(String name, Uint8List? bytes, String? text) {
  final isImage = bytes != null && bytes.isNotEmpty && inlineImageType(bytes) != null;
  if (isImage && (text == null || text.trim().isEmpty)) {
    return EduIntakePreview(
      pageCount: 1,
      questionCount: 1,
      firstQuestionStem: '已载入题目图片「$name」，进入后自动识题并遮挡参考答案。',
    );
  }
  final analyzed = EduMaterialIntakePipeline.analyze(
    fileName: name,
    bytes: bytes,
    rawText: text,
  );
  return EduIntakePreview.fromAnalyzed(analyzed);
}

/// Callback signature for selecting and optionally cropping a single page from
/// a picked PDF into a standalone question image.
typedef EduIntakePdfPagePicker = Future<({String name, Uint8List bytes})?> Function(
  BuildContext context, {
  required String fileName,
  required Uint8List pdfBytes,
});

/// Opens the zero-friction material intake studio sheet and returns an
/// [EduIntakeResult] when the learner launches, or `null` if dismissed.
Future<EduIntakeResult?> showEduMaterialIntakeSheet(
  BuildContext context, {
  EduIntakeIntent intent = EduIntakeIntent.importMaterial,
  String? initialSubject,
  List<String> existingSubjects = const [],
  ({String name, Uint8List bytes})? initialFile,
  Future<EduIntakePreview> Function(String name, Uint8List? bytes, String? text)? onAnalyzePreview,
  Future<({String name, Uint8List bytes})?> Function()? onPickFile,
  Future<({String name, Uint8List bytes})?> Function()? onPickPhoto,
  EduIntakePdfPagePicker? onPickPdfPage,
}) {
  final size = MediaQuery.sizeOf(context);
  final reduced = AppMotion.reduced(context);

  if (size.width >= 760) {
    final dialogWidth = math.min(640.0, size.width - 48);
    final maxDialogHeight = math.min(760.0, size.height - 48);
    final barrierLabel = MaterialLocalizations.of(context).modalBarrierDismissLabel;
    return showGeneralDialog<EduIntakeResult>(
      context: context,
      barrierDismissible: true,
      barrierLabel: barrierLabel,
      barrierColor: Colors.black.withValues(alpha: 0.34),
      transitionDuration: reduced ? Duration.zero : AppMotion.standard,
      pageBuilder: (dialogContext, _, _) => Center(
        child: Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(dialogContext).bottom),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: dialogWidth, maxHeight: maxDialogHeight),
            child: EduMaterialIntakeSheet(
              isDialog: true,
              intent: intent,
              initialSubject: initialSubject,
              existingSubjects: existingSubjects,
              initialFile: initialFile,
              onAnalyzePreview: onAnalyzePreview,
              onPickFile: onPickFile,
              onPickPhoto: onPickPhoto,
              onPickPdfPage: onPickPdfPage,
            ),
          ),
        ),
      ),
      transitionBuilder: (dialogContext, animation, _, child) {
        if (reduced) return child;
        final curved = CurvedAnimation(parent: animation, curve: AppMotion.enter, reverseCurve: AppMotion.exit);
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved), child: child),
        );
      },
    );
  }

  return showModalBottomSheet<EduIntakeResult>(
    context: context,
    isScrollControlled: true,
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
    builder: (sheetContext) {
      final insetBottom = MediaQuery.viewInsetsOf(sheetContext).bottom;
      final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.92;
      return Padding(
        padding: EdgeInsets.only(bottom: insetBottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: EduMaterialIntakeSheet(
            isDialog: false,
            intent: intent,
            initialSubject: initialSubject,
            existingSubjects: existingSubjects,
            initialFile: initialFile,
            onAnalyzePreview: onAnalyzePreview,
            onPickFile: onPickFile,
            onPickPhoto: onPickPhoto,
            onPickPdfPage: onPickPdfPage,
          ),
        ),
      );
    },
  );
}

enum _IntakeTab { file, photo, paste }

/// Calm academic studio intake sheet content.
class EduMaterialIntakeSheet extends StatefulWidget {
  const EduMaterialIntakeSheet({
    super.key,
    this.isDialog = false,
    this.intent = EduIntakeIntent.importMaterial,
    this.initialSubject,
    this.existingSubjects = const [],
    this.initialFile,
    this.onAnalyzePreview,
    this.onPickFile,
    this.onPickPhoto,
    this.onPickPdfPage,
  });

  final bool isDialog;
  final EduIntakeIntent intent;
  final String? initialSubject;
  final List<String> existingSubjects;
  final ({String name, Uint8List bytes})? initialFile;
  final Future<EduIntakePreview> Function(String name, Uint8List? bytes, String? text)? onAnalyzePreview;
  final Future<({String name, Uint8List bytes})?> Function()? onPickFile;
  final Future<({String name, Uint8List bytes})?> Function()? onPickPhoto;
  final EduIntakePdfPagePicker? onPickPdfPage;

  @visibleForTesting
  static EduIntakePreview localFallbackPreviewForText(String text, {String name = '粘贴题目'}) =>
      _EduMaterialIntakeSheetState._localFallbackPreview(
        name: name,
        bytes: null,
        text: text,
        tab: _IntakeTab.paste,
      );

  @override
  State<EduMaterialIntakeSheet> createState() => _EduMaterialIntakeSheetState();
}

class _EduMaterialIntakeSheetState extends State<EduMaterialIntakeSheet> {
  static const _starterSubjects = <String>['高数', '概率论', '商法', '线性代数'];
  static const _createSubjectSuggestions = <String>['高等数学', '线性代数', '概率论', '大学物理', '数据结构', '商法'];

  late final List<String> _existingSubjects;
  late final List<String> _subjects;
  late String _selectedSubject;
  bool _addingSubject = false;
  final TextEditingController _customSubjectController = TextEditingController();
  final FocusNode _customSubjectFocus = FocusNode();

  _IntakeTab _activeTab = _IntakeTab.file;
  EduMasteryTier? _selectedMasteryTier;

  // Picked file state
  String? _fileName;
  Uint8List? _fileBytes;
  String? _decodedFileText;

  // Picked photo state
  String? _photoName;
  Uint8List? _photoBytes;

  // Pasted text state
  final TextEditingController _pasteController = TextEditingController();

  // Analysis / preview state
  int _analyzeSeq = 0;
  bool _analyzing = false;
  bool _picking = false;
  EduIntakePreview? _preview;
  String? _pickerNotice;

  bool get _isCreateSubject => widget.intent == EduIntakeIntent.createSubject;

  @override
  void initState() {
    super.initState();
    final cleaned = <String>[];
    for (final raw in widget.existingSubjects) {
      final s = raw.trim();
      if (s.isNotEmpty && !cleaned.contains(s)) cleaned.add(s);
    }
    _existingSubjects = List<String>.unmodifiable(cleaned);
    _subjects = cleaned.isNotEmpty ? List<String>.of(cleaned) : List<String>.of(_starterSubjects);
    final initial = widget.initialSubject?.trim();
    if (_isCreateSubject) {
      _selectedSubject = _subjects.first;
      _addingSubject = true;
      if (initial != null && initial.isNotEmpty) {
        _customSubjectController.text = initial;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _customSubjectFocus.requestFocus();
      });
    } else {
      if (initial != null && initial.isNotEmpty) {
        if (!_subjects.contains(initial)) _subjects.insert(0, initial);
        _selectedSubject = initial;
      } else {
        _selectedSubject = _subjects.first;
      }
    }
    final preloaded = widget.initialFile;
    if (preloaded != null && preloaded.bytes.isNotEmpty) {
      final name = preloaded.name.trim().isEmpty ? '学习资料' : preloaded.name.trim();
      if (inlineImageType(preloaded.bytes) != null) {
        _activeTab = _IntakeTab.photo;
        _photoName = name;
        _photoBytes = preloaded.bytes;
      } else {
        _activeTab = _IntakeTab.file;
        _fileName = name;
        _fileBytes = preloaded.bytes;
        _decodedFileText = _tryDecodeTextFile(name, preloaded.bytes);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_analyzeCurrentInput());
      });
    }
  }

  @override
  void dispose() {
    _customSubjectController.dispose();
    _customSubjectFocus.dispose();
    _pasteController.dispose();
    super.dispose();
  }

  bool get _hasActiveInput => switch (_activeTab) {
    _IntakeTab.file => _fileBytes != null && _fileName != null,
    _IntakeTab.photo => _photoBytes != null && _photoName != null,
    _IntakeTab.paste => _pasteController.text.trim().isNotEmpty,
  };

  bool get _hasValidSubject =>
      _isCreateSubject ? _customSubjectController.text.trim().isNotEmpty : _resolvedSubject.isNotEmpty;

  bool get _typedMatchesExistingSubject {
    if (!_isCreateSubject) return false;
    final typed = _customSubjectController.text.trim().toLowerCase();
    if (typed.isEmpty) return false;
    return _existingSubjects.any((s) => s.toLowerCase() == typed);
  }

  String get _resolvedSubject {
    if (_isCreateSubject || _addingSubject) {
      final typed = _customSubjectController.text.trim();
      if (typed.isNotEmpty) return typed;
    }
    return _selectedSubject.trim().isEmpty ? '通用学习' : _selectedSubject.trim();
  }

  void _clearFile() {
    setState(() {
      _fileName = null;
      _fileBytes = null;
      _decodedFileText = null;
      _pickerNotice = null;
    });
    _analyzeCurrentInput();
  }

  void _clearPhoto() {
    setState(() {
      _photoName = null;
      _photoBytes = null;
      _pickerNotice = null;
    });
    _analyzeCurrentInput();
  }

  void _launchCreateSubjectOnly() {
    if (!_hasValidSubject || _picking) return;
    final subject = _customSubjectController.text.trim();
    Navigator.of(context).pop(
      EduIntakeResult(
        subject: subject,
        sourceName: '',
        rawText: '',
        mode: EduIntakeMode.createSubjectOnly,
      ),
    );
  }

  void _commitCustomSubject() {
    final typed = _customSubjectController.text.trim();
    if (typed.isEmpty) {
      setState(() => _addingSubject = false);
      return;
    }
    setState(() {
      if (!_subjects.contains(typed)) {
        _subjects.add(typed);
      }
      _selectedSubject = typed;
      _addingSubject = false;
      _customSubjectController.clear();
    });
  }

  Future<void> _selectTab(_IntakeTab tab) async {
    final changed = _activeTab != tab;
    setState(() {
      _activeTab = tab;
      _pickerNotice = null;
    });

    if (tab == _IntakeTab.file && _fileBytes == null && widget.onPickFile != null) {
      await _triggerPickFile();
      return;
    }
    if (tab == _IntakeTab.photo && _photoBytes == null && widget.onPickPhoto != null) {
      await _triggerPickPhoto();
      return;
    }
    if (changed) {
      await _analyzeCurrentInput();
    }
  }

  Future<void> _triggerPickFile() async {
    final picker = widget.onPickFile;
    if (picker == null) {
      setState(() => _pickerNotice = '当前暂未接入文件选择器，可切换到「粘贴题目」直接开始。');
      return;
    }
    if (_picking) return;
    setState(() {
      _picking = true;
      _pickerNotice = null;
    });
    try {
      final picked = await picker();
      if (!mounted) return;
      if (picked != null) {
        final decoded = _tryDecodeTextFile(picked.name, picked.bytes);
        setState(() {
          _activeTab = _IntakeTab.file;
          _fileName = picked.name;
          _fileBytes = picked.bytes;
          _decodedFileText = decoded;
          _picking = false;
        });
        await _analyzeCurrentInput();
      } else {
        setState(() => _picking = false);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _picking = false;
        _pickerNotice = error is EduIntakePickFailure ? error.reason : '未能读取所选文件，请重试或改用「粘贴题目」。';
      });
    }
  }

  Future<void> _triggerPickPhoto() async {
    final picker = widget.onPickPhoto;
    if (picker == null) {
      setState(() => _pickerNotice = '当前暂未接入拍照或相册，可切换到「粘贴题目」直接开始。');
      return;
    }
    if (_picking) return;
    setState(() {
      _picking = true;
      _pickerNotice = null;
    });
    try {
      final picked = await picker();
      if (!mounted) return;
      if (picked != null) {
        setState(() {
          _activeTab = _IntakeTab.photo;
          _photoName = picked.name;
          _photoBytes = picked.bytes;
          _picking = false;
        });
        await _analyzeCurrentInput();
      } else {
        setState(() => _picking = false);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _picking = false;
        _pickerNotice = error is EduIntakePickFailure ? error.reason : '未能读取所选图片，请重试或改用「粘贴题目」。';
      });
    }
  }

  bool get _isCurrentFilePdf {
    final name = _fileName?.trim().toLowerCase() ?? '';
    final bytes = _fileBytes;
    if (bytes == null || bytes.isEmpty) return false;
    if (name.endsWith('.pdf')) return true;
    return bytes.length >= 5 &&
        bytes[0] == 0x25 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x44 &&
        bytes[3] == 0x46 &&
        bytes[4] == 0x2D;
  }

  bool get _shouldHighlightPdfPagePicker {
    if (!_isCurrentFilePdf) return false;
    final preview = _preview;
    if (preview == null) return false;
    if (preview.hasMissingTextPages || preview.questionCount == 0) return true;
    final warning = preview.warning ?? '';
    return warning.contains('未提取到文字') || warning.contains('扫描') || warning.contains('缺少文字层');
  }

  Future<void> _triggerPickPdfPage() async {
    final name = _fileName;
    final bytes = _fileBytes;
    if (name == null || bytes == null || !_isCurrentFilePdf || _picking) return;
    setState(() {
      _picking = true;
      _pickerNotice = null;
    });
    try {
      final launcher = widget.onPickPdfPage ?? showEduPdfPagePicker;
      final pickedImage = await launcher(context, fileName: name, pdfBytes: bytes);
      if (!mounted) return;
      if (pickedImage != null) {
        setState(() {
          _activeTab = _IntakeTab.photo;
          _photoName = pickedImage.name;
          _photoBytes = pickedImage.bytes;
          _picking = false;
        });
        await _analyzeCurrentInput();
      } else {
        setState(() => _picking = false);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _picking = false;
        _pickerNotice = '未能按页截取 PDF，请截单题图后切换到「拍照/选图」导入。';
      });
    }
  }

  Future<void> _triggerCropPhoto() async {
    final name = _photoName;
    final bytes = _photoBytes;
    if (name == null || bytes == null || _picking) return;
    setState(() {
      _picking = true;
      _pickerNotice = null;
    });
    try {
      final cropped = await showEduImageCropSheet(context, name: name, bytes: bytes);
      if (!mounted) return;
      if (cropped != null) {
        setState(() {
          _photoName = cropped.name;
          _photoBytes = cropped.bytes;
          _picking = false;
        });
        await _analyzeCurrentInput();
      } else {
        setState(() => _picking = false);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _picking = false);
    }
  }

  Future<void> _analyzeCurrentInput() async {
    final seq = ++_analyzeSeq;
    if (!_hasActiveInput) {
      if (mounted) {
        setState(() {
          _analyzing = false;
          _preview = null;
        });
      }
      return;
    }

    final (String name, Uint8List? bytes, String? text) = switch (_activeTab) {
      _IntakeTab.file => (_fileName!, _fileBytes, _decodedFileText),
      _IntakeTab.photo => (_photoName!, _photoBytes, null),
      _IntakeTab.paste => ('粘贴题目', null, _pasteController.text.trim()),
    };

    final analyzer = widget.onAnalyzePreview;
    if (analyzer == null) {
      final fallback = _localFallbackPreview(name: name, bytes: bytes, text: text, tab: _activeTab);
      if (mounted && seq == _analyzeSeq) {
        setState(() {
          _analyzing = false;
          _preview = fallback;
        });
      }
      return;
    }

    setState(() => _analyzing = true);
    try {
      final result = await analyzer(name, bytes, text);
      if (!mounted || seq != _analyzeSeq) return;
      setState(() {
        _analyzing = false;
        _preview = result;
      });
    } catch (_) {
      if (!mounted || seq != _analyzeSeq) return;
      setState(() {
        _analyzing = false;
        _preview = const EduIntakePreview(
          pageCount: 1,
          questionCount: 1,
          warning: '未能自动拆分题干，仍可直接进入学习并保持答案遮挡。',
        );
      });
    }
  }

  void _launch(EduIntakeMode mode) {
    if (!_hasActiveInput || (_isCreateSubject && !_hasValidSubject)) return;
    final subject = _resolvedSubject;
    final tier = !_isCreateSubject && eduIntakeModeSupportsMasteryTier(mode) ? _selectedMasteryTier : null;
    final EduIntakeResult result = switch (_activeTab) {
      _IntakeTab.file => EduIntakeResult(
        subject: subject,
        sourceName: _fileName!,
        rawText: _decodedFileText ?? '',
        imageBytes: _fileBytes,
        imageName: _fileName,
        mode: mode,
        masteryTier: tier,
      ),
      _IntakeTab.photo => EduIntakeResult(
        subject: subject,
        sourceName: _photoName!,
        rawText: '',
        imageBytes: _photoBytes,
        imageName: _photoName,
        mode: mode,
        masteryTier: tier,
      ),
      _IntakeTab.paste => EduIntakeResult(
        subject: subject,
        sourceName: '粘贴题目',
        rawText: _pasteController.text.trim(),
        imageBytes: null,
        imageName: null,
        mode: mode,
        masteryTier: tier,
      ),
    };
    Navigator.of(context).pop(result);
  }

  static String? _tryDecodeTextFile(String name, Uint8List bytes) {
    final lower = name.toLowerCase();
    if (!lower.endsWith('.txt') && !lower.endsWith('.md') && !lower.endsWith('.csv')) {
      return null;
    }
    try {
      return utf8.decode(bytes);
    } catch (_) {
      return null;
    }
  }

  static bool _hasValidImageHeader(Uint8List bytes) {
    if (bytes.length < 4) return false;
    // PNG: 89 50 4E 47
    if (bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) return true;
    // JPEG: FF D8 FF
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) return true;
    // GIF: 47 49 46 38
    if (bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x38) return true;
    // WEBP: RIFF....WEBP
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return true;
    }
    return false;
  }

  static final RegExp _questionLinePattern = RegExp(
    r'^\s*(?:第\s*[0-9一二三四五六七八九十]+\s*题|[0-9]{1,3}[\.、\)）]|[（\(][0-9]{1,3}[）\)]|Q\s*[0-9]{1,3}[\.:\s])',
    caseSensitive: false,
  );

  static final RegExp _sectionHeadingPattern = RegExp(
    r'^\s*(?:'
    r'#{1,6}\s+\S'
    r'|第[零一二三四五六七八九十百\d]+[章节单元篇部分]\b'
    r'|(?:chapter|unit|section|part)\s+\d'
    r'|[一二三四五六七八九十]+[、.．]\s*\S'
    r'|(?:(?:单项|多项|单|多)?选择|填空|简答|论述|计算|判断|证明|解答)题(?:\s|$|[（(])'
    r')',
    caseSensitive: false,
  );

  static final RegExp _questionStemResumePattern = RegExp(
    r'^\s*(?:'
    r'(?:[【\[]\s*)?(?:问(?:题)?|练习题?|例题?|题目|试题|question|q)\s*\d*\s*[:：、.．)）】\]]'
    r'|(?:第\s*[0-9一二三四五六七八九十]+\s*题|[（(]\d{1,3}[）)]|\d{1,3}(?:[.．](?!\d)|[、)）:：]))\s*'
    r'(?:.*(?:[?？]|_{2,}|[（(]\s*[）)])|(?:求|计算(?!机)|判断|请(?:问|说明|写出|证明|计算|分析|比较|解释|简述|列举|推导|求)|已知|试(?:述|求|说明|比较|证明)|写出|推导|简述|说明|证明|论述|解释|设(?!计|备|施|置)|若|下列|比较|列举|如何|为什么|什么是|what |how |which |explain |prove |find |calculate |describe |compare |solve ))'
    r')',
    caseSensitive: false,
  );

  static final RegExp _parenInlineAnswerInnerPattern = RegExp(
    r'^(?:参考答案|正确答案|标准答案|答案|答|answer|ans)(?:\s*[:：]\s*|\s+)(.+)$',
    caseSensitive: false,
  );

  static final RegExp _trailingInlineAnswerPattern = RegExp(
    r'(?:^|[\s。；;，,?!？！])(?:'
    r'[【\[](?:参考答案|正确答案|标准答案|答案|解析|详解|解答|答|解|answer|ans|solution|explanation)[】\]]\s*[:：]?'
    r'|(?:参考答案|正确答案|标准答案|答案|答案解析|参考解析|解析|详解|解答|\banswer|\bans|\bsolution|\bexplanation|(?<![作回])答|(?<![求详图无理])解)\s*[:：]'
    r')',
    caseSensitive: false,
  );

  static ({String text, bool enteredAnswerTail}) _stripInlineAnswers(String line) {
    final out = StringBuffer();
    final bareLetterPositions = <int>[];
    var scan = 0;
    while (scan < line.length) {
      final c = line.codeUnitAt(scan);
      if (c == 0x28 || c == 0xFF08) {
        var depth = 1;
        var j = scan + 1;
        while (j < line.length && depth > 0) {
          final ch = line.codeUnitAt(j);
          if (ch == 0x28 || ch == 0xFF08) {
            depth++;
          } else if (ch == 0x29 || ch == 0xFF09) {
            depth--;
          }
          j++;
        }
        if (depth == 0) {
          final inner = line.substring(scan + 1, j - 1).trim();
          if (scan > 0 &&
              RegExp(r'^[A-H]$').hasMatch(inner) &&
              !RegExp(r'[A-Za-z0-9_]').hasMatch(line[scan - 1])) {
            bareLetterPositions.add(scan);
          }
          scan = j;
          continue;
        }
      }
      scan++;
    }
    final singleBarePos = bareLetterPositions.length == 1 ? bareLetterPositions.single : -1;

    var i = 0;
    while (i < line.length) {
      final c = line.codeUnitAt(i);
      if (c == 0x28 || c == 0xFF08) {
        var depth = 1;
        var j = i + 1;
        while (j < line.length && depth > 0) {
          final ch = line.codeUnitAt(j);
          if (ch == 0x28 || ch == 0xFF08) {
            depth++;
          } else if (ch == 0x29 || ch == 0xFF09) {
            depth--;
          }
          j++;
        }
        if (depth == 0) {
          final rawInner = line.substring(i + 1, j - 1);
          final normInner = normalizeHalfWidth(rawInner).trim();
          if (_parenInlineAnswerInnerPattern.hasMatch(normInner)) {
            i = j;
            continue;
          }
          if (i == singleBarePos) {
            final fullWidth = c == 0xFF08 || line.codeUnitAt(j - 1) == 0xFF09;
            final hasPadding = rawInner.length > rawInner.trim().length;
            final after = line.substring(j).trim();
            final atEndOrPunc = after.isEmpty || RegExp(r'^[。.!！?？;；,，]*$').hasMatch(after);
            if (fullWidth || hasPadding || atEndOrPunc) {
              if (!RegExp(r'[?？]\s*$').hasMatch(out.toString())) {
                out.write('（ ）');
              }
              i = j;
              continue;
            }
          }
        }
      }
      out.writeCharCode(c);
      i++;
    }

    final cleaned = out.toString().replaceAll(RegExp(r'[ \t]{2,}'), ' ').trim();
    final norm = normalizeHalfWidth(cleaned);
    final tailMatch = _trailingInlineAnswerPattern.firstMatch(norm);
    if (tailMatch != null) {
      final directMatch = _trailingInlineAnswerPattern.firstMatch(cleaned);
      final cutAt = directMatch?.start ?? (tailMatch.start <= cleaned.length ? tailMatch.start : cleaned.length);
      return (text: cleaned.substring(0, cutAt).trim(), enteredAnswerTail: true);
    }
    return (text: cleaned, enteredAnswerTail: false);
  }

  static EduIntakePreview _localFallbackPreview({
    required String name,
    required Uint8List? bytes,
    required String? text,
    required _IntakeTab tab,
  }) {
    final trimmed = text?.trim() ?? '';
    if (trimmed.isNotEmpty) {
      final pageBreaks = RegExp(r'\f|\n\s*---+\s*\n').allMatches(trimmed).length;
      final rawLines = containsAnswerTable(trimmed) ? const <String>[] : trimmed.split(RegExp(r'\r\n?|\n'));
      final safeLines = <String>[];
      var inAnswerBlock = false;
      for (final rawLine in rawLines) {
        final line = rawLine.trim();
        if (line.isEmpty) continue;
        if (isPromptInjectionLine(line)) continue;
        final norm = normalizeHalfWidth(line);
        if (isStandaloneAnswerLine(norm)) {
          inAnswerBlock = true;
          continue;
        }
        if (inAnswerBlock) {
          if (_sectionHeadingPattern.hasMatch(norm) || _questionStemResumePattern.hasMatch(norm)) {
            inAnswerBlock = false;
          } else {
            continue;
          }
        }
        final stripped = _stripInlineAnswers(line);
        if (stripped.enteredAnswerTail) {
          inAnswerBlock = true;
        }
        if (stripped.text.isNotEmpty) {
          safeLines.add(stripped.text);
        }
      }

      if (safeLines.isEmpty) {
        return EduIntakePreview(
          pageCount: pageBreaks + 1,
          questionCount: 0,
          firstQuestionStem: null,
          warning: '未检测到可预览的题干（参考答案、解析或无效指令已自动遮挡），请补充题干后再开始。',
        );
      }

      final questionIndices = <int>[];
      for (var i = 0; i < safeLines.length; i++) {
        if (_questionLinePattern.hasMatch(safeLines[i])) {
          questionIndices.add(i);
        }
      }
      final questionCount = math.max(1, questionIndices.length);
      final startIdx = questionIndices.isNotEmpty ? questionIndices.first : 0;
      final endIdx = questionIndices.length >= 2 ? questionIndices[1] : safeLines.length;
      final stemLines = <String>[];
      for (var i = startIdx; i < endIdx; i++) {
        stemLines.add(safeLines[i]);
        if (stemLines.length >= 3) break;
      }
      final stem = stemLines.join(' ').trim();
      if (stem.isEmpty) {
        return EduIntakePreview(
          pageCount: pageBreaks + 1,
          questionCount: 0,
          firstQuestionStem: null,
          warning: '未检测到可预览的题干（参考答案、解析或无效指令已自动遮挡），请补充题干后再开始。',
        );
      }
      return EduIntakePreview(
        pageCount: pageBreaks + 1,
        questionCount: questionCount,
        firstQuestionStem: stem.length > 140 ? '${stem.substring(0, 140)}…' : stem,
      );
    }

    if (tab == _IntakeTab.photo) {
      return EduIntakePreview(
        pageCount: 1,
        questionCount: 1,
        firstQuestionStem: '已载入题目图片「$name」，进入后自动识题并遮挡参考答案。',
      );
    }

    if (tab == _IntakeTab.file && bytes != null && bytes.isNotEmpty && name.toLowerCase().endsWith('.pdf')) {
      final analyzed = EduMaterialIntakePipeline.analyze(fileName: name, bytes: bytes);
      return EduIntakePreview.fromAnalyzed(analyzed);
    }

    return EduIntakePreview(
      pageCount: 1,
      questionCount: 1,
      firstQuestionStem: '已载入资料「$name」${bytes != null ? '（${_formatBytes(bytes.length)}）' : ''}，进入后自动拆题并遮挡答案。',
    );
  }

  static String _formatBytes(int length) {
    if (length < 1024) return '$length B';
    if (length < 1024 * 1024) return '${(length / 1024).toStringAsFixed(1)} KB';
    return '${(length / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = _IntakeStudioPalette.of(context);

    final borderRadius = widget.isDialog
        ? AppShape.radiusXl
        : const BorderRadius.vertical(top: Radius.circular(AppShape.xl));

    return Material(
      color: palette.studioBg,
      shape: SquircleBorder(
        borderRadius: borderRadius,
        side: BorderSide(color: palette.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        bottom: true,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!widget.isDialog)
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 2),
                child: Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: palette.mutedInk.withValues(alpha: 0.28),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
              ),
            _buildHeader(context, theme, palette),
            Divider(height: 1, thickness: 1, color: palette.hairline),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_isCreateSubject) ...[
                      _buildCreateSubjectSection(context, theme, palette),
                      const SizedBox(height: AppSpace.lg),
                      _buildOptionalUploadHeader(context, theme, palette),
                      const SizedBox(height: AppSpace.sm),
                      _buildInputModeBar(context, theme, palette),
                      const SizedBox(height: AppSpace.md),
                      _buildInputArea(context, theme, palette),
                      if (_hasActiveInput) ...[
                        const SizedBox(height: AppSpace.md),
                        _buildPreviewSection(context, theme, palette),
                      ],
                    ] else ...[
                      _buildInputModeBar(context, theme, palette),
                      const SizedBox(height: AppSpace.md),
                      _buildInputArea(context, theme, palette),
                      const SizedBox(height: AppSpace.lg),
                      _buildSubjectSection(context, theme, palette),
                      const SizedBox(height: AppSpace.lg),
                      _buildPreviewSection(context, theme, palette),
                      const SizedBox(height: AppSpace.md),
                      EduMasteryTierSelector(
                        selected: _selectedMasteryTier,
                        onChanged: (tier) => setState(() => _selectedMasteryTier = tier),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: palette.hairline),
            _buildActionBar(context, theme, palette),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, ThemeData theme, _IntakeStudioPalette palette) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.sm, AppSpace.md),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: ShapeDecoration(
              color: palette.accentSoft,
              shape: AppShape.outlined(palette.accentBorder, radius: AppShape.sm),
            ),
            child: Icon(
              _isCreateSubject ? AppIcons.newFolder : AppIcons.school,
              size: 19,
              color: palette.accent,
            ),
          ),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _isCreateSubject ? '新建科目' : '导入原题与讲义',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: palette.ink,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _isCreateSubject ? '命名新科目，可顺手上传首份卷子、课件或拍题' : '原卷、课件或手拍题目，自动遮挡参考答案',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: palette.mutedInk),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '关闭',
            onPressed: () => Navigator.of(context).maybePop(),
            icon: Icon(AppIcons.close, size: 18, color: palette.mutedInk),
          ),
        ],
      ),
    );
  }

  Widget _buildCreateSubjectSection(BuildContext context, ThemeData theme, _IntakeStudioPalette palette) {
    final existingLower = {for (final s in _existingSubjects) s.toLowerCase()};
    final suggestions = [
      for (final s in _createSubjectSuggestions)
        if (!existingLower.contains(s.toLowerCase())) s,
    ];
    final typed = _customSubjectController.text.trim();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('科目名称', style: AppType.eyebrow(color: palette.mutedInk)),
            const Spacer(),
            if (_typedMatchesExistingSubject)
              Text(
                '已在书架中，将归入该科目',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: palette.accent,
                  fontWeight: FontWeight.w600,
                ),
              )
            else
              Text(
                '必填',
                style: theme.textTheme.labelSmall?.copyWith(color: palette.mutedInk),
              ),
          ],
        ),
        const SizedBox(height: AppSpace.sm),
        TextField(
          key: const ValueKey('edu_intake_custom_subject_field'),
          controller: _customSubjectController,
          focusNode: _customSubjectFocus,
          maxLength: 32,
          buildCounter: (_, {required currentLength, required isFocused, required maxLength}) => null,
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _customSubjectFocus.unfocus(),
          style: theme.textTheme.titleSmall?.copyWith(
            color: palette.ink,
            fontWeight: FontWeight.w600,
          ),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: palette.cardBg,
            hintText: '例如：高等数学、概率论、商法',
            hintStyle: theme.textTheme.bodyMedium?.copyWith(color: palette.mutedInk.withValues(alpha: 0.72)),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            suffixIcon: typed.isEmpty
                ? null
                : IconButton(
                    tooltip: '清空',
                    onPressed: () {
                      _customSubjectController.clear();
                      setState(() {});
                    },
                    icon: Icon(AppIcons.clear, size: 16, color: palette.mutedInk),
                  ),
            border: OutlineInputBorder(
              borderRadius: AppShape.radiusMd,
              borderSide: BorderSide(color: palette.hairline),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: AppShape.radiusMd,
              borderSide: BorderSide(color: typed.isNotEmpty ? palette.accentBorder : palette.hairline),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: AppShape.radiusMd,
              borderSide: BorderSide(color: palette.accent, width: 1.4),
            ),
          ),
        ),
        if (suggestions.isNotEmpty) ...[
          const SizedBox(height: AppSpace.sm),
          Wrap(
            spacing: AppSpace.sm,
            runSpacing: AppSpace.sm,
            children: [
              for (final name in suggestions)
                _buildSubjectChip(
                  context: context,
                  theme: theme,
                  palette: palette,
                  label: name,
                  selected: typed == name,
                  onTap: () {
                    _customSubjectController.value = TextEditingValue(
                      text: name,
                      selection: TextSelection.collapsed(offset: name.length),
                    );
                    setState(() {});
                  },
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildOptionalUploadHeader(BuildContext context, ThemeData theme, _IntakeStudioPalette palette) {
    return Row(
      children: [
        Text('首份资料', style: AppType.eyebrow(color: palette.mutedInk)),
        const SizedBox(width: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: ShapeDecoration(
            color: palette.wellBg,
            shape: AppShape.outlined(palette.hairline, radius: AppShape.sm),
          ),
          child: Text(
            '选填',
            style: theme.textTheme.labelSmall?.copyWith(color: palette.mutedInk, fontSize: 11),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '可顺手上传卷子、课件或拍题',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: palette.mutedInk),
          ),
        ),
      ],
    );
  }

  Widget _buildInputModeBar(BuildContext context, ThemeData theme, _IntakeStudioPalette palette) {
    Widget segment({
      required _IntakeTab tab,
      required IconData icon,
      required String label,
    }) {
      final selected = _activeTab == tab;
      return Expanded(
        child: Material(
          color: selected ? palette.cardBg : Colors.transparent,
          shape: selected
              ? AppShape.outlined(palette.accentBorder, radius: AppShape.sm)
              : const SquircleBorder(borderRadius: AppShape.radiusSm),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _selectTab(tab),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 15, color: selected ? palette.accent : palette.mutedInk),
                    const SizedBox(width: 5),
                    Text(
                      label,
                      maxLines: 1,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: selected ? palette.ink : palette.mutedInk,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: ShapeDecoration(
        color: palette.wellBg,
        shape: AppShape.outlined(palette.hairline, radius: AppShape.md),
      ),
      child: Row(
        children: [
          segment(tab: _IntakeTab.file, icon: AppIcons.files, label: '卷子/课件'),
          const SizedBox(width: 3),
          segment(tab: _IntakeTab.photo, icon: AppIcons.camera, label: '拍照/选图'),
          const SizedBox(width: 3),
          segment(tab: _IntakeTab.paste, icon: AppIcons.paste, label: '粘贴题目'),
        ],
      ),
    );
  }

  Widget _buildInputArea(BuildContext context, ThemeData theme, _IntakeStudioPalette palette) {
    return switch (_activeTab) {
      _IntakeTab.file => _buildFilePanel(context, theme, palette),
      _IntakeTab.photo => _buildPhotoPanel(context, theme, palette),
      _IntakeTab.paste => _buildPastePanel(context, theme, palette),
    };
  }

  Widget _buildFilePanel(BuildContext context, ThemeData theme, _IntakeStudioPalette palette) {
    final hasFile = _fileBytes != null && _fileName != null;
    if (!hasFile) {
      return Material(
        color: palette.cardBg,
        shape: AppShape.outlined(palette.hairline, radius: AppShape.lg),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _triggerPickFile,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.lg),
            child: Column(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: ShapeDecoration(
                    color: palette.accentSoft,
                    shape: AppShape.outlined(palette.accentBorder, radius: AppShape.md),
                  ),
                  child: Icon(AppIcons.files, size: 22, color: palette.accent),
                ),
                const SizedBox(height: AppSpace.sm),
                Text(
                  _picking ? '正在打开文件选择器…' : '点击选择试卷或课件文件',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleSmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final fmt in const ['PDF', 'PPTX', 'DOCX', 'TXT'])
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: ShapeDecoration(
                          color: palette.wellBg,
                          shape: AppShape.outlined(palette.hairline, radius: AppShape.sm),
                        ),
                        child: Text(
                          fmt,
                          style: AppType.monoLabel(color: palette.mutedInk).copyWith(fontSize: 10.5),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(AppIcons.redacted, size: 13, color: palette.maskedInk),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        '自动遮挡参考答案 · 原页忠实留存',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(color: palette.mutedInk),
                      ),
                    ),
                  ],
                ),
                if (_pickerNotice != null) ...[
                  const SizedBox(height: AppSpace.sm),
                  Text(
                    _pickerNotice!,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(color: palette.warningInk),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    final isPdf = _isCurrentFilePdf;
    final highlightPdfCrop = _shouldHighlightPdfPagePicker;
    return Container(
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: ShapeDecoration(
        color: palette.cardBg,
        shape: AppShape.outlined(palette.accentBorder, radius: AppShape.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: ShapeDecoration(
                  color: palette.accentSoft,
                  shape: const SquircleBorder(borderRadius: AppShape.radiusSm),
                ),
                child: Icon(
                  isPdf ? AppIcons.pdf : AppIcons.document,
                  size: 20,
                  color: palette.accent,
                ),
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _fileName!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _formatBytes(_fileBytes!.length),
                      style: AppType.monoLabel(color: palette.mutedInk),
                    ),
                  ],
                ),
              ),
              if (!isPdf) ...[
                TextButton(
                  onPressed: _triggerPickFile,
                  child: const Text('更换'),
                ),
                if (_isCreateSubject)
                  TextButton(
                    onPressed: _clearFile,
                    style: TextButton.styleFrom(foregroundColor: palette.mutedInk),
                    child: const Text('移除'),
                  ),
              ],
            ],
          ),
          if (isPdf) ...[
            const SizedBox(height: AppSpace.sm),
            Wrap(
              spacing: AppSpace.sm,
              runSpacing: 6,
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (highlightPdfCrop)
                  FilledButton.icon(
                    key: const ValueKey('edu_intake_pick_pdf_page'),
                    onPressed: _picking ? null : _triggerPickPdfPage,
                    icon: const Icon(AppIcons.fullscreen, size: 15),
                    label: const Text('按页截图裁题'),
                    style: FilledButton.styleFrom(
                      backgroundColor: palette.accent,
                      foregroundColor: palette.onAccent,
                      shape: const SquircleBorder(borderRadius: AppShape.radiusSm),
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    ),
                  )
                else
                  FilledButton.tonalIcon(
                    key: const ValueKey('edu_intake_pick_pdf_page'),
                    onPressed: _picking ? null : _triggerPickPdfPage,
                    icon: const Icon(AppIcons.fullscreen, size: 15),
                    label: const Text('按页截图裁题'),
                    style: FilledButton.styleFrom(
                      backgroundColor: palette.accentSoft,
                      foregroundColor: palette.accent,
                      shape: AppShape.outlined(palette.accentBorder, radius: AppShape.sm),
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    ),
                  ),
                TextButton(
                  onPressed: _picking ? null : _triggerPickFile,
                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                  child: const Text('更换'),
                ),
                if (_isCreateSubject)
                  TextButton(
                    onPressed: _picking ? null : _clearFile,
                    style: TextButton.styleFrom(
                      foregroundColor: palette.mutedInk,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('移除'),
                  ),
              ],
            ),
          ],
          if (_pickerNotice != null) ...[
            const SizedBox(height: AppSpace.sm),
            Text(
              _pickerNotice!,
              style: theme.textTheme.bodySmall?.copyWith(color: palette.warningInk),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPhotoPanel(BuildContext context, ThemeData theme, _IntakeStudioPalette palette) {
    final hasPhoto = _photoBytes != null && _photoName != null;
    if (!hasPhoto) {
      return Material(
        color: palette.cardBg,
        shape: AppShape.outlined(palette.hairline, radius: AppShape.lg),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _triggerPickPhoto,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.lg),
            child: Column(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: ShapeDecoration(
                    color: palette.accentSoft,
                    shape: AppShape.outlined(palette.accentBorder, radius: AppShape.md),
                  ),
                  child: Icon(AppIcons.camera, size: 22, color: palette.accent),
                ),
                const SizedBox(height: AppSpace.sm),
                Text(
                  _picking ? '正在打开相机或相册…' : '拍一道题，或从相册选图',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleSmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Text(
                  '教材例题 · 练习册 · 板书截图 · 自动遮挡答案',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(color: palette.mutedInk),
                ),
                if (_pickerNotice != null) ...[
                  const SizedBox(height: AppSpace.sm),
                  Text(
                    _pickerNotice!,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(color: palette.warningInk),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    final showThumb = _hasValidImageHeader(_photoBytes!);
    return Container(
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: ShapeDecoration(
        color: palette.cardBg,
        shape: AppShape.outlined(palette.accentBorder, radius: AppShape.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: AppShape.radiusSm,
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: showThumb
                      ? Image(
                          image: ResizeImage(
                            MemoryImage(_photoBytes!),
                            width: 144,
                            height: 144,
                            policy: ResizeImagePolicy.fit,
                          ),
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) => Container(
                            color: palette.accentSoft,
                            alignment: Alignment.center,
                            child: Icon(AppIcons.image, size: 20, color: palette.accent),
                          ),
                        )
                      : Container(
                          color: palette.accentSoft,
                          alignment: Alignment.center,
                          child: Icon(AppIcons.image, size: 20, color: palette.accent),
                        ),
                ),
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _photoName!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(color: palette.ink, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '图片已就绪 · ${_formatBytes(_photoBytes!.length)}',
                      style: theme.textTheme.bodySmall?.copyWith(color: palette.mutedInk),
                    ),
                    if (_pickerNotice != null) ...[
                      const SizedBox(height: 2),
                      Text(_pickerNotice!, style: theme.textTheme.bodySmall?.copyWith(color: palette.warningInk)),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          Wrap(
            spacing: AppSpace.sm,
            runSpacing: 6,
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.tonalIcon(
                key: const ValueKey('edu_intake_crop_photo'),
                onPressed: _picking ? null : _triggerCropPhoto,
                icon: const Icon(AppIcons.fullscreen, size: 15),
                label: const Text('裁剪题目'),
                style: FilledButton.styleFrom(
                  backgroundColor: palette.accentSoft,
                  foregroundColor: palette.accent,
                  shape: AppShape.outlined(palette.accentBorder, radius: AppShape.sm),
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                ),
              ),
              TextButton(
                onPressed: _picking ? null : _triggerPickPhoto,
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                child: const Text('重选'),
              ),
              if (_isCreateSubject)
                TextButton(
                  onPressed: _picking ? null : _clearPhoto,
                  style: TextButton.styleFrom(
                    foregroundColor: palette.mutedInk,
                    visualDensity: VisualDensity.compact,
                  ),
                  child: const Text('移除'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPastePanel(BuildContext context, ThemeData theme, _IntakeStudioPalette palette) {
    return Container(
      decoration: ShapeDecoration(
        color: palette.cardBg,
        shape: AppShape.outlined(palette.hairline, radius: AppShape.lg),
      ),
      padding: const EdgeInsets.fromLTRB(AppSpace.md, AppSpace.sm, AppSpace.md, AppSpace.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const ValueKey('edu_intake_paste_field'),
            controller: _pasteController,
            minLines: 4,
            maxLines: 6,
            textInputAction: TextInputAction.newline,
            style: theme.textTheme.bodyMedium?.copyWith(color: palette.ink, height: 1.55),
            decoration: InputDecoration(
              border: InputBorder.none,
              isDense: true,
              hintText: '直接粘贴题目、例题或讲义段落…\n即使连同答案一起粘贴，也会自动遮挡答案。',
              hintStyle: theme.textTheme.bodyMedium?.copyWith(color: palette.mutedInk.withValues(alpha: 0.72)),
            ),
            onChanged: (_) => _analyzeCurrentInput(),
          ),
          if (_pasteController.text.isNotEmpty)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () {
                  _pasteController.clear();
                  _analyzeCurrentInput();
                },
                icon: const Icon(AppIcons.clear, size: 15),
                label: const Text('清空'),
                style: TextButton.styleFrom(
                  foregroundColor: palette.mutedInk,
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSubjectSection(BuildContext context, ThemeData theme, _IntakeStudioPalette palette) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('归属学科', style: AppType.eyebrow(color: palette.mutedInk)),
        const SizedBox(height: AppSpace.sm),
        Wrap(
          spacing: AppSpace.sm,
          runSpacing: AppSpace.sm,
          children: [
            for (final subject in _subjects)
              _buildSubjectChip(
                context: context,
                theme: theme,
                palette: palette,
                label: subject,
                selected: !_addingSubject && _selectedSubject == subject,
                onTap: () => setState(() {
                  _selectedSubject = subject;
                  _addingSubject = false;
                }),
              ),
            Material(
              color: _addingSubject ? palette.accentSoft : palette.wellBg,
              shape: AppShape.outlined(
                _addingSubject ? palette.accentBorder : palette.hairline,
                radius: AppShape.sm,
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () {
                  setState(() => _addingSubject = !_addingSubject);
                  if (_addingSubject) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) _customSubjectFocus.requestFocus();
                    });
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(AppIcons.add, size: 14, color: palette.accent),
                      const SizedBox(width: 4),
                      Text(
                        '新建学科',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: palette.accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        if (_addingSubject) ...[
          const SizedBox(height: AppSpace.sm),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('edu_intake_custom_subject_field'),
                  controller: _customSubjectController,
                  focusNode: _customSubjectFocus,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _commitCustomSubject(),
                  style: theme.textTheme.bodyMedium?.copyWith(color: palette.ink),
                  decoration: InputDecoration(
                    isDense: true,
                    filled: true,
                    fillColor: palette.cardBg,
                    hintText: '输入学科名，如 高数 / 概率论 / 商法',
                    hintStyle: theme.textTheme.bodySmall?.copyWith(color: palette.mutedInk),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: AppShape.radiusMd,
                      borderSide: BorderSide(color: palette.hairline),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: AppShape.radiusMd,
                      borderSide: BorderSide(color: palette.hairline),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: AppShape.radiusMd,
                      borderSide: BorderSide(color: palette.accent),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              FilledButton.tonal(
                onPressed: _commitCustomSubject,
                style: FilledButton.styleFrom(
                  shape: const SquircleBorder(borderRadius: AppShape.radiusMd),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                ),
                child: const Text('确定'),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildSubjectChip({
    required BuildContext context,
    required ThemeData theme,
    required _IntakeStudioPalette palette,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Material(
      color: selected ? palette.accent : palette.cardBg,
      shape: AppShape.outlined(selected ? palette.accent : palette.hairline, radius: AppShape.sm),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selected) ...[
                Icon(AppIcons.selected, size: 13, color: palette.onAccent),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: selected ? palette.onAccent : palette.ink,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPreviewSection(BuildContext context, ThemeData theme, _IntakeStudioPalette palette) {
    if (!_hasActiveInput) {
      return Container(
        padding: const EdgeInsets.all(AppSpace.md),
        decoration: ShapeDecoration(
          color: palette.wellBg,
          shape: AppShape.outlined(palette.hairline, radius: AppShape.lg),
        ),
        child: Row(
          children: [
            Icon(AppIcons.redacted, size: 18, color: palette.maskedInk),
            const SizedBox(width: AppSpace.sm),
            Expanded(
              child: Text(
                _isCreateSubject
                    ? '选填：放入试卷、课件或题目图片后将在这里预览第 1 题题干并保持「答案已自动遮挡」；不上传也可直接创建科目。'
                    : '放入资料后将在这里预览第 1 题题干，并保持「答案已自动遮挡」。',
                style: theme.textTheme.bodySmall?.copyWith(color: palette.mutedInk, height: 1.45),
              ),
            ),
          ],
        ),
      );
    }

    if (_analyzing) {
      return Container(
        padding: const EdgeInsets.all(AppSpace.md),
        decoration: ShapeDecoration(
          color: palette.wellBg,
          shape: AppShape.outlined(palette.hairline, radius: AppShape.lg),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: palette.accent),
            ),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Text(
                '正在解析页数与题干，自动遮挡参考答案…',
                style: theme.textTheme.bodySmall?.copyWith(color: palette.mutedInk),
              ),
            ),
          ],
        ),
      );
    }

    final preview = _preview;
    if (preview == null) return const SizedBox.shrink();

    final pageSummary = preview.hasMissingTextPages
        ? '共 ${preview.pageCount} 页（已提取 ${preview.resolvedExtractedTextPageCount} 页文字）'
        : '共 ${preview.pageCount} 页';
    final summaryText = preview.questionCount > 0
        ? '$pageSummary · 识别 ${preview.questionCount} 题'
        : pageSummary;
    final rawWarning = preview.warning?.trim();
    final effectiveWarning = (rawWarning != null && rawWarning.isNotEmpty)
        ? rawWarning
        : (preview.hasMissingTextPages
              ? '共 ${preview.pageCount} 页，提取到 ${preview.resolvedExtractedTextPageCount} 页文字，'
                    '另有 ${preview.missingTextPageCount} 页疑似扫描/图片页，建议按页截图框选单题'
              : null);

    return Container(
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: ShapeDecoration(
        color: palette.cardBg,
        shape: AppShape.outlined(palette.hairline, radius: AppShape.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: AppSpace.sm,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(AppIcons.document, size: 15, color: palette.mutedInk),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      summaryText,
                      style: AppType.tabular(
                        (theme.textTheme.labelMedium ?? const TextStyle(fontSize: 12)).copyWith(
                          color: palette.ink,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                decoration: ShapeDecoration(
                  color: palette.maskedBg,
                  shape: AppShape.outlined(palette.maskedBorder, radius: AppShape.sm),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(AppIcons.redacted, size: 13, color: palette.maskedInk),
                    const SizedBox(width: 4),
                    Text(
                      '答案已自动遮挡',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: palette.maskedInk,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (preview.firstQuestionStem != null && preview.firstQuestionStem!.trim().isNotEmpty) ...[
            const SizedBox(height: AppSpace.md),
            Container(
              padding: const EdgeInsets.all(AppSpace.md),
              decoration: ShapeDecoration(
                color: palette.wellBg,
                shape: AppShape.outlined(palette.hairline, radius: AppShape.md),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('第 1 题预览', style: AppType.eyebrow(color: palette.mutedInk)),
                  const SizedBox(height: 5),
                  Text(
                    preview.firstQuestionStem!.trim(),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: palette.ink,
                      height: 1.55,
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (effectiveWarning != null) ...[
            const SizedBox(height: AppSpace.sm),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: 8),
              decoration: ShapeDecoration(
                color: palette.warningBg,
                shape: AppShape.outlined(palette.warningBorder, radius: AppShape.sm),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(AppIcons.warning, size: 14, color: palette.warningInk),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      effectiveWarning,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: palette.warningInk,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildActionBar(BuildContext context, ThemeData theme, _IntakeStudioPalette palette) {
    final enabled = _hasActiveInput && (!_isCreateSubject || _hasValidSubject) && !_picking;

    Widget buildPrimaryBtn({
      Key? key,
      required VoidCallback? onPressed,
      required IconData icon,
      required String label,
      required bool filled,
    }) {
      final inner = FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16),
            const SizedBox(width: 6),
            Text(label, maxLines: 1),
          ],
        ),
      );
      if (filled) {
        return FilledButton(
          key: key,
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: palette.accent,
            foregroundColor: palette.onAccent,
            shape: const SquircleBorder(borderRadius: AppShape.radiusMd),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          ),
          child: inner,
        );
      }
      return FilledButton.tonal(
        key: key,
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: palette.accentSoft,
          foregroundColor: palette.ink,
          shape: AppShape.outlined(palette.accentBorder, radius: AppShape.md),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        ),
        child: inner,
      );
    }

    if (_isCreateSubject && !_hasActiveInput) {
      final createEnabled = _hasValidSubject && !_picking;
      return LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 520;
          final createBtn = buildPrimaryBtn(
            key: const ValueKey('edu_intake_create_subject_only'),
            onPressed: createEnabled ? _launchCreateSubjectOnly : null,
            icon: AppIcons.add,
            label: '创建科目',
            filled: true,
          );
          if (wide) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.md),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '上传资料后可立即遮答案试做或上白板精讲',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: palette.mutedInk),
                    ),
                  ),
                  const SizedBox(width: AppSpace.md),
                  createBtn,
                ],
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.md),
            child: SizedBox(width: double.infinity, child: createBtn),
          );
        },
      );
    }

    final quickRefButton = TextButton.icon(
      onPressed: enabled ? () => _launch(EduIntakeMode.quickReference) : null,
      icon: const Icon(AppIcons.document, size: 15),
      label: const Text('只查原页'),
      style: TextButton.styleFrom(
        foregroundColor: palette.mutedInk,
        visualDensity: VisualDensity.compact,
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 520;
        if (wide) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.md),
            child: Row(
              children: [
                quickRefButton,
                const Spacer(),
                buildPrimaryBtn(
                  onPressed: enabled ? () => _launch(EduIntakeMode.whiteboardLecture) : null,
                  icon: AppIcons.write,
                  label: '直接上白板讲',
                  filled: false,
                ),
                const SizedBox(width: AppSpace.sm),
                buildPrimaryBtn(
                  onPressed: enabled ? () => _launch(EduIntakeMode.practiceMasked) : null,
                  icon: AppIcons.lock,
                  label: '遮答案先试做',
                  filled: true,
                ),
              ],
            ),
          );
        }

        return Padding(
          padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.sm),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: buildPrimaryBtn(
                      onPressed: enabled ? () => _launch(EduIntakeMode.practiceMasked) : null,
                      icon: AppIcons.lock,
                      label: '遮答案先试做',
                      filled: true,
                    ),
                  ),
                  const SizedBox(width: AppSpace.sm),
                  Expanded(
                    child: buildPrimaryBtn(
                      onPressed: enabled ? () => _launch(EduIntakeMode.whiteboardLecture) : null,
                      icon: AppIcons.write,
                      label: '直接上白板讲',
                      filled: false,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Center(child: quickRefButton),
            ],
          ),
        );
      },
    );
  }
}

final class _IntakeStudioPalette {
  const _IntakeStudioPalette({
    required this.studioBg,
    required this.cardBg,
    required this.wellBg,
    required this.hairline,
    required this.ink,
    required this.mutedInk,
    required this.accent,
    required this.onAccent,
    required this.accentSoft,
    required this.accentBorder,
    required this.maskedBg,
    required this.maskedBorder,
    required this.maskedInk,
    required this.warningBg,
    required this.warningBorder,
    required this.warningInk,
  });

  final Color studioBg;
  final Color cardBg;
  final Color wellBg;
  final Color hairline;
  final Color ink;
  final Color mutedInk;
  final Color accent;
  final Color onAccent;
  final Color accentSoft;
  final Color accentBorder;
  final Color maskedBg;
  final Color maskedBorder;
  final Color maskedInk;
  final Color warningBg;
  final Color warningBorder;
  final Color warningInk;

  static _IntakeStudioPalette of(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final dsh = theme.extension<DshColors>() ?? (isDark ? DshColors.dark : DshColors.light);

    if (isDark) {
      return _IntakeStudioPalette(
        studioBg: const Color(0xFF1F1D19),
        cardBg: const Color(0xFF282520),
        wellBg: const Color(0xFF2F2B24),
        hairline: const Color(0xFF3E382F),
        ink: const Color(0xFFEEE8DC),
        mutedInk: const Color(0xFFB3AB9C),
        accent: scheme.primary,
        onAccent: scheme.onPrimary,
        accentSoft: scheme.primary.withValues(alpha: 0.16),
        accentBorder: scheme.primary.withValues(alpha: 0.42),
        maskedBg: dsh.successContainer,
        maskedBorder: dsh.success.withValues(alpha: 0.35),
        maskedInk: dsh.onSuccessContainer,
        warningBg: dsh.warningContainer,
        warningBorder: dsh.warning.withValues(alpha: 0.4),
        warningInk: dsh.onWarningContainer,
      );
    }

    return _IntakeStudioPalette(
      studioBg: const Color(0xFFFBF8F1),
      cardBg: const Color(0xFFFFFDF8),
      wellBg: const Color(0xFFF4EFE3),
      hairline: const Color(0xFFE5DCC8),
      ink: const Color(0xFF25221C),
      mutedInk: const Color(0xFF665E4F),
      accent: scheme.primary,
      onAccent: scheme.onPrimary,
      accentSoft: scheme.primary.withValues(alpha: 0.10),
      accentBorder: scheme.primary.withValues(alpha: 0.32),
      maskedBg: dsh.successContainer,
      maskedBorder: dsh.success.withValues(alpha: 0.28),
      maskedInk: dsh.onSuccessContainer,
      warningBg: dsh.warningContainer,
      warningBorder: dsh.warning.withValues(alpha: 0.35),
      warningInk: dsh.onWarningContainer,
    );
  }
}
