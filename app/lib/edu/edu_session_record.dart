// Pure-Dart rich session metadata, attachment/image preview extraction, and
// atomic file-backed store for DSH-EDU left-sidebar conversation records.
// Kept outside lib/ui/ with zero lib/ui/ imports to satisfy import_direction_test.dart.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:path_provider/path_provider.dart';

import '../board/edu_board_archive.dart';
import '../board/edu_board_encoding.dart';
import '../board/edu_board_model.dart';
import '../board/edu_board_stream.dart';

/// Broad attachment category used to pick consistent file-type icons & badge tints.
enum EduSessionAttachmentKind {
  pdf,
  doc,
  slides,
  sheet,
  code,
  archive,
  audio,
  video,
  image,
  file;

  static EduSessionAttachmentKind parse(Object? raw) {
    if (raw is! String) return EduSessionAttachmentKind.file;
    for (final v in values) {
      if (v.name == raw) return v;
    }
    return EduSessionAttachmentKind.file;
  }

  static EduSessionAttachmentKind fromExtension(String? ext) => switch (ext?.toLowerCase()) {
    'pdf' => EduSessionAttachmentKind.pdf,
    'doc' || 'docx' || 'odt' || 'rtf' || 'md' || 'txt' || 'log' => EduSessionAttachmentKind.doc,
    'ppt' || 'pptx' || 'key' => EduSessionAttachmentKind.slides,
    'xls' || 'xlsx' || 'csv' || 'tsv' || 'ods' => EduSessionAttachmentKind.sheet,
    'zip' || 'tar' || 'gz' || 'tgz' || 'xz' || '7z' || 'rar' => EduSessionAttachmentKind.archive,
    'png' || 'jpg' || 'jpeg' || 'gif' || 'webp' || 'heic' || 'bmp' || 'svg' => EduSessionAttachmentKind.image,
    'mp3' || 'wav' || 'm4a' || 'flac' || 'ogg' => EduSessionAttachmentKind.audio,
    'mp4' || 'mov' || 'mkv' || 'webm' => EduSessionAttachmentKind.video,
    'py' ||
    'js' ||
    'ts' ||
    'dart' ||
    'json' ||
    'yaml' ||
    'yml' ||
    'sh' ||
    'java' ||
    'kt' ||
    'c' ||
    'cpp' ||
    'h' ||
    'go' ||
    'rs' ||
    'html' ||
    'css' ||
    'sql' ||
    'toml' ||
    'xml' => EduSessionAttachmentKind.code,
    _ => EduSessionAttachmentKind.file,
  };

  /// Uppercase short badge label when a specific extension isn't available.
  String get defaultBadgeLabel => switch (this) {
    EduSessionAttachmentKind.pdf => 'PDF',
    EduSessionAttachmentKind.doc => 'DOC',
    EduSessionAttachmentKind.slides => 'PPT',
    EduSessionAttachmentKind.sheet => 'XLS',
    EduSessionAttachmentKind.code => 'CODE',
    EduSessionAttachmentKind.archive => 'ZIP',
    EduSessionAttachmentKind.audio => 'AUDIO',
    EduSessionAttachmentKind.video => 'VIDEO',
    EduSessionAttachmentKind.image => 'IMG',
    EduSessionAttachmentKind.file => 'FILE',
  };
}

/// Compact badge metadata for a file uploaded in a study conversation.
final class EduSessionFileBadge {
  const EduSessionFileBadge({
    required this.name,
    required this.kind,
    this.ext,
    this.bytes,
  });

  factory EduSessionFileBadge.fromName(String rawName, {int? bytes}) {
    final base = _basename(rawName);
    final ext = _extension(base);
    return EduSessionFileBadge(
      name: base.isEmpty ? '未命名文件' : base,
      kind: EduSessionAttachmentKind.fromExtension(ext),
      ext: ext?.toUpperCase(),
      bytes: bytes,
    );
  }

  final String name;
  final EduSessionAttachmentKind kind;
  final String? ext;
  final int? bytes;

  String get badgeLabel => (ext != null && ext!.isNotEmpty) ? ext! : kind.defaultBadgeLabel;

  Map<String, Object?> toJson() => {
    'name': name,
    'kind': kind.name,
    'ext': ?ext,
    'bytes': ?bytes,
  };

  static EduSessionFileBadge? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final name = _nonEmptyStr(map['name']);
    if (name == null) return null;
    final ext = _nonEmptyStr(map['ext'])?.toUpperCase() ?? _extension(name)?.toUpperCase();
    final kind = map['kind'] is String
        ? EduSessionAttachmentKind.parse(map['kind'])
        : EduSessionAttachmentKind.fromExtension(ext);
    final bytes = map['bytes'] is int ? map['bytes']! as int : null;
    return EduSessionFileBadge(name: name, kind: kind, ext: ext, bytes: bytes);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduSessionFileBadge &&
          other.name == name &&
          other.kind == kind &&
          other.ext == ext &&
          other.bytes == bytes;

  @override
  int get hashCode => Object.hash(name, kind, ext, bytes);
}

/// Compact thumbnail + recognized text excerpt metadata for an uploaded image.
final class EduSessionImagePreview {
  const EduSessionImagePreview({
    this.attachmentId,
    this.mediaType,
    this.name,
    this.thumbnailPath,
    this.excerpt,
    this.width,
    this.height,
  });

  final String? attachmentId;
  final String? mediaType;
  final String? name;

  /// Absolute local path to a cached thumbnail file under `<store>/thumbs/`, if persisted.
  final String? thumbnailPath;

  /// First ~22 clean characters describing the image question / recognized text ("图片前xx字").
  final String? excerpt;

  final int? width;
  final int? height;

  /// Converts back to an [ImageAttachment] when [attachmentId] is present for live Host fetch.
  ImageAttachment? toImageAttachment() {
    final id = _nonEmptyStr(attachmentId);
    if (id == null) return null;
    return ImageAttachment(
      attachmentId: id,
      mediaType: _nonEmptyStr(mediaType) ?? 'image/jpeg',
      width: width,
      height: height,
      name: name,
    );
  }

  EduSessionImagePreview copyWith({
    String? attachmentId,
    String? mediaType,
    String? name,
    String? thumbnailPath,
    String? excerpt,
    int? width,
    int? height,
  }) => EduSessionImagePreview(
    attachmentId: attachmentId ?? this.attachmentId,
    mediaType: mediaType ?? this.mediaType,
    name: name ?? this.name,
    thumbnailPath: thumbnailPath ?? this.thumbnailPath,
    excerpt: excerpt ?? this.excerpt,
    width: width ?? this.width,
    height: height ?? this.height,
  );

  Map<String, Object?> toJson() => {
    'attachmentId': ?attachmentId,
    'mediaType': ?mediaType,
    'name': ?name,
    'thumbnailPath': ?thumbnailPath,
    'excerpt': ?excerpt,
    'width': ?width,
    'height': ?height,
  };

  static EduSessionImagePreview? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final preview = EduSessionImagePreview(
      attachmentId: _nonEmptyStr(map['attachmentId']),
      mediaType: _nonEmptyStr(map['mediaType']),
      name: _nonEmptyStr(map['name']),
      thumbnailPath: _nonEmptyStr(map['thumbnailPath']),
      excerpt: _nonEmptyStr(map['excerpt']),
      width: map['width'] is int ? map['width']! as int : null,
      height: map['height'] is int ? map['height']! as int : null,
    );
    if (preview.attachmentId == null &&
        preview.thumbnailPath == null &&
        preview.excerpt == null &&
        preview.name == null) {
      return null;
    }
    return preview;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduSessionImagePreview &&
          other.attachmentId == attachmentId &&
          other.mediaType == mediaType &&
          other.name == name &&
          other.thumbnailPath == thumbnailPath &&
          other.excerpt == excerpt &&
          other.width == width &&
          other.height == height;

  @override
  int get hashCode => Object.hash(attachmentId, mediaType, name, thumbnailPath, excerpt, width, height);
}

/// Compact whiteboard lecture summary linked to a conversation row.
final class EduSessionBoardBadge {
  const EduSessionBoardBadge({
    required this.boardId,
    required this.title,
    this.subject,
    this.stepCount = 0,
    this.inkCount = 0,
    this.summary,
  });

  final String boardId;
  final String title;
  final String? subject;
  final int stepCount;
  final int inkCount;
  final String? summary;

  Map<String, Object?> toJson() => {
    'boardId': boardId,
    'title': title,
    'subject': ?subject,
    'stepCount': stepCount,
    'inkCount': inkCount,
    'summary': ?summary,
  };

  static EduSessionBoardBadge? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final boardId = _nonEmptyStr(map['boardId']);
    final title = _nonEmptyStr(map['title']);
    if (boardId == null || title == null) return null;
    return EduSessionBoardBadge(
      boardId: boardId,
      title: title,
      subject: _nonEmptyStr(map['subject']),
      stepCount: _nonNegInt(map['stepCount']),
      inkCount: _nonNegInt(map['inkCount']),
      summary: _nonEmptyStr(map['summary']),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduSessionBoardBadge &&
          other.boardId == boardId &&
          other.title == title &&
          other.subject == subject &&
          other.stepCount == stepCount &&
          other.inkCount == inkCount &&
          other.summary == summary;

  @override
  int get hashCode => Object.hash(boardId, title, subject, stepCount, inkCount, summary);
}

/// Persisted rich sidebar preview record for one DSH-EDU study conversation.
final class EduSessionRecord {
  const EduSessionRecord({
    required this.sessionId,
    this.displayTitle,
    this.description,
    this.subject,
    this.files = const [],
    this.image,
    this.imageCount = 0,
    this.board,
    this.lastMessageSeq,
    this.lastBoardSources = const [],
    required this.updatedAt,
  });

  final String sessionId;
  final String? displayTitle;
  final String? description;
  final String? subject;
  final List<EduSessionFileBadge> files;
  final EduSessionImagePreview? image;
  final int imageCount;
  final EduSessionBoardBadge? board;

  /// Durable conversation position, independent of which boards still fit on disk.
  final int? lastMessageSeq;

  /// Only fingerprints of the last delivery, never raw fences in the sidebar.
  final List<String> lastBoardSources;
  final String updatedAt;

  bool get hasRichPreview =>
      files.isNotEmpty ||
      image != null ||
      board != null ||
      (description != null && description!.trim().isNotEmpty);

  /// Merges [incoming] over `this`, preserving cached local thumbnail paths,
  /// previously discovered file badges, and non-empty descriptions.
  EduSessionRecord mergeWith(EduSessionRecord incoming) {
    final mergedFiles = <EduSessionFileBadge>[];
    final seenNames = <String>{};
    for (final f in [...incoming.files, ...files]) {
      final key = f.name.toLowerCase();
      if (seenNames.add(key)) mergedFiles.add(f);
      if (mergedFiles.length >= 6) break;
    }

    EduSessionImagePreview? mergedImage;
    if (incoming.image != null && image != null) {
      mergedImage = EduSessionImagePreview(
        attachmentId: incoming.image!.attachmentId ?? image!.attachmentId,
        mediaType: incoming.image!.mediaType ?? image!.mediaType,
        name: incoming.image!.name ?? image!.name,
        thumbnailPath: incoming.image!.thumbnailPath ?? image!.thumbnailPath,
        excerpt: _preferBetterExcerpt(image!.excerpt, incoming.image!.excerpt),
        width: incoming.image!.width ?? image!.width,
        height: incoming.image!.height ?? image!.height,
      );
    } else {
      mergedImage = incoming.image ?? image;
    }

    final advances = incoming.lastMessageSeq != null && incoming.lastMessageSeq! >= (lastMessageSeq ?? -1);
    final mergedImageCount = incoming.imageCount > imageCount ? incoming.imageCount : imageCount;

    return EduSessionRecord(
      sessionId: sessionId,
      displayTitle: _nonEmptyStr(incoming.displayTitle) ?? displayTitle,
      description: _nonEmptyStr(incoming.description) ?? description,
      subject: _nonEmptyStr(incoming.subject) ?? subject,
      files: List.unmodifiable(mergedFiles),
      image: mergedImage,
      imageCount: mergedImageCount,
      board: incoming.board ?? board,
      lastMessageSeq: advances ? incoming.lastMessageSeq : lastMessageSeq,
      lastBoardSources: advances ? incoming.lastBoardSources : lastBoardSources,
      updatedAt: _nonEmptyStr(incoming.updatedAt) ?? updatedAt,
    );
  }

  Map<String, Object?> toJson() => {
    'sessionId': sessionId,
    'displayTitle': ?displayTitle,
    'description': ?description,
    'subject': ?subject,
    if (files.isNotEmpty) 'files': [for (final f in files) f.toJson()],
    if (image != null) 'image': image!.toJson(),
    if (imageCount > 0) 'imageCount': imageCount,
    if (board != null) 'board': board!.toJson(),
    'lastMessageSeq': ?lastMessageSeq,
    if (lastBoardSources.isNotEmpty) 'lastBoardSources': lastBoardSources,
    'updatedAt': updatedAt,
  };

  static EduSessionRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final sessionId = _nonEmptyStr(map['sessionId']);
    if (sessionId == null) return null;
    final rawFiles = map['files'];
    final files = <EduSessionFileBadge>[
      if (rawFiles is List)
        for (final entry in rawFiles.take(6)) ?EduSessionFileBadge.fromJson(entry),
    ];
    final image = EduSessionImagePreview.fromJson(map['image']);
    final imageCount = _nonNegInt(map['imageCount']);
    return EduSessionRecord(
      sessionId: sessionId,
      displayTitle: _nonEmptyStr(map['displayTitle']),
      description: _nonEmptyStr(map['description']),
      subject: _nonEmptyStr(map['subject']),
      files: List.unmodifiable(files),
      image: image,
      imageCount: imageCount > 0 ? imageCount : (image != null ? 1 : 0),
      board: EduSessionBoardBadge.fromJson(map['board']),
      lastMessageSeq: map['lastMessageSeq'] is int ? map['lastMessageSeq'] as int : null,
      lastBoardSources: map['lastBoardSources'] is List
          ? List.unmodifiable((map['lastBoardSources'] as List).whereType<String>())
          : const [],
      updatedAt: _nonEmptyStr(map['updatedAt']) ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true).toIso8601String(),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduSessionRecord &&
          other.sessionId == sessionId &&
          other.displayTitle == displayTitle &&
          other.description == description &&
          other.subject == subject &&
          _listEq(other.files, files) &&
          other.image == image &&
          other.imageCount == imageCount &&
          other.board == board &&
          other.lastMessageSeq == lastMessageSeq &&
          _listEq(other.lastBoardSources, lastBoardSources) &&
          other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hash(
    sessionId,
    displayTitle,
    description,
    subject,
    Object.hashAll(files),
    image,
    imageCount,
    board,
    lastMessageSeq,
    Object.hashAll(lastBoardSources),
    updatedAt,
  );
}

/// Lightweight attachment input for outgoing send capture (avoids importing state/attachments.dart).
typedef EduOutgoingAttachmentInfo = ({
  String name,
  int size,
  bool isImage,
  String? mediaType,
});

/// Pure-Dart extractor that builds crisp titles, file badges, image excerpts
/// ("图片前xx字"), whiteboard badges, and clear session descriptions.
abstract final class EduSessionRecordExtractor {
  static const int imageExcerptMaxChars = 22;
  static const int descriptionMaxChars = 56;
  static const int titleMaxChars = 28;

  static final RegExp _kIntakeModeRe = RegExp(r'^【(遮答案练题|白板分步精讲|原页速查)】');
  static final RegExp _kSubjectFieldRe = RegExp(r'科目\s*[:：]\s*([^\n，,。；;（(]{1,20})');
  static final RegExp _kMaterialFieldRe = RegExp(r'资料\s*[:：]\s*《([^》]+)》');
  static final RegExp _kAttachedFileLineRe = RegExp(r'^Attached file:\s*(.+)$', multiLine: true);
  static final RegExp _kInlineFileNameRe = RegExp(
    r'([^\s/\\《》「」"<>|:*?]+\.(?:pdf|docx?|pptx?|xlsx?|csv|md|txt|zip|py|dart|ts|js|png|jpe?g|webp|heic))',
    caseSensitive: false,
  );
  static final RegExp _kGenericImagePromptRe = RegExp(
    r'^(?:(?:请问|老师|你好|帮我|给我|麻烦)\s*)*(?:看看|看一下|看下|解一下|做一下|讲一下|讲讲|帮我看|识别一下|分析一下)?\s*(?:这张?图(?:片)?|这(?:道)?题|上面的?题|图里的?题|图片|照片)?[\s?？。！!]*$',
  );
  static final RegExp _kAssistantLeadFillerRe = RegExp(
    r'^(?:'
    r'(?:好的|没问题|当然|欢迎|你好|收到|明白|我来帮你|我们一起(?:来)?|下面(?:我们)?|先(?:来)?看|看到你(?:上传|拍|发)的(?:这张)?(?:图片|照片|题目|资料)?)[\s，,。！!：:~～]*'
    r')+',
  );
  static final RegExp _kFenceBlockRe = RegExp(r'(?:```|~~~)[\s\S]*?(?:```|~~~|$)');
  static final RegExp _kAppNoteRe = RegExp(r'<dsh-note>[\s\S]*?</dsh-note>\n?');
  static final RegExp _kTruncatedAppNoteRe = RegExp(r'<dsh-note>[\s\S]*$');

  static String _stripAppNotes(String text) {
    if (!text.contains('<dsh-note>')) return text;
    return text.replaceAll(_kAppNoteRe, '').replaceAll(_kTruncatedAppNoteRe, '');
  }

  /// Cleans noisy raw session titles (intake headers, `Attached file:` lines,
  /// markdown/LaTeX symbols) and falls back cleanly to [record] metadata when empty.
  static String? cleanSessionTitle(String? rawTitle, {EduSessionRecord? record}) {
    final cleanedRaw = _cleanRawTitle(rawTitle);
    if (cleanedRaw != null && !_looksGenericTitle(cleanedRaw)) {
      return cleanedRaw;
    }
    if (record != null) {
      if (_nonEmptyStr(record.board?.title) case final boardTitle?) {
        return _clip(boardTitle, titleMaxChars);
      }
      if (_nonEmptyStr(record.displayTitle) case final display?) {
        return _clip(display, titleMaxChars);
      }
      if (record.files.isNotEmpty) {
        return _clip(_stripExt(record.files.first.name), titleMaxChars);
      }
      if (_nonEmptyStr(record.image?.excerpt) case final excerpt?) {
        return _clip(excerpt, titleMaxChars);
      }
    }
    return cleanedRaw;
  }

  /// Extracts an immediate [EduSessionRecord] right when the user sends a prompt
  /// with optional files/images (so the left sidebar updates without waiting for a turn).
  static EduSessionRecord fromOutgoingMessage({
    required String sessionId,
    required String text,
    List<EduOutgoingAttachmentInfo> attachments = const [],
    String? thumbnailPath,
    DateTime? now,
  }) {
    final cleanText = _stripAppNotes(text);
    final timestamp = (now ?? DateTime.now()).toUtc().toIso8601String();
    final files = <EduSessionFileBadge>[];
    final seenFiles = <String>{};
    void addFile(String name, {int? bytes}) {
      final badge = EduSessionFileBadge.fromName(name, bytes: bytes);
      if (badge.kind == EduSessionAttachmentKind.image && attachments.any((a) => a.isImage && _basename(a.name) == badge.name)) {
        return;
      }
      if (seenFiles.add(badge.name.toLowerCase())) {
        files.add(badge);
      }
    }

    EduOutgoingAttachmentInfo? primaryImage;
    var imageCount = 0;
    for (final a in attachments) {
      if (a.isImage) {
        imageCount++;
        primaryImage ??= a;
      } else {
        addFile(a.name, bytes: a.size);
      }
    }
    for (final m in _kAttachedFileLineRe.allMatches(cleanText)) {
      final path = m.group(1)?.trim();
      if (path != null && path.isNotEmpty) addFile(path);
    }
    final materialMatch = _kMaterialFieldRe.firstMatch(cleanText);
    if (materialMatch != null) {
      addFile(materialMatch.group(1)!.trim());
    }

    final subject = _extractSubject(cleanText);
    final intakeMode = _kIntakeModeRe.firstMatch(cleanText.trim())?.group(1);
    final userBody = _cleanUserBody(cleanText);

    EduSessionImagePreview? imagePreview;
    if (primaryImage != null) {
      final excerpt = _extractImageExcerpt(
        userText: userBody,
        imageName: primaryImage.name,
      );
      imagePreview = EduSessionImagePreview(
        mediaType: primaryImage.mediaType,
        name: _basename(primaryImage.name),
        thumbnailPath: thumbnailPath,
        excerpt: excerpt,
      );
    }

    final displayTitle = _deriveDisplayTitle(
      subject: subject,
      userBody: userBody,
      files: files,
      image: imagePreview,
    );
    final description = _deriveDescription(
      subject: subject,
      intakeMode: intakeMode,
      userBody: userBody,
      files: files,
      image: imagePreview,
      imageCount: imageCount,
    );

    return EduSessionRecord(
      sessionId: sessionId,
      displayTitle: displayTitle,
      description: description,
      subject: subject,
      files: List.unmodifiable(files),
      image: imagePreview,
      imageCount: imageCount,
      updatedAt: timestamp,
    );
  }

  /// Extracts a full [EduSessionRecord] from a session's loaded transcript [items],
  /// combining uploaded files, uploaded images (+ recognized first-XX-chars excerpt),
  /// latest whiteboard explanation, and a clear session description.
  static EduSessionRecord? fromChatItems({
    required String sessionId,
    required List<ChatItem> items,
    String? rawTitle,
    EduSessionRecord? existing,
    DateTime? now,
  }) {
    if (items.isEmpty) return existing;
    final timestamp = (now ?? DateTime.now()).toUtc().toIso8601String();

    final files = <EduSessionFileBadge>[];
    final seenFiles = <String>{};
    void addFile(String name, {int? bytes}) {
      final badge = EduSessionFileBadge.fromName(name, bytes: bytes);
      if (seenFiles.add(badge.name.toLowerCase())) {
        files.add(badge);
      }
    }

    ImageAttachment? firstImage;
    var imageCount = 0;
    String? firstUserText;
    String? firstImageUserText;
    String? subject;
    String? intakeMode;

    int? lastMessageSeq;
    for (final item in items) {
      if (item is AssistantChatItem && !item.streaming && !item.interrupted) {
        lastMessageSeq = item.seq ?? lastMessageSeq;
      }
      if (item is! UserChatItem) continue;
      lastMessageSeq = item.seq;
      if (item.sourceKind != 'user') continue;
      final trimmed = _stripAppNotes(item.text).trim();
      if (trimmed.startsWith('[白板实时上下文]') || trimmed.startsWith('[dsh-ui reply]')) continue;

      subject ??= _extractSubject(trimmed);
      intakeMode ??= _kIntakeModeRe.firstMatch(trimmed)?.group(1);

      for (final f in item.files) {
        if (_nonEmptyStr(f.name) case final name?) {
          addFile(name, bytes: f.bytes);
        }
      }
      for (final m in _kAttachedFileLineRe.allMatches(trimmed)) {
        final path = m.group(1)?.trim();
        if (path != null && path.isNotEmpty) addFile(path);
      }
      final mat = _kMaterialFieldRe.firstMatch(trimmed);
      if (mat != null) addFile(mat.group(1)!.trim());

      final cleanedBody = _cleanUserBody(trimmed);
      if (cleanedBody.isNotEmpty) {
        firstUserText ??= cleanedBody;
      }
      if (item.images.isNotEmpty) {
        imageCount += item.images.length;
        firstImage ??= item.images.first;
        if (firstImageUserText == null && cleanedBody.isNotEmpty) {
          firstImageUserText = cleanedBody;
        }
      }
    }

    // Locate latest whiteboard & concise assistant explanation text.
    EduBoardDoc? latestBoard;
    List<String> lastBoardSources = const [];
    String? assistantLead;
    for (var i = items.length - 1; i >= 0; i--) {
      final item = items[i];
      if (item is! AssistantChatItem) continue;
      final atCursor = !item.streaming && !item.interrupted && item.seq == lastMessageSeq;
      if ((latestBoard == null || atCursor) && item.text.contains('dsh-board')) {
        final closed = completedBoards(sessionId, item).toList();
        if (closed.isNotEmpty) {
          latestBoard ??= closed.last;
          if (atCursor) lastBoardSources = List.unmodifiable(closed.map(boardSourceDigest));
        } else if (latestBoard == null) {
          final snap = parseStreamingEduBoard(item.text, fallbackId: '${sessionId}_${item.key}');
          if (snap != null && snap.completedStepCount > 0) {
            latestBoard = snap.doc;
          }
        }
      }
      if (assistantLead == null) {
        final plain = _cleanAssistantSummary(item.text);
        if (plain.isNotEmpty) assistantLead = plain;
      }
    }
    subject ??= _nonEmptyStr(latestBoard?.subject);

    EduSessionBoardBadge? boardBadge;
    if (latestBoard != null) {
      boardBadge = EduSessionBoardBadge(
        boardId: latestBoard.id,
        title: latestBoard.title,
        subject: latestBoard.subject,
        stepCount: latestBoard.steps.length,
        inkCount: existing?.board?.boardId == latestBoard.id || existing?.board?.boardId == latestBoard.legacyId
            ? (existing?.board?.inkCount ?? 0)
            : 0,
        summary: _questionTitle(latestBoard),
      );
    }

    EduSessionImagePreview? imagePreview;
    if (firstImage != null) {
      final excerpt = _extractImageExcerpt(
        userText: firstImageUserText,
        boardTitle: latestBoard?.title,
        boardStepText: latestBoard == null ? null : _questionTitle(latestBoard),
        assistantSummary: latestBoard == null ? assistantLead : null,
        imageName: firstImage.name,
      );
      imagePreview = EduSessionImagePreview(
        attachmentId: _nonEmptyStr(firstImage.attachmentId),
        mediaType: firstImage.mediaType,
        name: _nonEmptyStr(firstImage.name),
        thumbnailPath: existing?.image?.thumbnailPath,
        excerpt: excerpt,
        width: firstImage.width,
        height: firstImage.height,
      );
    }

    final displayTitle = _deriveDisplayTitle(
      rawTitle: rawTitle,
      board: boardBadge,
      subject: subject,
      userBody: firstUserText,
      files: files,
      image: imagePreview,
    );

    final description = _deriveDescription(
      subject: subject,
      intakeMode: intakeMode,
      userBody: firstUserText,
      assistantSummary: assistantLead,
      files: files,
      image: imagePreview,
      imageCount: imageCount,
      board: boardBadge,
    );

    final fresh = EduSessionRecord(
      sessionId: sessionId,
      displayTitle: displayTitle,
      description: description,
      subject: subject,
      files: List.unmodifiable(files),
      image: imagePreview,
      imageCount: imageCount,
      board: boardBadge,
      lastMessageSeq: lastMessageSeq,
      lastBoardSources: lastBoardSources,
      updatedAt: timestamp,
    );

    return existing == null ? fresh : existing.mergeWith(fresh);
  }

  // The chat and drawer must agree on the row before and after delivery.
  // Only a committed, anonymous fence can refer to an older message-based ID.
  static Iterable<EduBoardDoc> completedBoards(String sessionId, AssistantChatItem item) => completedEduBoardFences(
    item.text,
    fallbackId: '${sessionId}_${item.key}',
    legacyFallbackId: item.rowKey == null || item.streaming ? null : '${sessionId}_${item.id}',
  );

  static String boardSourceDigest(EduBoardDoc doc) => sha256.convert(utf8.encode(encodeEduBoard(doc))).toString();

  /// Cold fallback enrichment from [SessionSummary] and optional linked [EduBoardSnapshot]
  /// when a conversation has not been opened yet on this device.
  static EduSessionRecord? fallbackFromSessionSummary(
    SessionSummary summary, {
    EduBoardSnapshot? latestBoard,
  }) {
    final rawTitle = _stripAppNotes(summary.title ?? '').trim();
    final files = <EduSessionFileBadge>[];
    final seenFiles = <String>{};
    void addFile(String name) {
      final badge = EduSessionFileBadge.fromName(name);
      if (seenFiles.add(badge.name.toLowerCase())) files.add(badge);
    }

    final mat = _kMaterialFieldRe.firstMatch(rawTitle);
    if (mat != null) {
      addFile(mat.group(1)!.trim());
    }
    for (final m in _kAttachedFileLineRe.allMatches(rawTitle)) {
      final path = m.group(1)?.trim();
      if (path != null && path.isNotEmpty) addFile(path);
    }
    if (files.isEmpty) {
      final inlineFile = _kInlineFileNameRe.firstMatch(rawTitle);
      if (inlineFile != null) {
        final candidate = inlineFile.group(1)!.trim();
        final kind = EduSessionAttachmentKind.fromExtension(_extension(candidate));
        if (kind != EduSessionAttachmentKind.image) {
          addFile(candidate);
        }
      }
    }

    final subject = _extractSubject(rawTitle) ?? _nonEmptyStr(latestBoard?.subject);
    final intakeMode = _kIntakeModeRe.firstMatch(rawTitle)?.group(1);

    EduSessionBoardBadge? boardBadge;
    if (latestBoard != null) {
      boardBadge = EduSessionBoardBadge(
        boardId: latestBoard.id,
        title: latestBoard.title,
        subject: latestBoard.subject,
        stepCount: latestBoard.stepCount,
        inkCount: latestBoard.inkStrokeCount,
      );
    }

    if (files.isEmpty && boardBadge == null && intakeMode == null) {
      return null;
    }

    final cleanedTitle = _cleanRawTitle(rawTitle) ?? boardBadge?.title ?? (files.isNotEmpty ? _stripExt(files.first.name) : null);
    final description = _deriveDescription(
      subject: subject,
      intakeMode: intakeMode,
      files: files,
      board: boardBadge,
    );

    return EduSessionRecord(
      sessionId: summary.sessionId,
      displayTitle: cleanedTitle,
      description: description,
      subject: subject,
      files: List.unmodifiable(files),
      board: boardBadge,
      updatedAt: summary.updatedAt.toUtc().toIso8601String(),
    );
  }

  static String? _cleanRawTitle(String? rawTitle) {
    if (rawTitle == null) return null;
    var text = _stripAppNotes(rawTitle).replaceAll('\r\n', '\n').trim();
    if (text.isEmpty) return null;
    text = text.replaceAll(_kAttachedFileLineRe, '').trim();
    text = text.replaceFirst(_kIntakeModeRe, '').trim();
    text = text.replaceFirst(RegExp(r'^科目\s*[:：]\s*\S+\s*'), '').trim();
    text = text.replaceFirstMapped(RegExp(r'^资料\s*[:：]\s*《([^》]+)》\s*'), (m) => '${m.group(1) ?? ''} ').trim();
    text = _cleanPlainText(text);
    if (text.isEmpty) return null;
    return _clip(text, titleMaxChars);
  }

  static bool _looksGenericTitle(String title) {
    final t = title.trim().toLowerCase();
    return t.isEmpty ||
        t == '未命名对话' ||
        t == '新对话' ||
        t == 'untitled' ||
        t == 'new chat' ||
        t == 'attached file' ||
        t == '图片' ||
        t == 'image';
  }

  static String? _extractSubject(String text) {
    final match = _kSubjectFieldRe.firstMatch(text);
    if (match == null) return null;
    final val = match.group(1)?.trim();
    if (val == null || val.isEmpty || val == '未分科') return null;
    return val;
  }

  static String _cleanUserBody(String raw) {
    var text = raw.replaceAll('\r\n', '\n').replaceAll(_kAttachedFileLineRe, '').trim();
    if (text.isEmpty) return '';
    // For structured intake prompts, jump straight to the actual question stem / excerpt line.
    if (_kIntakeModeRe.hasMatch(text)) {
      final lines = [
        for (final line in text.split('\n'))
          if (line.trim().isNotEmpty) line.trim(),
      ];
      for (final line in lines) {
        if (line.startsWith('【') ||
            line.startsWith('科目：') ||
            line.startsWith('资料：') ||
            line.startsWith('进度：') ||
            line.startsWith('来源：') ||
            line.startsWith('时间盒：') ||
            line.startsWith('节奏：') ||
            line.startsWith('要求：') ||
            line.startsWith('已收录页签：') ||
            line.startsWith('当前第 1 题') ||
            line.startsWith('精讲目标：') ||
            line.startsWith('精讲节选')) {
          continue;
        }
        final cleaned = _cleanPlainText(line);
        if (cleaned.length >= 4) return cleaned;
      }
    }
    return _cleanPlainText(text);
  }

  static String _cleanAssistantSummary(String raw) {
    final strippedFences = raw.replaceAll(_kFenceBlockRe, ' ').trim();
    if (strippedFences.isEmpty) return '';
    for (final rawLine in strippedFences.split('\n')) {
      var line = _cleanPlainText(rawLine);
      if (line.length < 4) continue;
      line = line.replaceFirst(_kAssistantLeadFillerRe, '').trim();
      if (line.length >= 4) return _clip(line, descriptionMaxChars);
    }
    return '';
  }

  static String? _extractImageExcerpt({
    String? userText,
    String? boardTitle,
    String? boardStepText,
    String? assistantSummary,
    String? imageName,
  }) {
    final cleanUser = userText == null ? '' : _cleanPlainText(userText);
    if (cleanUser.isNotEmpty && !_kGenericImagePromptRe.hasMatch(cleanUser)) {
      return _clip(cleanUser, imageExcerptMaxChars);
    }
    if (_nonEmptyStr(boardStepText) case final step? when step.length >= 4) {
      return _clip(step, imageExcerptMaxChars);
    }
    if (_nonEmptyStr(boardTitle) case final title?) {
      return _clip(title, imageExcerptMaxChars);
    }
    if (_nonEmptyStr(assistantSummary) case final summary? when summary.length >= 4) {
      return _clip(summary, imageExcerptMaxChars);
    }
    if (_nonEmptyStr(imageName) case final name?) {
      final stem = _stripExt(_basename(name));
      if (stem.isNotEmpty && !_isMachineImageName(stem)) {
        return _clip(stem, imageExcerptMaxChars);
      }
    }
    return '已上传题目图片';
  }

  static bool _isMachineImageName(String stem) => RegExp(
    r'^(?:img|image|photo|pic|screenshot|pxl|dsc|wechat|mmexport|scaled_image_picker)[-_0-9a-fA-F]*$',
    caseSensitive: false,
  ).hasMatch(stem.trim());

  static String? _deriveDisplayTitle({
    String? rawTitle,
    EduSessionBoardBadge? board,
    String? subject,
    String? userBody,
    List<EduSessionFileBadge> files = const [],
    EduSessionImagePreview? image,
  }) {
    final cleanedRaw = _cleanRawTitle(rawTitle);
    if (cleanedRaw != null && !_looksGenericTitle(cleanedRaw)) {
      return cleanedRaw;
    }
    if (board != null && board.title.trim().isNotEmpty) {
      return _clip(board.title.trim(), titleMaxChars);
    }
    if (files.isNotEmpty) {
      final stem = _stripExt(files.first.name);
      if (stem.isNotEmpty) return _clip(stem, titleMaxChars);
    }
    if (userBody != null && userBody.isNotEmpty && !_kGenericImagePromptRe.hasMatch(userBody)) {
      return _clip(userBody, titleMaxChars);
    }
    if (_nonEmptyStr(image?.excerpt) case final excerpt? when excerpt != '已上传题目图片') {
      return _clip(excerpt, titleMaxChars);
    }
    if (subject != null) return '$subject学习记录';
    return null;
  }

  static String? _deriveDescription({
    String? subject,
    String? intakeMode,
    String? userBody,
    String? assistantSummary,
    List<EduSessionFileBadge> files = const [],
    EduSessionImagePreview? image,
    int imageCount = 0,
    EduSessionBoardBadge? board,
  }) {
    final parts = <String>[];
    if (subject != null && subject.isNotEmpty) parts.add(subject);
    if (board != null) {
      final boardMeta = board.stepCount > 0 ? '白板 ${board.stepCount}步' : '白板讲解';
      parts.add(boardMeta);
      final boardDetail = _nonEmptyStr(board.summary) ?? _nonEmptyStr(board.title);
      if (boardDetail != null) {
        return _clip('${parts.join(' · ')}：$boardDetail', descriptionMaxChars);
      }
    }

    if (intakeMode != null) {
      parts.add(intakeMode);
    }
    if (files.isNotEmpty) {
      if (files.length > 1) {
        parts.add('共 ${files.length} 个文件');
      }
      final contextText = _nonEmptyStr(assistantSummary) ?? _nonEmptyStr(userBody);
      if (contextText != null) {
        final prefix = parts.isEmpty ? '' : '${parts.join(' · ')} · ';
        return _clip('$prefix$contextText', descriptionMaxChars);
      }
      if (parts.isNotEmpty) {
        return _clip('${parts.join(' · ')} · ${files.first.name}', descriptionMaxChars);
      }
      return _clip('已上传 ${files.first.badgeLabel} 文件：${files.first.name}', descriptionMaxChars);
    }

    if (image != null) {
      final imgPrefix = imageCount > 1 ? '已上传 $imageCount 张图片' : '图片讲解';
      if (parts.isNotEmpty) {
        final detail = _nonEmptyStr(assistantSummary) ?? _nonEmptyStr(image.excerpt);
        return _clip(
          detail == null ? '${parts.join(' · ')} · $imgPrefix' : '${parts.join(' · ')} · $detail',
          descriptionMaxChars,
        );
      }
      if (_nonEmptyStr(assistantSummary) case final summary?) {
        return _clip('$imgPrefix · $summary', descriptionMaxChars);
      }
      if (_nonEmptyStr(image.excerpt) case final excerpt? when excerpt != '已上传题目图片') {
        return _clip('$imgPrefix · $excerpt', descriptionMaxChars);
      }
      return imgPrefix;
    }

    final narrative = _nonEmptyStr(assistantSummary) ?? _nonEmptyStr(userBody);
    if (narrative != null) {
      final prefix = parts.isEmpty ? '' : '${parts.join(' · ')} · ';
      return _clip('$prefix$narrative', descriptionMaxChars);
    }
    return parts.isEmpty ? null : parts.join(' · ');
  }

  // Chat history carries no reveal progress. Only the opening problem is public.
  static String? _questionTitle(EduBoardDoc doc) {
    if (doc.steps.isEmpty || doc.steps.first.kind != EduStepKind.problem) return null;
    return _nonEmptyStr(_cleanPlainText(doc.steps.first.title));
  }
}

/// Atomic file-backed persistence for [EduSessionRecord] entries and compact
/// uploaded image thumbnails, partitioned per host key.
class EduSessionRecordStore {
  EduSessionRecordStore({
    Future<Directory> Function()? rootDir,
    int maxRecords = defaultMaxRecords,
    int maxThumbnailBytes = defaultMaxThumbnailBytes,
  }) : _rootDir = rootDir ?? _defaultRootDir,
       maxRecords = maxRecords < 1 ? 1 : maxRecords,
       maxThumbnailBytes = maxThumbnailBytes < 1024 ? 1024 : maxThumbnailBytes;

  static const int schemaVersion = 2;
  static const int defaultMaxRecords = 300;
  static const int defaultMaxThumbnailBytes = 2 * 1024 * 1024;
  static const String _thumbsDirName = 'thumbs';

  static final Map<String, Future<void>> _dirQueues = {};
  static int _writeNonce = 0;

  final Future<Directory> Function() _rootDir;
  final int maxRecords;
  final int maxThumbnailBytes;

  static Future<Directory> _defaultRootDir() async {
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}${Platform.pathSeparator}edu_session_records');
  }

  final _deleted = <(String, String)>{};

  bool wasDeleted(String hostKey, String sessionId) => _deleted.contains((hostKey, sessionId));

  Future<Map<String, EduSessionRecord>> loadAll(String hostKey) =>
      _serialized((root) async => Map.unmodifiable(await _readRecords(root, hostKey)));

  Future<Map<String, EduSessionRecord>> _readRecords(Directory root, String hostKey) async {
    final out = <String, EduSessionRecord>{};
    final file = _indexFile(root, hostKey);
    if (!await file.exists()) return out;
    final Object? decoded;
    try {
      decoded = jsonDecode(await file.readAsString());
    } on FormatException {
      return out;
    }
    if (decoded is! Map || decoded['records'] is! List) return out;
    // Early previews could contain unrevealed answers and original image bytes.
    if (decoded['version'] != schemaVersion) {
      if (decoded['version'] == 1) {
        for (final item in decoded['records'] as List) {
          if (item is Map && item['sessionId'] is String) {
            await _deleteThumbnails(root, hostKey, item['sessionId'] as String);
          }
        }
        await file.delete();
      }
      return out;
    }
    for (final item in decoded['records'] as List) {
      final rec = EduSessionRecord.fromJson(item);
      if (rec != null) out[rec.sessionId] = rec;
    }
    return out;
  }

  Future<void> removeSession(String hostKey, String sessionId) {
    _deleted.add((hostKey, sessionId));
    return _serialized((root) async {
      final map = await _readRecords(root, hostKey);
      if (map.remove(sessionId) != null) {
        final file = _indexFile(root, hostKey);
        await _atomicWriteJson(file, {
          'version': schemaVersion,
          'records': [for (final record in map.values) record.toJson()],
        });
      }
      await _deleteThumbnails(root, hostKey, sessionId);
    });
  }

  static String _thumbName(String hostKey, String sessionId) {
    final digest = sha256.convert(utf8.encode('$hostKey::$sessionId')).toString().substring(0, 20);
    return 'thumb_$digest';
  }

  // Derive paths from the owner, never from an index field.
  Future<void> _deleteThumbnails(Directory root, String hostKey, String sessionId) async {
    final prefix = '${root.path}${Platform.pathSeparator}$_thumbsDirName${Platform.pathSeparator}${_thumbName(hostKey, sessionId)}';
    for (final ext in const ['png', 'webp', 'gif', 'jpg']) {
      final file = File('$prefix.$ext');
      if (await file.exists()) await file.delete();
    }
  }

  /// Persists a compact image thumbnail for [sessionId] and returns its absolute
  /// file path, or null if [bytes] is empty or exceeds [maxThumbnailBytes].
  Future<String?> saveThumbnail({
    required String hostKey,
    required String sessionId,
    required Uint8List bytes,
    String? mediaType,
  }) => _serialized((root) async {
    if (wasDeleted(hostKey, sessionId) || bytes.isEmpty || bytes.length > maxThumbnailBytes) return null;
    final thumbsDir = Directory('${root.path}${Platform.pathSeparator}$_thumbsDirName');
    await thumbsDir.create(recursive: true);
    final ext = switch (mediaType?.toLowerCase()) {
      'image/png' => 'png',
      'image/webp' => 'webp',
      'image/gif' => 'gif',
      _ => 'jpg',
    };
    final target = File('${thumbsDir.path}${Platform.pathSeparator}${_thumbName(hostKey, sessionId)}.$ext');
    final nonce = '${DateTime.now().microsecondsSinceEpoch}_${_writeNonce++}';
    final tmp = File('${target.path}.$nonce.tmp');
    try {
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(target.path);
      return target.path;
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      return null;
    }
  });

  Future<EduSessionRecord> upsert(String hostKey, EduSessionRecord record) => _serialized((root) async {
    if (wasDeleted(hostKey, record.sessionId)) return record;
    final file = _indexFile(root, hostKey);
    final map = await _readRecords(root, hostKey);
    final existing = map[record.sessionId];
    final merged = existing == null ? record : existing.mergeWith(record);
    map[merged.sessionId] = merged;

    final sorted = map.values.toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final evicted = <EduSessionRecord>[];
    if (sorted.length > maxRecords) {
      evicted.addAll(sorted.sublist(maxRecords));
      sorted.removeRange(maxRecords, sorted.length);
    }

    await _atomicWriteJson(file, {
      'version': schemaVersion,
      'records': [for (final r in sorted) r.toJson()],
    });

    for (final old in evicted) {
      await _deleteThumbnails(root, hostKey, old.sessionId);
    }
    return merged;
  });

  File _indexFile(Directory root, String hostKey) {
    final safeHost = sha256.convert(utf8.encode(hostKey)).toString().substring(0, 16);
    return File('${root.path}${Platform.pathSeparator}index_$safeHost.json');
  }

  Future<void> _atomicWriteJson(File target, Map<String, Object?> payload) async {
    await target.parent.create(recursive: true);
    final nonce = '${DateTime.now().microsecondsSinceEpoch}_${_writeNonce++}';
    final tmp = File('${target.path}.$nonce.tmp');
    try {
      await tmp.writeAsString(jsonEncode(payload), flush: true);
      await tmp.rename(target.path);
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      rethrow;
    }
  }

  Future<T> _serialized<T>(Future<T> Function(Directory root) action) async {
    final root = await _rootDir();
    final key = root.absolute.uri.normalizePath().toFilePath();
    final prev = _dirQueues[key] ?? Future<void>.value();
    final done = Completer<void>();
    final nextTail = done.future;
    _dirQueues[key] = nextTail;
    try {
      await prev;
      return await action(root);
    } finally {
      if (!done.isCompleted) done.complete();
      if (identical(_dirQueues[key], nextTail)) {
        _dirQueues.remove(key);
      }
    }
  }
}

String? _preferBetterExcerpt(String? oldExcerpt, String? nextExcerpt) {
  final oldClean = _nonEmptyStr(oldExcerpt);
  final nextClean = _nonEmptyStr(nextExcerpt);
  if (nextClean == null) return oldClean;
  if (oldClean == null) return nextClean;
  if (nextClean == '已上传题目图片' && oldClean != '已上传题目图片') return oldClean;
  return nextClean;
}

String _basename(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  return trimmed.split(RegExp(r'[/\\]')).last.trim();
}

String? _extension(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot >= name.length - 1) return null;
  final ext = name.substring(dot + 1).trim();
  if (ext.isEmpty || ext.length > 6 || !RegExp(r'^[A-Za-z0-9]+$').hasMatch(ext)) return null;
  return ext.toLowerCase();
}

String _stripExt(String name) {
  final ext = _extension(name);
  if (ext == null) return name;
  return name.substring(0, name.length - ext.length - 1).trim();
}

String _cleanPlainText(String raw) => raw
    .replaceAll(r'$$', ' ')
    .replaceAll(r'$', '')
    .replaceAll(RegExp(r'\\[a-zA-Z]+'), ' ')
    .replaceAll(RegExp(r'[`*_#>{}\[\]]+'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

String _clip(String text, int maxChars) {
  final trimmed = text.trim();
  if (trimmed.length <= maxChars) return trimmed;
  return '${trimmed.substring(0, maxChars).trimRight()}…';
}

String? _nonEmptyStr(Object? v) {
  if (v is! String) return null;
  final trimmed = v.trim();
  return trimmed.isEmpty ? null : trimmed;
}

int _nonNegInt(Object? v) {
  if (v is int) return v < 0 ? 0 : v;
  if (v is num && v.isFinite) {
    final r = v.round();
    return r < 0 ? 0 : r;
  }
  return 0;
}

bool _listEq<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
