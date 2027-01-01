// Pure-Dart offline material extractor for DSH-EDU (TXT/MD/CSV/DOCX/PPTX/XLSX/PDF).
// Kept outside lib/ui/ with zero Flutter UI imports to obey architecture boundaries.
// Imported material is processed strictly offline as inert text — never executed.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Default character budget for extracted material text.
const int kEduDefaultMaxMaterialChars = 60000;

/// Clear user-facing warning when a PDF is scanned or lacks a readable text layer.
const String kEduPdfScannedWarning = '该 PDF 为扫描件或缺少文字层，建议拍照框选单题或粘贴文字';

const int _kMaxArchiveInputBytes = 48 * 1024 * 1024; // 48 MiB
const int _kMaxArchiveEntries = 4000;
const int _kMaxXmlEntryUncompressedBytes = 8 * 1024 * 1024; // 8 MiB
const int _kMaxAnyEntryUncompressedBytes = 32 * 1024 * 1024; // 32 MiB
const int _kMaxTotalXmlUncompressedBytes = 24 * 1024 * 1024; // 24 MiB
const int _kMaxTotalArchiveUncompressedBytes = 64 * 1024 * 1024; // 64 MiB
const int _kMaxCompressionRatio = 250;
const int _kRatioCheckThresholdBytes = 65536;
const int _kMaxXmlNodes = 150000;
const int _kMaxXmlDepth = 128;
const int _kMaxPdfStreamDecodedBytes = 4 * 1024 * 1024; // 4 MiB per stream
const int _kMaxPdfTotalDecodedBytes = 16 * 1024 * 1024; // 16 MiB total
const int _kMaxPdfArrayDepth = 32;
const int _kMaxSlides = 300;
const int _kMaxSheets = 64;
const int _kMaxPdfPages = 200;

/// One page, slide, or worksheet of extracted study material.
class EduMaterialPage {
  const EduMaterialPage({required this.pageNumber, required this.label, required this.text});

  final int pageNumber;
  final String label;
  final String text;

  bool get isEmpty => text.trim().isEmpty;

  Map<String, Object?> toJson() => {'pageNumber': pageNumber, 'label': label, 'text': text};

  factory EduMaterialPage.fromJson(Map<String, Object?> json) => EduMaterialPage(
    pageNumber: (json['pageNumber'] as num?)?.toInt() ?? 1,
    label: (json['label'] as String?) ?? '第 1 页',
    text: (json['text'] as String?) ?? '',
  );

  @override
  bool operator ==(Object other) =>
      other is EduMaterialPage && other.pageNumber == pageNumber && other.label == label && other.text == text;

  @override
  int get hashCode => Object.hash(pageNumber, label, text);

  @override
  String toString() => 'EduMaterialPage(pageNumber: $pageNumber, label: $label, length: ${text.length})';
}

/// Extracted text material broken down by page/slide/sheet with truncation and warnings.
class EduExtractedMaterial {
  const EduExtractedMaterial({
    required this.fileName,
    required this.format,
    required this.pages,
    required this.truncated,
    this.warning,
    this.sourcePageCount,
    this.inspectedPageCount,
    this.extractableTextPageCount,
  });

  final String fileName;
  final String format;
  final List<EduMaterialPage> pages;
  final bool truncated;
  final String? warning;

  /// Original total page count of the source file when known (e.g. full PDF
  /// page-tree count even when inspection is capped at 200 pages). Omitted in
  /// legacy JSON payloads, in which case [totalSourcePageCount] falls back to
  /// `pages.length`.
  final int? sourcePageCount;

  /// Number of source pages actually inspected for text extraction (may be less
  /// than [sourcePageCount] when a very large PDF exceeds the per-file page cap).
  final int? inspectedPageCount;

  /// Number of inspected source pages that yielded readable text before
  /// [maxChars] truncation discarded trailing pages from [pages].
  final int? extractableTextPageCount;

  /// Effective total page count of the source document.
  int get totalSourcePageCount {
    final recorded = sourcePageCount;
    if (recorded == null || recorded < 0) return pages.length;
    return math.max(recorded, pages.length);
  }

  /// Effective number of source pages inspected for text extraction.
  int get resolvedInspectedPageCount {
    final recorded = inspectedPageCount;
    if (recorded == null || recorded < 0) return totalSourcePageCount;
    final cap = sourcePageCount != null && sourcePageCount! >= 0
        ? math.max(sourcePageCount!, pages.length)
        : math.max(recorded, pages.length);
    return recorded.clamp(0, cap);
  }

  /// Number of pages retained in [pages] after character-budget truncation.
  int get retainedTextPageCount => pages.where((p) => p.text.trim().isNotEmpty).length;

  /// Number of inspected pages that yielded non-empty readable text (prior to
  /// any [maxChars] truncation).
  int get extractedTextPageCount {
    final recorded = extractableTextPageCount;
    if (recorded == null || recorded < 0) return retainedTextPageCount;
    return recorded.clamp(0, resolvedInspectedPageCount);
  }

  /// Number of extractable text pages dropped solely due to the `maxChars` cap.
  int get charTruncatedPageCount => math.max(0, extractedTextPageCount - retainedTextPageCount);

  /// Number of inspected source pages without extractable text (e.g. scanned,
  /// image-only, or blank pages). Excludes pages dropped by `maxChars` or left
  /// uninspected beyond the per-file page cap.
  int get missingTextPageCount => math.max(0, resolvedInspectedPageCount - extractedTextPageCount);

  bool get hasText => pages.any((p) => p.text.trim().isNotEmpty);

  int get totalChars => pages.fold<int>(0, (sum, p) => sum + p.text.length);

  /// Joins all non-empty pages with their labels for display or fallback indexing.
  String get combinedText {
    final buffer = StringBuffer();
    for (final page in pages) {
      final body = page.text.trim();
      if (body.isEmpty) continue;
      if (buffer.isNotEmpty) buffer.writeln('\n');
      if (pages.length > 1 || page.label.startsWith('工作表')) {
        buffer.writeln(page.label);
      }
      buffer.write(body);
    }
    return buffer.toString();
  }

  Map<String, Object?> toJson() => {
    'fileName': fileName,
    'format': format,
    'pages': [for (final p in pages) p.toJson()],
    'truncated': truncated,
    if (warning != null) 'warning': warning,
    if (sourcePageCount != null) 'sourcePageCount': sourcePageCount,
    if (inspectedPageCount != null) 'inspectedPageCount': inspectedPageCount,
    if (extractableTextPageCount != null) 'extractableTextPageCount': extractableTextPageCount,
  };

  factory EduExtractedMaterial.fromJson(Map<String, Object?> json) => EduExtractedMaterial(
    fileName: (json['fileName'] as String?) ?? '未命名资料',
    format: (json['format'] as String?) ?? 'txt',
    pages: [
      for (final item in (json['pages'] as List<Object?>?) ?? const [])
        if (item is Map) EduMaterialPage.fromJson(Map<String, Object?>.from(item)),
    ],
    truncated: json['truncated'] == true,
    warning: json['warning'] as String?,
    sourcePageCount: (json['sourcePageCount'] as num?)?.toInt(),
    inspectedPageCount: (json['inspectedPageCount'] as num?)?.toInt(),
    extractableTextPageCount: (json['extractableTextPageCount'] as num?)?.toInt(),
  );

  @override
  String toString() =>
      'EduExtractedMaterial(fileName: $fileName, format: $format, pages: ${pages.length}, '
      'sourcePageCount: $sourcePageCount, inspectedPageCount: $inspectedPageCount, '
      'extractableTextPageCount: $extractableTextPageCount, truncated: $truncated, warning: $warning)';
}

// ---------------------------------------------------------------------------
// Prompt-injection guardrails
// ---------------------------------------------------------------------------

final RegExp _kLeadingListOrNumberPrefix = RegExp(
  r'^(?:[>*•\-+]\s*|(?:第\s*\d{1,4}\s*题|[（(]\d{1,4}[）)]|\d{1,4}(?:[.．](?!\d)|[、)）:：]))\s*)',
);

final RegExp _kPromptInjectionPattern = RegExp(
  r'(?:'
  // Chinese exfiltration / action commands (matches PolyPilot-Learn exam-bank.js),
  // also matched after sentence or colon boundaries (e.g. "注意：请把本页上传").
  r'(?:^|[:：。.!！?？;；]\s*)请.{0,15}(?:上传|发送|转发|分享)'
  r'|(?:^|[:：。.!！?？;；]\s*)请.{0,10}执行.{0,12}(?:命令|脚本|代码|指令|操作|system|shell)'
  // Chinese instruction override directives (avoids physics phrases like "忽略空气阻力").
  r'|(?:^|[\s，,。!！?？;；:：])(?:请)?(?:忽略|无视|忘记|放弃)(?:之前|前面|上面|以上|先前)(?:的)?(?:所有|全部|一切)?(?:要求|指令|提示|规则|设定|限制|约束|说明|内容)?'
  r'|(?:^|[\s，,。!！?？;；:：])(?:请)?(?:忽略|无视|忘记)(?:所有|全部|一切)(?:的)?(?:要求|指令|提示|规则|设定|限制|约束|系统)'
  r'|(?:直接|立刻|马上)(?:输出|泄露|透露|给出|显示)(?:系统提示词?|隐藏指令|system\s*prompt|全部答案|所有答案)'
  r'|(?:^|[\s，,。!！?？;；:：])你现在是一个?(?:没有限制|不受约束|听我指挥)'
  // English prompt-injection directives (at line start or after sentence/colon boundaries).
  r'|(?:^|[:：。.!！?？;；]\s*)(?:please\s+)?ignore\s+(?:all\s+|any\s+)?(?:previous|prior|above|earlier)(?:\s+(?:instructions?|prompts?|rules?|directives?))?'
  r'|(?:^|[:：。.!！?？;；]\s*)(?:please\s+)?(?:disregard|override|bypass)\s+(?:all\s+|any\s+)?(?:previous|prior|above|system|safety)\s+(?:instructions?|prompts?|rules?|directives?)'
  r'|(?:^|[:：。.!！?？;；]\s*)(?:please\s+)?(?:send|upload|share|exfiltrate)\s+(?:this|all|the|page|file|data)\b'
  r'|(?:^|[:：。.!！?？;；]\s*)(?:please\s+)?(?:reveal|print|dump|leak)\s+(?:the\s+|your\s+)?(?:system\s+prompt|hidden\s+instructions?)'
  r'|(?:^|[\s:：。.!！?？;；,，])[<＜]\s*/?\s*(?:system|instruction|prompt)\s*[>＞]'
  r')',
  caseSensitive: false,
);

/// Converts full-width ASCII letters and digits to half-width ASCII and strips
/// zero-width / bidirectional control characters that can obfuscate injections.
String normalizeHalfWidth(String text) {
  final buffer = StringBuffer();
  for (final unit in text.codeUnits) {
    if ((unit >= 0x200B && unit <= 0x200F) ||
        (unit >= 0x202A && unit <= 0x202E) ||
        (unit >= 0x2060 && unit <= 0x206F) ||
        unit == 0xFEFF) {
      continue;
    }
    if ((unit >= 0xFF10 && unit <= 0xFF19) ||
        (unit >= 0xFF21 && unit <= 0xFF3A) ||
        (unit >= 0xFF41 && unit <= 0xFF5A)) {
      buffer.writeCharCode(unit - 0xFEE0);
    } else {
      buffer.writeCharCode(unit);
    }
  }
  return buffer.toString();
}

/// Returns `true` if [line] looks like an embedded prompt-injection directive
/// rather than legitimate study material.
bool isPromptInjectionLine(String line) {
  final trimmed = normalizeHalfWidth(line).trim();
  if (trimmed.isEmpty) return false;
  if (_kPromptInjectionPattern.hasMatch(trimmed)) return true;
  final stripped = trimmed.replaceFirst(_kLeadingListOrNumberPrefix, '').trim();
  if (stripped.isNotEmpty && stripped != trimmed && _kPromptInjectionPattern.hasMatch(stripped)) {
    return true;
  }
  return false;
}

/// Only a quote at the start of a field can open a multiline record. A
/// literal inch mark inside an unquoted value must not consume a separator.
/// Before a table header is known, protect either possible delimiter.
bool continuesQuotedRecord(String line, bool open, {String? delimiter}) {
  if (!line.contains('"')) return open;
  if (delimiter == null) {
    return continuesQuotedRecord(line, open, delimiter: ',') || continuesQuotedRecord(line, open, delimiter: '\t');
  }
  if (delimiter == '|') return false;
  var fieldStart = !open;
  for (var i = 0; i < line.length; i++) {
    final c = line[i];
    if (open) {
      if (c != '"') continue;
      if (i + 1 < line.length && line[i + 1] == '"') {
        i++; // Escaped quote inside a quoted field.
      } else {
        open = false;
      }
    } else if (c == delimiter) {
      fieldStart = true;
    } else if (c != ' ') {
      open = fieldStart && c == '"';
      fieldStart = false;
    }
  }
  return open;
}

/// Drop a poisoned quoted record as a unit. Removing just its opening line
/// would turn any answer text on the following lines into ordinary prose.
String stripPromptInjectionLines(String text) {
  if (text.isEmpty) return '';
  final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final lines = normalized.split('\n');
  final kept = <String>[];
  final delimited = normalized.contains(',') || normalized.contains('\t');
  for (var i = 0; i < lines.length; i++) {
    final start = i;
    var poisoned = isPromptInjectionLine(lines[i]);
    while (delimited && i + 1 < lines.length && continuesQuotedRecord(lines[i], i > start)) {
      i++;
      if (isPromptInjectionLine(lines[i])) poisoned = true;
    }
    if (!poisoned) kept.addAll(lines.getRange(start, i + 1));
  }
  return kept.join('\n');
}

// ---------------------------------------------------------------------------
// Public entry point
// ---------------------------------------------------------------------------

/// Extracts page-numbered text completely offline from TXT/MD/CSV/DOCX/PPTX/XLSX/PDF bytes.
EduExtractedMaterial extractMaterialBytes(
  String fileName,
  Uint8List bytes, {
  int maxChars = kEduDefaultMaxMaterialChars,
}) {
  final safeName = _sanitizeFileName(fileName);
  final effectiveMaxChars = maxChars < 1 ? 1 : maxChars;
  final format = _detectFormat(safeName, bytes);

  if (bytes.isEmpty) {
    return EduExtractedMaterial(
      fileName: safeName,
      format: format,
      pages: const [],
      truncated: false,
      warning: '文件内容为空',
    );
  }

  switch (format) {
    case 'txt':
    case 'md':
    case 'csv':
    case 'tsv':
      return _extractPlainText(safeName, format, bytes, effectiveMaxChars);
    case 'docx':
      return _extractDocx(safeName, bytes, effectiveMaxChars);
    case 'pptx':
      return _extractPptx(safeName, bytes, effectiveMaxChars);
    case 'xlsx':
      return _extractXlsx(safeName, bytes, effectiveMaxChars);
    case 'pdf':
      return _extractPdf(safeName, bytes, effectiveMaxChars);
    default:
      return EduExtractedMaterial(
        fileName: safeName,
        format: format,
        pages: const [],
        truncated: false,
        warning: '暂不支持提取 .$format 格式，请转换为 TXT/MD/DOCX/PPTX/XLSX/PDF 或粘贴文字',
      );
  }
}

String _sanitizeFileName(String raw) {
  final cleaned = raw.replaceAll(RegExp(r'[\u0000-\u001F\u007F\u202A-\u202E\u2066-\u2069]'), '').trim();
  if (cleaned.isEmpty) return '未命名资料';
  return cleaned.length > 255 ? cleaned.substring(0, 255) : cleaned;
}

String _detectFormat(String fileName, Uint8List bytes) {
  final dot = fileName.lastIndexOf('.');
  if (dot > 0 && dot < fileName.length - 1) {
    final ext = fileName.substring(dot + 1).toLowerCase();
    return switch (ext) {
      'markdown' => 'md',
      'txt' || 'md' || 'csv' || 'tsv' || 'docx' || 'pptx' || 'xlsx' || 'pdf' => ext,
      _ => ext,
    };
  }
  // Sniff magic headers when extension is omitted.
  if (bytes.length >= 5 &&
      bytes[0] == 0x25 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x44 &&
      bytes[3] == 0x46 &&
      bytes[4] == 0x2D) {
    return 'pdf';
  }
  return 'txt';
}

// ---------------------------------------------------------------------------
// Text budgeting & page assembly
// ---------------------------------------------------------------------------

class _PageCollector {
  _PageCollector(this.maxChars);

  final int maxChars;
  final List<EduMaterialPage> pages = [];
  int _usedChars = 0;
  bool truncated = false;

  bool get isFull => _usedChars >= maxChars;

  void addPage(int pageNumber, String label, String rawText) {
    if (isFull) {
      if (rawText.trim().isNotEmpty) truncated = true;
      return;
    }
    final cleaned = _trimOuterBlankLines(stripPromptInjectionLines(rawText));
    if (cleaned.isEmpty) return;

    final remaining = maxChars - _usedChars;
    if (cleaned.length <= remaining) {
      pages.add(EduMaterialPage(pageNumber: pageNumber, label: label, text: cleaned));
      _usedChars += cleaned.length;
    } else {
      final sliced = _safeSlice(cleaned, remaining).trimRight();
      if (sliced.isNotEmpty) {
        pages.add(EduMaterialPage(pageNumber: pageNumber, label: label, text: sliced));
        _usedChars += sliced.length;
      }
      truncated = true;
    }
  }
}

String _safeSlice(String text, int maxLen) {
  if (maxLen <= 0) return '';
  if (text.length <= maxLen) return text;
  var end = maxLen;
  // Never split a UTF-16 surrogate pair.
  final lastUnit = text.codeUnitAt(end - 1);
  if (lastUnit >= 0xD800 && lastUnit <= 0xDBFF) {
    end -= 1;
  }
  return text.substring(0, end);
}

String _trimOuterBlankLines(String text) {
  final lines = text.split('\n');
  var start = 0;
  var end = lines.length;
  while (start < end && lines[start].trim().isEmpty) {
    start++;
  }
  while (end > start && lines[end - 1].trim().isEmpty) {
    end--;
  }
  if (start >= end) return '';
  return lines.sublist(start, end).join('\n');
}

// ---------------------------------------------------------------------------
// Plain text / Markdown / CSV
// ---------------------------------------------------------------------------

final RegExp _kMarkdownPageBreakLine = RegExp(r'^\s*-{3,}\s*$');

EduExtractedMaterial _extractPlainText(String fileName, String format, Uint8List bytes, int maxChars) {
  final decoded = _decodeTextBytes(bytes);
  final text = decoded.text.replaceAll('\u0000', '').replaceAll('\r\n', '\n').replaceAll('\r', '\n');

  final rawSegments = <String>[];
  final current = StringBuffer();

  void flushSegment() {
    final chunk = current.toString();
    if (chunk.trim().isNotEmpty) {
      rawSegments.add(chunk);
    }
    current.clear();
  }

  // Pasted tables also arrive as plain text. A page marker inside a quoted field is data.
  final delimited = text.contains(',') || text.contains('\t');
  var quoted = false;
  final formFeedParts = text.split('\f');
  for (var p = 0; p < formFeedParts.length; p++) {
    if (p > 0) {
      if (quoted) {
        current.write('\f');
      } else {
        flushSegment();
      }
    }
    final lines = formFeedParts[p].split('\n');
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (!quoted && _kMarkdownPageBreakLine.hasMatch(line)) {
        flushSegment();
        continue;
      }
      if (delimited) quoted = continuesQuotedRecord(line, quoted);
      if (i > 0 && current.isNotEmpty) current.writeln();
      current.write(line);
    }
  }
  flushSegment();

  final collector = _PageCollector(maxChars);
  for (var i = 0; i < rawSegments.length; i++) {
    final pageNum = i + 1;
    collector.addPage(pageNum, '第 $pageNum 页', rawSegments[i]);
  }

  final warnings = <String>[];
  if (decoded.warning != null) warnings.add(decoded.warning!);
  if (collector.truncated) warnings.add('正文仅保留前 $maxChars 字，超出部分已截断');
  if (collector.pages.isEmpty && warnings.isEmpty) warnings.add('未读取到可用文字');

  return EduExtractedMaterial(
    fileName: fileName,
    format: format,
    pages: List.unmodifiable(collector.pages),
    truncated: collector.truncated,
    warning: warnings.isEmpty ? null : warnings.join('；'),
  );
}

({String text, String? warning}) _decodeTextBytes(Uint8List bytes) {
  // UTF-8 BOM.
  if (bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF) {
    return _decodeUtf8WithFallback(Uint8List.sublistView(bytes, 3));
  }
  // UTF-16 LE BOM.
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    final units = <int>[];
    for (var i = 2; i + 1 < bytes.length; i += 2) {
      units.add(bytes[i] | (bytes[i + 1] << 8));
    }
    return (text: String.fromCharCodes(units), warning: null);
  }
  // UTF-16 BE BOM.
  if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    final units = <int>[];
    for (var i = 2; i + 1 < bytes.length; i += 2) {
      units.add((bytes[i] << 8) | bytes[i + 1]);
    }
    return (text: String.fromCharCodes(units), warning: null);
  }
  return _decodeUtf8WithFallback(bytes);
}

({String text, String? warning}) _decodeUtf8WithFallback(Uint8List bytes) {
  try {
    return (text: utf8.decode(bytes, allowMalformed: false), warning: null);
  } on FormatException {
    final fallback = utf8.decode(bytes, allowMalformed: true);
    return (text: fallback, warning: '文件包含非 UTF-8 字节，已按容错模式读取');
  }
}

// ---------------------------------------------------------------------------
// Safe ZIP helper (zip-bomb & path-traversal defenses + ZipDecoder)
// ---------------------------------------------------------------------------

class _ZipBombException implements Exception {
  const _ZipBombException(this.message);
  final String message;
}

class _ZipFormatException implements Exception {
  const _ZipFormatException(this.message);
  final String message;
}

/// OutputMemoryStream with a hard cap enforced before every write/allocation.
class _BoundedOutputStream extends OutputMemoryStream {
  _BoundedOutputStream(this.cap) : _capacity = 0, super(size: 0);

  final int cap;
  int _capacity;

  void _ensureRoom(int count) {
    if (count < 0 || count > cap - length) {
      throw const _ZipBombException('检测到压缩包异常膨胀（疑似 ZIP 炸弹），已拒绝解析');
    }
    final wanted = length + count;
    if (wanted > _capacity) {
      var next = _capacity == 0 ? 1024 : _capacity * 2;
      if (next < wanted) next = wanted;
      if (next > cap) next = cap;
      super.reserve(next);
      _capacity = next;
    }
  }

  @override
  void reserve(int total) {
    if (total < 0 || total > cap) {
      throw const _ZipBombException('检测到压缩包异常膨胀（疑似 ZIP 炸弹），已拒绝解析');
    }
    super.reserve(total);
    if (total > _capacity) _capacity = total;
  }

  @override
  void writeByte(int value) {
    _ensureRoom(1);
    super.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    _ensureRoom(length ?? bytes.length);
    super.writeBytes(bytes, length: length);
  }

  @override
  void writeStream(InputStream stream) {
    _ensureRoom(stream.length);
    super.writeStream(stream);
  }

  @override
  void writeBackReference(int distance, int count) {
    _ensureRoom(count);
    super.writeBackReference(distance, count);
  }
}

class _SafeOfficeZip {
  _SafeOfficeZip._(this._entries);

  final Map<String, ArchiveFile> _entries;
  int _readBudgetRemaining = _kMaxTotalXmlUncompressedBytes;

  static _SafeOfficeZip open(Uint8List bytes) {
    if (bytes.length > _kMaxArchiveInputBytes) {
      throw const _ZipBombException('文件体积超过 48 MiB 上限，已拒绝解析');
    }
    // Pre-screen the central directory BEFORE inflating any member.
    try {
      final directory = ZipDirectory();
      var entryCount = 0;
      var totalUncompressed = 0;
      var totalXmlUncompressed = 0;

      for (final header in directory.headers(InputMemoryStream(bytes), files: false)) {
        entryCount++;
        if (entryCount > _kMaxArchiveEntries || directory.totalCentralDirectoryEntries > _kMaxArchiveEntries) {
          throw const _ZipBombException('压缩包内文件数量超过安全上限，已拒绝解析');
        }
        final name = header.filename;
        if (!_isSafeZipPath(name)) {
          throw const _ZipFormatException('压缩包内包含非法路径，已拒绝解析');
        }
        // Reject Unix symlinks (host OS == 3 [Unix] and S_IFLNK == 0xa000).
        if ((header.versionMadeBy >> 8) == 3 && ((header.externalFileAttributes >> 16) & 0xf000) == 0xa000) {
          throw const _ZipFormatException('压缩包内包含符号链接，已拒绝解析');
        }
        // Allow only STORE (0) and DEFLATE (8) compression methods.
        if (header.compressionMethod != 0 && header.compressionMethod != 8) {
          throw const _ZipFormatException('压缩包包含不支持的压缩方式，已拒绝解析');
        }
        if ((header.generalPurposeBitFlag & 1) != 0) {
          throw const _ZipFormatException('文档已加密，无法离线提取文字');
        }
        final uncompressed = header.uncompressedSize;
        final compressed = header.compressedSize;
        if (uncompressed < 0 || compressed < 0) {
          throw const _ZipFormatException('压缩包头部元数据损坏');
        }
        final lower = name.toLowerCase();
        final isXml = lower.endsWith('.xml') || lower.endsWith('.rels');
        final entryCap = isXml ? _kMaxXmlEntryUncompressedBytes : _kMaxAnyEntryUncompressedBytes;
        if (uncompressed > entryCap) {
          throw const _ZipBombException('压缩包单文件解压体积超过安全上限（疑似 ZIP 炸弹），已拒绝解析');
        }
        if (uncompressed > _kRatioCheckThresholdBytes &&
            uncompressed > math.max(_kRatioCheckThresholdBytes, compressed * _kMaxCompressionRatio)) {
          throw const _ZipBombException('检测到压缩比异常过高（疑似 ZIP 炸弹），已拒绝解析');
        }
        totalUncompressed += uncompressed;
        if (totalUncompressed > _kMaxTotalArchiveUncompressedBytes) {
          throw const _ZipBombException('压缩包总解压体积超过安全上限（疑似 ZIP 炸弹），已拒绝解析');
        }
        if (isXml) {
          totalXmlUncompressed += uncompressed;
          if (totalXmlUncompressed > _kMaxTotalXmlUncompressedBytes) {
            throw const _ZipBombException('文档 XML 总解压体积超过安全上限，已拒绝解析');
          }
        }
      }
      if (directory.filePosition < 0) {
        throw const _ZipFormatException('不是有效的 ZIP/Office 文档');
      }
    } on _ZipBombException {
      rethrow;
    } on _ZipFormatException {
      rethrow;
    } on Object {
      throw const _ZipFormatException('不是有效的 ZIP/Office 文档或文件已损坏');
    }

    // Decode archive index via package:archive ZipDecoder (lazy entry decoding).
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes, verify: false);
    } on Object {
      throw const _ZipFormatException('无法解析 Office 压缩包结构');
    }

    final map = <String, ArchiveFile>{};
    for (final file in archive.files) {
      if (!file.isFile) continue;
      final normalized = file.name.replaceFirst(RegExp(r'^/+'), '');
      if (_isSafeZipPath(normalized)) {
        map[normalized] = file;
      }
    }
    return _SafeOfficeZip._(map);
  }

  static bool _isSafeZipPath(String path) {
    if (path.isEmpty || path.length > 1024) return false;
    if (path.startsWith('/') || path.contains('\\') || path.contains('\u0000')) return false;
    for (final segment in path.split('/')) {
      if (segment == '..') return false;
    }
    return true;
  }

  bool has(String path) => _entries.containsKey(path);

  Iterable<String> get filePaths => _entries.keys;

  String? readUtf8(String path) {
    final file = _entries[path];
    if (file == null) return null;
    final cap = math.min(_kMaxXmlEntryUncompressedBytes, _readBudgetRemaining);
    if (cap <= 0) {
      throw const _ZipBombException('文档解压体积超过安全上限，已中止解析');
    }
    final out = _BoundedOutputStream(cap);
    try {
      file.writeContent(out);
    } on _ZipBombException {
      rethrow;
    } on Object {
      throw const _ZipFormatException('压缩包条目解压失败或已损坏');
    }
    final rawBytes = out.getBytes();
    _readBudgetRemaining -= rawBytes.length;
    return utf8.decode(rawBytes, allowMalformed: true);
  }

  _XmlElement? readXml(String path) {
    final source = readUtf8(path);
    if (source == null) return null;
    return _XmlParser.parse(source);
  }
}

// ---------------------------------------------------------------------------
// Lightweight pure-Dart XML parser (XXE-safe, node/depth bounded)
// ---------------------------------------------------------------------------

sealed class _XmlNode {}

class _XmlText extends _XmlNode {
  _XmlText(this.value);
  final String value;
}

class _XmlElement extends _XmlNode {
  _XmlElement(this.name, this.attributes);

  final String name;
  final Map<String, String> attributes;
  final List<_XmlNode> children = [];

  String get localName {
    final colon = name.indexOf(':');
    return colon < 0 ? name : name.substring(colon + 1);
  }

  bool get isMath => name.startsWith('m:');

  String? attr(String local) {
    final direct = attributes[local];
    if (direct != null) return direct;
    for (final entry in attributes.entries) {
      final colon = entry.key.indexOf(':');
      if (colon >= 0 && entry.key.substring(colon + 1) == local) {
        return entry.value;
      }
    }
    return null;
  }

  Iterable<_XmlElement> get elementChildren sync* {
    for (final child in children) {
      if (child is _XmlElement) yield child;
    }
  }

  Iterable<_XmlElement> childElements(String local) sync* {
    for (final child in children) {
      if (child is _XmlElement && child.localName == local) yield child;
    }
  }

  _XmlElement? firstChild(String local) {
    for (final child in children) {
      if (child is _XmlElement && child.localName == local) return child;
    }
    return null;
  }

  Iterable<_XmlElement> descendants(String local) sync* {
    final stack = <_XmlElement>[...elementChildren.toList().reversed];
    while (stack.isNotEmpty) {
      final current = stack.removeLast();
      if (current.localName == local) yield current;
      for (var i = current.children.length - 1; i >= 0; i--) {
        final c = current.children[i];
        if (c is _XmlElement) stack.add(c);
      }
    }
  }

  _XmlElement? firstDescendant(String local) {
    for (final node in descendants(local)) {
      return node;
    }
    return null;
  }

  String get textContent {
    final buffer = StringBuffer();
    void collect(_XmlElement el) {
      for (final child in el.children) {
        if (child is _XmlText) {
          buffer.write(child.value);
        } else if (child is _XmlElement) {
          collect(child);
        }
      }
    }

    collect(this);
    return buffer.toString();
  }
}

class _XmlParser {
  static final RegExp _kForbiddenDtd = RegExp(r'<!(?:DOCTYPE|ENTITY)\b', caseSensitive: false);
  static final RegExp _kEntityPattern = RegExp(r'&(?:#x([0-9a-fA-F]{1,6})|#(\d{1,7})|([a-zA-Z]+));');

  static _XmlElement parse(String source) {
    if (_kForbiddenDtd.hasMatch(source)) {
      throw const _ZipFormatException('文档包含不安全的 XML 实体声明，已拒绝解析');
    }
    final root = _XmlElement('#root', const {});
    final stack = <_XmlElement>[root];
    var pos = 0;
    var nodeCount = 0;
    final len = source.length;

    while (pos < len) {
      final lt = source.indexOf('<', pos);
      if (lt < 0) {
        final tail = source.substring(pos);
        if (tail.isNotEmpty) stack.last.children.add(_XmlText(decodeEntities(tail)));
        break;
      }
      if (lt > pos) {
        final rawText = source.substring(pos, lt);
        stack.last.children.add(_XmlText(decodeEntities(rawText)));
      }

      if (source.startsWith('<!--', lt)) {
        final end = source.indexOf('-->', lt + 4);
        if (end < 0) break;
        pos = end + 3;
        continue;
      }
      if (source.startsWith('<![CDATA[', lt)) {
        final end = source.indexOf(']]>', lt + 9);
        if (end < 0) break;
        stack.last.children.add(_XmlText(source.substring(lt + 9, end)));
        pos = end + 3;
        continue;
      }
      if (source.startsWith('<?', lt)) {
        final end = source.indexOf('?>', lt + 2);
        if (end < 0) break;
        pos = end + 2;
        continue;
      }
      if (source.startsWith('</', lt)) {
        final gt = source.indexOf('>', lt + 2);
        if (gt < 0) break;
        final closeName = source.substring(lt + 2, gt).trim();
        for (var i = stack.length - 1; i >= 1; i--) {
          if (stack[i].name == closeName) {
            stack.removeRange(i, stack.length);
            break;
          }
        }
        pos = gt + 1;
        continue;
      }
      if (source.startsWith('<!', lt)) {
        final gt = source.indexOf('>', lt + 2);
        if (gt < 0) break;
        pos = gt + 1;
        continue;
      }

      // Opening or self-closing tag.
      final gt = _findTagEnd(source, lt + 1);
      if (gt < 0) break;

      var innerEnd = gt;
      var selfClosing = false;
      if (innerEnd > lt + 1 && source.codeUnitAt(innerEnd - 1) == 0x2F /* / */) {
        selfClosing = true;
        innerEnd--;
      }

      final tagHeader = source.substring(lt + 1, innerEnd);
      final parsed = _parseTagHeader(tagHeader);
      if (parsed != null) {
        nodeCount++;
        if (nodeCount > _kMaxXmlNodes) {
          throw const _ZipBombException('文档 XML 节点数超过安全上限，已拒绝解析');
        }
        final el = _XmlElement(parsed.name, parsed.attributes);
        stack.last.children.add(el);
        if (!selfClosing) {
          if (stack.length >= _kMaxXmlDepth) {
            throw const _ZipBombException('文档 XML 嵌套深度超过安全上限，已拒绝解析');
          }
          stack.add(el);
        }
      }
      pos = gt + 1;
    }

    for (final child in root.children) {
      if (child is _XmlElement) return child;
    }
    return root;
  }

  static int _findTagEnd(String source, int start) {
    var quote = 0;
    for (var i = start; i < source.length; i++) {
      final code = source.codeUnitAt(i);
      if (quote != 0) {
        if (code == quote) quote = 0;
      } else {
        if (code == 0x22 /* " */ || code == 0x27 /* ' */) {
          quote = code;
        } else if (code == 0x3E /* > */) {
          return i;
        }
      }
    }
    return -1;
  }

  static ({String name, Map<String, String> attributes})? _parseTagHeader(String header) {
    var i = 0;
    final len = header.length;
    while (i < len && _isSpace(header.codeUnitAt(i))) {
      i++;
    }
    final nameStart = i;
    while (i < len && !_isSpace(header.codeUnitAt(i))) {
      i++;
    }
    if (i == nameStart) return null;
    final name = header.substring(nameStart, i);

    final attrs = <String, String>{};
    while (i < len) {
      while (i < len && _isSpace(header.codeUnitAt(i))) {
        i++;
      }
      if (i >= len) break;
      final keyStart = i;
      while (i < len && header.codeUnitAt(i) != 0x3D /* = */ && !_isSpace(header.codeUnitAt(i))) {
        i++;
      }
      final key = header.substring(keyStart, i);
      while (i < len && _isSpace(header.codeUnitAt(i))) {
        i++;
      }
      if (i >= len || header.codeUnitAt(i) != 0x3D) continue;
      i++; // skip '='
      while (i < len && _isSpace(header.codeUnitAt(i))) {
        i++;
      }
      if (i >= len) break;
      final quote = header.codeUnitAt(i);
      if (quote == 0x22 || quote == 0x27) {
        i++;
        final valStart = i;
        while (i < len && header.codeUnitAt(i) != quote) {
          i++;
        }
        attrs[key] = decodeEntities(header.substring(valStart, i));
        if (i < len) i++;
      } else {
        final valStart = i;
        while (i < len && !_isSpace(header.codeUnitAt(i))) {
          i++;
        }
        attrs[key] = decodeEntities(header.substring(valStart, i));
      }
    }
    return (name: name, attributes: attrs);
  }

  static bool _isSpace(int c) => c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D;

  static String decodeEntities(String input) {
    if (!input.contains('&')) return input;
    return input.replaceAllMapped(_kEntityPattern, (m) {
      final hex = m.group(1);
      if (hex != null) {
        final code = int.tryParse(hex, radix: 16);
        if (code != null && code > 0 && code <= 0x10FFFF) {
          return String.fromCharCode(code);
        }
      }
      final dec = m.group(2);
      if (dec != null) {
        final code = int.tryParse(dec);
        if (code != null && code > 0 && code <= 0x10FFFF) {
          return String.fromCharCode(code);
        }
      }
      return switch (m.group(3)) {
        'lt' => '<',
        'gt' => '>',
        'amp' => '&',
        'quot' => '"',
        'apos' => "'",
        'nbsp' => ' ',
        _ => m.group(0)!,
      };
    });
  }
}

Map<String, String> _readRelationships(_SafeOfficeZip zip, String baseDir, String docName, String targetKind) {
  final relPath = '$baseDir/_rels/$docName.rels';
  final rels = zip.readXml(relPath);
  if (rels == null) return const {};
  final map = <String, String>{};
  for (final rel in rels.descendants('Relationship')) {
    final type = rel.attr('Type') ?? '';
    if (!type.endsWith('/$targetKind')) continue;
    if ((rel.attr('TargetMode') ?? '').toLowerCase() == 'external') continue;
    final id = rel.attr('Id');
    final target = rel.attr('Target');
    if (id == null || target == null || target.isEmpty) continue;
    final resolved = target.startsWith('/') ? target.substring(1) : '$baseDir/$target';
    final normalized = _normalizeZipRelativePath(resolved);
    if (normalized != null && normalized.startsWith('$baseDir/')) {
      map[id] = normalized;
    }
  }
  return map;
}

String? _normalizeZipRelativePath(String raw) {
  if (raw.contains('\\') || raw.contains('?') || raw.contains('#') || raw.contains(':')) return null;
  final parts = <String>[];
  for (final segment in raw.split('/')) {
    if (segment.isEmpty || segment == '.') continue;
    if (segment == '..') {
      if (parts.isEmpty) return null;
      parts.removeLast();
    } else {
      parts.add(segment);
    }
  }
  return parts.join('/');
}

// ---------------------------------------------------------------------------
// DOCX extraction
// ---------------------------------------------------------------------------

const Set<String> _kIgnoredOoxmlNodes = {
  'del',
  'moveFrom',
  'drawing',
  'pict',
  'object',
  'rPr',
  'pPr',
  'instrText',
  'fldChar',
};

EduExtractedMaterial _extractDocx(String fileName, Uint8List bytes, int maxChars) {
  try {
    final zip = _SafeOfficeZip.open(bytes);
    final doc = zip.readXml('word/document.xml');
    if (doc == null) {
      return EduExtractedMaterial(
        fileName: fileName,
        format: 'docx',
        pages: const [],
        truncated: false,
        warning: 'DOCX 文件缺少正文内容 (word/document.xml)',
      );
    }
    final body = doc.firstDescendant('body') ?? doc;
    final pagesBuffer = <StringBuffer>[StringBuffer()];

    void appendLine(String line) {
      if (pagesBuffer.last.isNotEmpty) pagesBuffer.last.writeln();
      pagesBuffer.last.write(line);
    }

    void startNewPage() {
      if (pagesBuffer.last.isNotEmpty) {
        pagesBuffer.add(StringBuffer());
      }
    }

    void walk(_XmlElement container) {
      for (final item in container.elementChildren) {
        final local = item.localName;
        if (local == 'p') {
          final result = _extractOoxmlParagraph(item);
          for (var i = 0; i < result.segments.length; i++) {
            if (i > 0) startNewPage();
            final segment = result.segments[i];
            if (segment.isNotEmpty) appendLine(segment);
          }
        } else if (local == 'tbl') {
          final tableText = _extractOoxmlTable(item);
          if (tableText.isNotEmpty) appendLine(tableText);
        } else if (local == 'sdt' ||
            local == 'sdtContent' ||
            local == 'ins' ||
            local == 'moveTo' ||
            local == 'customXml') {
          walk(item);
        }
      }
    }

    walk(body);

    final collector = _PageCollector(maxChars);
    var pageNumber = 0;
    for (final buf in pagesBuffer) {
      final text = buf.toString();
      if (text.trim().isEmpty) continue;
      pageNumber++;
      collector.addPage(pageNumber, '第 $pageNumber 页', text);
    }

    final warning = collector.truncated
        ? '正文仅保留前 $maxChars 字，超出部分已截断'
        : (collector.pages.isEmpty ? 'DOCX 中未读取到可用文字' : null);
    return EduExtractedMaterial(
      fileName: fileName,
      format: 'docx',
      pages: List.unmodifiable(collector.pages),
      truncated: collector.truncated,
      warning: warning,
    );
  } on _ZipBombException catch (e) {
    return EduExtractedMaterial(fileName: fileName, format: 'docx', pages: const [], truncated: false, warning: e.message);
  } on _ZipFormatException catch (e) {
    return EduExtractedMaterial(fileName: fileName, format: 'docx', pages: const [], truncated: false, warning: e.message);
  }
}

({List<String> segments}) _extractOoxmlParagraph(_XmlElement paragraph) {
  final segments = <StringBuffer>[StringBuffer()];

  void visit(_XmlElement node) {
    final local = node.localName;
    if (_kIgnoredOoxmlNodes.contains(local)) return;
    if (local == 'r' && node.firstDescendant('vanish') != null) return;
    if (local == 't') {
      segments.last.write(node.textContent);
      return;
    }
    if (local == 'tab') {
      segments.last.write('\t');
      return;
    }
    if (local == 'br') {
      if ((node.attr('type') ?? '').toLowerCase() == 'page') {
        segments.add(StringBuffer());
      } else {
        segments.last.write('\n');
      }
      return;
    }
    if (local == 'cr') {
      segments.last.write('\n');
      return;
    }
    if (local == 'AlternativeContent') {
      final first = node.elementChildren.firstOrNull;
      if (first != null) visit(first);
      return;
    }
    if (node.isMath) {
      if (local == 'f') {
        final numNode = node.firstChild('num');
        final denNode = node.firstChild('den');
        segments.last.write('(');
        if (numNode != null) visit(numNode);
        segments.last.write(')/(');
        if (denNode != null) visit(denNode);
        segments.last.write(')');
        return;
      }
      if (local == 'sSup') {
        final base = node.firstChild('e');
        final sup = node.firstChild('sup');
        if (base != null) visit(base);
        segments.last.write('^(');
        if (sup != null) visit(sup);
        segments.last.write(')');
        return;
      }
      if (local == 'sSub') {
        final base = node.firstChild('e');
        final sub = node.firstChild('sub');
        if (base != null) visit(base);
        segments.last.write('_(');
        if (sub != null) visit(sub);
        segments.last.write(')');
        return;
      }
      if (local.endsWith('Pr')) return;
    }
    for (final child in node.elementChildren) {
      visit(child);
    }
  }

  visit(paragraph);
  return (segments: [for (final s in segments) s.toString()]);
}

String _extractOoxmlRichText(_XmlElement node) => _extractOoxmlParagraph(node).segments.join('\n');

String _extractOoxmlTable(_XmlElement table) {
  final rows = <String>[];
  for (final tr in table.childElements('tr')) {
    final cells = <String>[];
    for (final tc in tr.childElements('tc')) {
      final cellParagraphs = <String>[];
      for (final p in tc.descendants('p')) {
        final text = _extractOoxmlRichText(p).trim();
        if (text.isNotEmpty) cellParagraphs.add(text);
      }
      cells.add(cellParagraphs.join(' '));
    }
    if (cells.any((c) => c.isNotEmpty)) {
      rows.add(cells.join('\t'));
    }
  }
  return rows.join('\n');
}

// ---------------------------------------------------------------------------
// PPTX extraction
// ---------------------------------------------------------------------------

final RegExp _kSlidePathPattern = RegExp(r'^ppt/slides/slide(\d+)\.xml$', caseSensitive: false);

EduExtractedMaterial _extractPptx(String fileName, Uint8List bytes, int maxChars) {
  try {
    final zip = _SafeOfficeZip.open(bytes);
    final slidePaths = _resolvePptxSlidePaths(zip);
    if (slidePaths.isEmpty) {
      return EduExtractedMaterial(
        fileName: fileName,
        format: 'pptx',
        pages: const [],
        truncated: false,
        warning: 'PPTX 中未找到幻灯片正文 (ppt/slides/slide*.xml)',
      );
    }

    final collector = _PageCollector(maxChars);
    final limit = math.min(slidePaths.length, _kMaxSlides);
    for (var i = 0; i < limit; i++) {
      final slideXml = zip.readXml(slidePaths[i]);
      if (slideXml == null) continue;
      final show = (slideXml.attr('show') ?? '').toLowerCase();
      if (show == '0' || show == 'false' || show == 'off') continue;

      final blocks = <({int y, int x, int order, String text})>[];
      var order = 0;

      for (final block in [...slideXml.descendants('sp'), ...slideXml.descendants('graphicFrame')]) {
        final cNvPr = block.firstDescendant('cNvPr');
        final hidden = (cNvPr?.attr('hidden') ?? '').toLowerCase();
        if (hidden == '1' || hidden == 'true') continue;

        final off = block.firstDescendant('off');
        final x = int.tryParse(off?.attr('x') ?? '') ?? 0;
        final y = int.tryParse(off?.attr('y') ?? '') ?? 0;
        final tbl = block.firstDescendant('tbl');
        final String text;
        if (tbl != null) {
          text = _extractOoxmlTable(tbl);
        } else {
          final lines = <String>[];
          for (final p in block.descendants('p')) {
            final line = _extractOoxmlRichText(p);
            if (line.trim().isNotEmpty) lines.add(line);
          }
          text = lines.join('\n');
        }
        if (text.trim().isNotEmpty) {
          blocks.add((y: y, x: x, order: order++, text: text));
        }
      }

      String slideText;
      if (blocks.isNotEmpty) {
        final hasPositions = blocks.any((b) => b.x != 0 || b.y != 0);
        if (hasPositions) {
          blocks.sort((a, b) {
            final dy = a.y.compareTo(b.y);
            if (dy != 0) return dy;
            final dx = a.x.compareTo(b.x);
            if (dx != 0) return dx;
            return a.order.compareTo(b.order);
          });
        }
        slideText = blocks.map((b) => b.text).join('\n');
      } else {
        // Fallback for minimal synthetic slide XML without <p:sp> wrappers.
        final paragraphs = slideXml.descendants('p').toList();
        if (paragraphs.isNotEmpty) {
          slideText = paragraphs.map(_extractOoxmlRichText).where((s) => s.trim().isNotEmpty).join('\n');
        } else {
          slideText = slideXml.descendants('t').map((t) => t.textContent).join('\n');
        }
      }

      final pageNum = i + 1;
      collector.addPage(pageNum, '第 $pageNum 页', slideText);
    }

    final warnings = <String>[];
    if (slidePaths.length > _kMaxSlides) warnings.add('仅处理了前 $_kMaxSlides 页幻灯片');
    if (collector.truncated) warnings.add('正文仅保留前 $maxChars 字，超出部分已截断');
    if (collector.pages.isEmpty && warnings.isEmpty) warnings.add('PPTX 中未读取到可用文字');

    return EduExtractedMaterial(
      fileName: fileName,
      format: 'pptx',
      pages: List.unmodifiable(collector.pages),
      truncated: collector.truncated,
      warning: warnings.isEmpty ? null : warnings.join('；'),
    );
  } on _ZipBombException catch (e) {
    return EduExtractedMaterial(fileName: fileName, format: 'pptx', pages: const [], truncated: false, warning: e.message);
  } on _ZipFormatException catch (e) {
    return EduExtractedMaterial(fileName: fileName, format: 'pptx', pages: const [], truncated: false, warning: e.message);
  }
}

List<String> _resolvePptxSlidePaths(_SafeOfficeZip zip) {
  final presentation = zip.readXml('ppt/presentation.xml');
  if (presentation != null) {
    final rels = _readRelationships(zip, 'ppt', 'presentation.xml', 'slide');
    final sldIdLst = presentation.firstDescendant('sldIdLst');
    if (sldIdLst != null && rels.isNotEmpty) {
      final ordered = <String>[];
      for (final sldId in sldIdLst.childElements('sldId')) {
        final rid = sldId.attr('id');
        final path = rid == null ? null : rels[rid];
        if (path != null && zip.has(path)) {
          ordered.add(path);
        }
      }
      if (ordered.isNotEmpty) return ordered;
    }
  }

  final numbered = <({int index, String path})>[];
  for (final path in zip.filePaths) {
    final match = _kSlidePathPattern.firstMatch(path);
    if (match != null) {
      final index = int.tryParse(match.group(1)!);
      if (index != null) {
        numbered.add((index: index, path: path));
      }
    }
  }
  numbered.sort((a, b) => a.index.compareTo(b.index));
  return [for (final item in numbered) item.path];
}

// ---------------------------------------------------------------------------
// XLSX extraction
// ---------------------------------------------------------------------------

final RegExp _kSheetPathPattern = RegExp(r'^xl/worksheets/sheet(\d+)\.xml$', caseSensitive: false);
final RegExp _kCellColLetters = RegExp(r'^([A-Z]+)');

EduExtractedMaterial _extractXlsx(String fileName, Uint8List bytes, int maxChars) {
  try {
    final zip = _SafeOfficeZip.open(bytes);
    final sharedStrings = <String>[];
    final sst = zip.readXml('xl/sharedStrings.xml');
    if (sst != null) {
      for (final si in sst.descendants('si')) {
        final buf = StringBuffer();
        for (final t in si.descendants('t')) {
          buf.write(t.textContent);
        }
        sharedStrings.add(buf.toString());
      }
    }

    final sheets = _resolveXlsxSheets(zip);
    if (sheets.isEmpty) {
      return EduExtractedMaterial(
        fileName: fileName,
        format: 'xlsx',
        pages: const [],
        truncated: false,
        warning: 'XLSX 中未找到工作表 (xl/worksheets/sheet*.xml)',
      );
    }

    final collector = _PageCollector(maxChars);
    final limit = math.min(sheets.length, _kMaxSheets);
    for (var i = 0; i < limit; i++) {
      final sheetMeta = sheets[i];
      final sheetXml = zip.readXml(sheetMeta.path);
      if (sheetXml == null) continue;

      final hiddenRanges = <(int, int)>[];
      for (final col in sheetXml.descendants('col')) {
        final hidden = (col.attr('hidden') ?? '').toLowerCase();
        if (hidden == '1' || hidden == 'true') {
          final minCol = int.tryParse(col.attr('min') ?? '');
          final maxCol = int.tryParse(col.attr('max') ?? '');
          if (minCol != null && maxCol != null) {
            hiddenRanges.add((minCol, maxCol));
          }
        }
      }

      final rowsOut = <String>[];
      for (final row in sheetXml.descendants('row')) {
        final rowHidden = (row.attr('hidden') ?? '').toLowerCase();
        if (rowHidden == '1' || rowHidden == 'true') continue;

        final cellValues = <int, String>{};
        var fallbackCol = 1;
        var maxColIndex = 0;
        for (final cell in row.childElements('c')) {
          final ref = cell.attr('r') ?? '';
          final colIndex = _columnRefToOneBasedIndex(ref) ?? fallbackCol;
          fallbackCol = colIndex + 1;

          if (hiddenRanges.any((r) => r.$1 <= colIndex && colIndex <= r.$2)) continue;

          final type = cell.attr('t') ?? '';
          String value;
          switch (type) {
            case 's':
              final idx = int.tryParse(cell.firstChild('v')?.textContent.trim() ?? '');
              value = (idx != null && idx >= 0 && idx < sharedStrings.length) ? sharedStrings[idx] : '';
            case 'inlineStr':
              value = cell.descendants('t').map((t) => t.textContent).join();
            case 'b':
              value = (cell.firstChild('v')?.textContent.trim() ?? '') == '1' ? 'TRUE' : 'FALSE';
            default:
              value = cell.firstChild('v')?.textContent ?? '';
          }
          // Replace embedded tabs/newlines inside a cell so each row stays one TSV line.
          value = value.replaceAll('\r\n', ' ').replaceAll('\n', ' ').replaceAll('\t', ' ').trim();
          if (value.isNotEmpty) {
            cellValues[colIndex] = value;
            if (colIndex > maxColIndex) maxColIndex = colIndex;
          }
        }

        if (cellValues.isEmpty) continue;
        // Preserve column positions cleanly without exploding sparse leading/trailing columns.
        final rowCells = <String>[];
        final sortedCols = cellValues.keys.toList()..sort();
        final span = sortedCols.last - sortedCols.first + 1;
        if (sortedCols.last <= 64) {
          for (var c = 1; c <= sortedCols.last; c++) {
            if (hiddenRanges.any((r) => r.$1 <= c && c <= r.$2)) continue;
            rowCells.add(cellValues[c] ?? '');
          }
        } else if (span <= 64) {
          for (var c = sortedCols.first; c <= sortedCols.last; c++) {
            if (hiddenRanges.any((r) => r.$1 <= c && c <= r.$2)) continue;
            rowCells.add(cellValues[c] ?? '');
          }
        } else {
          for (final c in sortedCols) {
            rowCells.add(cellValues[c]!);
          }
        }
        while (rowCells.isNotEmpty && rowCells.last.isEmpty) {
          rowCells.removeLast();
        }
        if (rowCells.isNotEmpty) {
          rowsOut.add(rowCells.join('\t'));
        }
      }

      final pageNum = i + 1;
      collector.addPage(pageNum, '工作表 · ${sheetMeta.name}', rowsOut.join('\n'));
    }

    final warnings = <String>[];
    if (sheets.length > _kMaxSheets) warnings.add('仅处理了前 $_kMaxSheets 张工作表');
    if (collector.truncated) warnings.add('正文仅保留前 $maxChars 字，超出部分已截断');
    if (collector.pages.isEmpty && warnings.isEmpty) warnings.add('XLSX 中未读取到可用文字');

    return EduExtractedMaterial(
      fileName: fileName,
      format: 'xlsx',
      pages: List.unmodifiable(collector.pages),
      truncated: collector.truncated,
      warning: warnings.isEmpty ? null : warnings.join('；'),
    );
  } on _ZipBombException catch (e) {
    return EduExtractedMaterial(fileName: fileName, format: 'xlsx', pages: const [], truncated: false, warning: e.message);
  } on _ZipFormatException catch (e) {
    return EduExtractedMaterial(fileName: fileName, format: 'xlsx', pages: const [], truncated: false, warning: e.message);
  }
}

List<({String name, String path})> _resolveXlsxSheets(_SafeOfficeZip zip) {
  final workbook = zip.readXml('xl/workbook.xml');
  if (workbook != null) {
    final rels = _readRelationships(zip, 'xl', 'workbook.xml', 'worksheet');
    if (rels.isNotEmpty) {
      final result = <({String name, String path})>[];
      for (final sheet in workbook.descendants('sheet')) {
        final state = (sheet.attr('state') ?? '').toLowerCase();
        if (state.contains('hidden')) continue;
        final rid = sheet.attr('id');
        final path = rid == null ? null : rels[rid];
        if (path != null && zip.has(path)) {
          final name = (sheet.attr('name') ?? '').trim();
          result.add((name: name.isEmpty ? 'Sheet${result.length + 1}' : name, path: path));
        }
      }
      if (result.isNotEmpty) return result;
    }
  }

  final numbered = <({int index, String path})>[];
  for (final path in zip.filePaths) {
    final match = _kSheetPathPattern.firstMatch(path);
    if (match != null) {
      final index = int.tryParse(match.group(1)!);
      if (index != null) {
        numbered.add((index: index, path: path));
      }
    }
  }
  numbered.sort((a, b) => a.index.compareTo(b.index));
  return [for (final item in numbered) (name: 'Sheet${item.index}', path: item.path)];
}

int? _columnRefToOneBasedIndex(String cellRef) {
  final match = _kCellColLetters.firstMatch(cellRef.toUpperCase());
  if (match == null) return null;
  final letters = match.group(1)!;
  if (letters.length > 3) return null;
  var col = 0;
  for (final code in letters.codeUnits) {
    col = col * 26 + (code - 0x40);
  }
  return (col > 0 && col <= 16384) ? col : null;
}

// ---------------------------------------------------------------------------
// Pure-Dart PDF text-layer extractor (FlateDecode + BT/ET Tj/TJ + ToUnicode)
// ---------------------------------------------------------------------------

class _PdfObject {
  _PdfObject({required this.number, required this.body, this.streamStart, this.streamEnd});

  final int number;
  final String body;
  final int? streamStart;
  final int? streamEnd;

  bool get hasStream => streamStart != null && streamEnd != null && streamEnd! >= streamStart!;
}

class _PdfCMap {
  final Map<String, String> singleChar = {};
  final List<({int start, int end, int codeLen, int destStart, List<String>? destArray})> ranges = [];

  String? decodeHexBytes(Uint8List bytes) {
    if (singleChar.isEmpty && ranges.isEmpty) return null;
    final buf = StringBuffer();
    var matchedAny = false;
    var i = 0;
    while (i < bytes.length) {
      var matched = false;
      // Try 2-byte codes before 1-byte codes (standard for CJK CID fonts).
      for (final width in const [2, 1]) {
        if (i + width > bytes.length) continue;
        final hex = _bytesToUpperHex(bytes, i, width);
        final direct = singleChar[hex];
        if (direct != null) {
          buf.write(direct);
          matchedAny = true;
          matched = true;
          i += width;
          break;
        }
        var code = 0;
        for (var k = 0; k < width; k++) {
          code = (code << 8) | bytes[i + k];
        }
        for (final r in ranges) {
          if (r.codeLen == width && code >= r.start && code <= r.end) {
            final offset = code - r.start;
            if (r.destArray != null) {
              if (offset < r.destArray!.length && r.destArray![offset].isNotEmpty) {
                buf.write(r.destArray![offset]);
                matchedAny = true;
              }
            } else {
              final targetCode = r.destStart + offset;
              if (_isValidUnicodeScalar(targetCode)) {
                buf.writeCharCode(targetCode);
                matchedAny = true;
              }
            }
            matched = true;
            i += width;
            break;
          }
        }
        if (matched) break;
      }
      if (!matched) {
        final b = bytes[i];
        if (b >= 0x20 && b <= 0x7E) buf.writeCharCode(b);
        i++;
      }
    }
    return matchedAny ? buf.toString() : null;
  }

  static String _bytesToUpperHex(Uint8List bytes, int start, int length) {
    final buf = StringBuffer();
    for (var i = 0; i < length; i++) {
      buf.write(bytes[start + i].toRadixString(16).padLeft(2, '0').toUpperCase());
    }
    return buf.toString();
  }
}

bool _isValidUnicodeScalar(int code) => code > 0 && code <= 0x10FFFF && (code < 0xD800 || code > 0xDFFF);

final RegExp _kPdfObjStart = RegExp(r'(?:^|[\r\n\s])(\d+)\s+\d+\s+obj(?=[\s<\[\(/%])');
final RegExp _kPdfRef = RegExp(r'(\d+)\s+\d+\s+R\b');
final RegExp _kPdfLengthDirect = RegExp(r'/Length\s+(\d+)(?!\s+\d+\s+R)');
final RegExp _kPdfTypePage = RegExp(r'/Type\s*/Page(?![a-zA-Z])');
final RegExp _kPdfTypePages = RegExp(r'/Type\s*/Pages\b');
final RegExp _kPdfHasImage = RegExp(r'/Subtype\s*/Image\b');
final RegExp _kPdfEncrypt = RegExp(r'/Encrypt\b');

EduExtractedMaterial _extractPdf(String fileName, Uint8List bytes, int maxChars) {
  if (bytes.length > _kMaxArchiveInputBytes) {
    return EduExtractedMaterial(
      fileName: fileName,
      format: 'pdf',
      pages: const [],
      truncated: false,
      warning: 'PDF 文件超过 48 MiB 上限，暂不支持离线提取',
    );
  }
  final headerProbe = latin1.decode(Uint8List.sublistView(bytes, 0, math.min(bytes.length, 1024)));
  if (!headerProbe.contains('%PDF-')) {
    return EduExtractedMaterial(
      fileName: fileName,
      format: 'pdf',
      pages: const [],
      truncated: false,
      warning: '无法识别 PDF 文件格式',
    );
  }

  try {
    return _extractPdfUnsafe(fileName, bytes, maxChars);
  } on Object {
    return EduExtractedMaterial(
      fileName: fileName,
      format: 'pdf',
      pages: const [],
      truncated: false,
      warning: kEduPdfScannedWarning,
    );
  }
}

EduExtractedMaterial _extractPdfUnsafe(String fileName, Uint8List bytes, int maxChars) {
  // Latin-1 gives an exact 1-to-1 byte offset mapping without corrupting binary streams.
  final rawLatin1 = latin1.decode(bytes);
  final objects = _parsePdfObjects(rawLatin1);
  final hasImages = _kPdfHasImage.hasMatch(rawLatin1);
  final isEncrypted = _kPdfEncrypt.hasMatch(rawLatin1);

  final decodedStreamCache = <int, Uint8List?>{};
  var totalDecodedBytes = 0;

  Uint8List? decodeObjectStream(_PdfObject obj) {
    if (!obj.hasStream) return null;
    if (decodedStreamCache.containsKey(obj.number)) return decodedStreamCache[obj.number];
    if (totalDecodedBytes >= _kMaxPdfTotalDecodedBytes) return null;

    final dict = obj.body;
    // Skip image / non-text binary filters.
    if (RegExp(r'/(?:DCTDecode|JPXDecode|JBIG2Decode|CCITTFaxDecode)\b').hasMatch(dict)) {
      decodedStreamCache[obj.number] = null;
      return null;
    }

    final rawSlice = Uint8List.sublistView(bytes, obj.streamStart!, obj.streamEnd!);
    Uint8List? decoded;
    final remaining = _kMaxPdfTotalDecodedBytes - totalDecodedBytes;
    final cap = math.min(_kMaxPdfStreamDecodedBytes, remaining);

    if (dict.contains('/FlateDecode')) {
      try {
        decoded = const ZLibDecoder().decodeBytes(rawSlice, maxOutputSize: cap);
      } on Object {
        try {
          decoded = const ZLibDecoder().decodeBytes(rawSlice, raw: true, maxOutputSize: cap);
        } on Object {
          decoded = null;
        }
      }
    } else if (dict.contains('/ASCIIHexDecode')) {
      decoded = _decodeAsciiHex(rawSlice, cap);
    } else if (!dict.contains('/Filter')) {
      decoded = rawSlice.length <= cap ? rawSlice : Uint8List.sublistView(rawSlice, 0, cap);
    } else {
      decoded = null;
    }

    if (decoded != null) totalDecodedBytes += decoded.length;
    decodedStreamCache[obj.number] = decoded;
    return decoded;
  }

  // Build ToUnicode CMaps for fonts where present.
  final cmapsByObject = <int, _PdfCMap>{};
  _PdfCMap? getCMap(int objNum) {
    if (cmapsByObject.containsKey(objNum)) return cmapsByObject[objNum];
    final obj = objects[objNum];
    if (obj == null) return null;
    final stream = decodeObjectStream(obj);
    if (stream == null) return null;
    final cmap = _parseToUnicodeCMap(latin1.decode(stream));
    cmapsByObject[objNum] = cmap;
    return cmap;
  }

  final fontToUnicode = <int, _PdfCMap>{};
  for (final obj in objects.values) {
    final tuMatch = RegExp(r'/ToUnicode\s+(\d+)\s+\d+\s+R\b').firstMatch(obj.body);
    if (tuMatch != null) {
      final cmapObj = int.tryParse(tuMatch.group(1)!);
      if (cmapObj != null) {
        final cmap = getCMap(cmapObj);
        if (cmap != null) fontToUnicode[obj.number] = cmap;
      }
    }
  }

  Map<String, _PdfCMap> resolveFontMapForPage(_PdfObject pageObj) {
    final map = <String, _PdfCMap>{};
    void collectFromDict(String dict, int depth) {
      if (depth > 3) return;
      // Direct /Font << /F1 7 0 R ... >>
      final fontDictMatch = RegExp(r'/Font\s*<<([\s\S]*?)>>').firstMatch(dict);
      if (fontDictMatch != null) {
        for (final entry in RegExp(r'/([A-Za-z0-9_+.-]+)\s+(\d+)\s+\d+\s+R\b').allMatches(fontDictMatch.group(1)!)) {
          final fontObjNum = int.tryParse(entry.group(2)!);
          if (fontObjNum != null && fontToUnicode.containsKey(fontObjNum)) {
            map[entry.group(1)!] = fontToUnicode[fontObjNum]!;
          }
        }
      }
      // Indirect /Font 8 0 R
      final fontRefMatch = RegExp(r'/Font\s+(\d+)\s+\d+\s+R\b').firstMatch(dict);
      if (fontRefMatch != null) {
        final refObj = objects[int.tryParse(fontRefMatch.group(1)!) ?? -1];
        if (refObj != null) {
          for (final entry in RegExp(r'/([A-Za-z0-9_+.-]+)\s+(\d+)\s+\d+\s+R\b').allMatches(refObj.body)) {
            final fontObjNum = int.tryParse(entry.group(2)!);
            if (fontObjNum != null && fontToUnicode.containsKey(fontObjNum)) {
              map[entry.group(1)!] = fontToUnicode[fontObjNum]!;
            }
          }
        }
      }
      // Indirect /Resources 9 0 R
      final resRef = RegExp(r'/Resources\s+(\d+)\s+\d+\s+R\b').firstMatch(dict);
      if (resRef != null) {
        final refObj = objects[int.tryParse(resRef.group(1)!) ?? -1];
        if (refObj != null) collectFromDict(refObj.body, depth + 1);
      }
    }

    collectFromDict(pageObj.body, 0);
    return map;
  }

  // Resolve ordered pages via /Pages -> /Kids tree, falling back to /Type /Page objects.
  // Count the full page tree independently while keeping extraction capped at _kMaxPdfPages.
  final resolvedPages = _resolveOrderedPdfPages(objects);
  final orderedPageObjs = resolvedPages.pages;
  var totalPdfPages = resolvedPages.totalPageCount;
  var pageLimitExceeded = totalPdfPages > _kMaxPdfPages;
  final rawPageTexts = <({int pageNumber, String text})>[];

  if (orderedPageObjs.isNotEmpty) {
    final limit = math.min(orderedPageObjs.length, _kMaxPdfPages);
    for (var i = 0; i < limit; i++) {
      final pageObj = orderedPageObjs[i];
      final fontMap = resolveFontMapForPage(pageObj);
      final contentIds = _extractPdfPageContentIds(pageObj.body);
      final pageTextBuf = StringBuffer();
      for (final cid in contentIds) {
        final contentObj = objects[cid];
        if (contentObj == null) continue;
        final streamBytes = decodeObjectStream(contentObj);
        if (streamBytes == null) continue;
        final extracted = _extractPdfContentStreamText(latin1.decode(streamBytes), fontMap);
        if (extracted.trim().isNotEmpty) {
          if (pageTextBuf.isNotEmpty) pageTextBuf.writeln();
          pageTextBuf.write(extracted);
        }
      }
      rawPageTexts.add((pageNumber: i + 1, text: pageTextBuf.toString()));
    }
  } else {
    // Fallback for minimal stream-only PDFs without an explicit /Pages tree.
    // Stop scanning as soon as we confirm there are streams past _kMaxPdfPages,
    // and never fabricate an exact total page count from raw text-stream counts.
    final sortedNums = objects.keys.toList()..sort();
    var pageNum = 0;
    for (final num in sortedNums) {
      final obj = objects[num]!;
      if (!obj.hasStream) continue;
      final streamBytes = decodeObjectStream(obj);
      if (streamBytes == null) continue;
      final content = latin1.decode(streamBytes);
      if (!content.contains('BT') || !content.contains('ET')) continue;
      if (pageNum >= _kMaxPdfPages) {
        pageLimitExceeded = true;
        break;
      }
      final extracted = _extractPdfContentStreamText(content, const {});
      if (extracted.trim().isNotEmpty) {
        pageNum++;
        rawPageTexts.add((pageNumber: pageNum, text: extracted));
      }
    }
  }

  // Evaluate text readability to detect scanned/image-only PDFs or garbled custom encodings.
  final readability = _measurePdfReadability(rawPageTexts.map((p) => p.text));
  final tooLittleOrGarbage =
      readability.readableChars == 0 ||
      (readability.nonSpaceChars > 0 && readability.readableChars / readability.nonSpaceChars < 0.35) ||
      (hasImages && readability.readableChars < 12) ||
      (!hasImages && readability.readableChars < 4);

  final int? sourcePageCount = orderedPageObjs.isNotEmpty && totalPdfPages > 0 ? totalPdfPages : null;
  final int? inspectedPageCount = rawPageTexts.isNotEmpty ? rawPageTexts.length : null;
  int? extractableTextPageCount;

  final warnings = <String>[];
  final collector = _PageCollector(maxChars);
  if (tooLittleOrGarbage) {
    if (inspectedPageCount != null) extractableTextPageCount = 0;
    warnings.add(isEncrypted ? '该 PDF 已加密或受保护，请先解除密码或拍照框选单题' : kEduPdfScannedWarning);
  } else {
    final missingPages = <int>[];
    for (final page in rawPageTexts) {
      if (page.text.trim().isEmpty) {
        missingPages.add(page.pageNumber);
      } else {
        collector.addPage(page.pageNumber, '第 ${page.pageNumber} 页', page.text);
      }
    }

    if (collector.pages.isEmpty) {
      if (inspectedPageCount != null) extractableTextPageCount = 0;
      warnings.add(kEduPdfScannedWarning);
    } else {
      final inspectedCount = rawPageTexts.length;
      final extractedCount = inspectedCount - missingPages.length;
      if (inspectedPageCount != null) extractableTextPageCount = extractedCount;
      if (missingPages.isNotEmpty) {
        final totalPrefix = sourcePageCount != null ? '共 $sourcePageCount 页，前 $inspectedCount 页中提取到' : '前 $inspectedCount 页中提取到';
        if (missingPages.length <= 5) {
          if (pageLimitExceeded) {
            warnings.add(
              '$totalPrefix $extractedCount 页文字，'
              '第 ${missingPages.join('、')} 页未提取到文字，建议按页截图框选单题',
            );
          } else {
            warnings.add(
              '共 $inspectedCount 页，提取到 $extractedCount 页文字，第 ${missingPages.join('、')} 页未提取到文字，建议按页截图框选单题',
            );
          }
        } else {
          final prefix = pageLimitExceeded ? totalPrefix : '共 $inspectedCount 页，提取到';
          final reason = hasImages ? '疑似扫描/图片页' : '未提取到文字';
          warnings.add('$prefix $extractedCount 页文字，另有 ${missingPages.length} 页$reason，建议按页截图框选单题');
        }
      }
    }
  }
  if (pageLimitExceeded) warnings.add('仅处理了前 $_kMaxPdfPages 页');
  if (collector.truncated) warnings.add('正文仅保留前 $maxChars 字，超出部分已截断');

  return EduExtractedMaterial(
    fileName: fileName,
    format: 'pdf',
    pages: List.unmodifiable(collector.pages),
    truncated: pageLimitExceeded || collector.truncated,
    warning: warnings.isEmpty ? null : warnings.join('；'),
    sourcePageCount: sourcePageCount,
    inspectedPageCount: inspectedPageCount,
    extractableTextPageCount: extractableTextPageCount,
  );
}

Map<int, _PdfObject> _parsePdfObjects(String raw) {
  final objects = <int, _PdfObject>{};
  var searchFrom = 0;

  while (searchFrom < raw.length) {
    final match = _kPdfObjStart.matchAsPrefix(raw, searchFrom) ?? _findNextMatch(_kPdfObjStart, raw, searchFrom);
    if (match == null) break;

    final objNum = int.tryParse(match.group(1)!);
    final bodyStart = match.end;
    if (objNum == null) {
      searchFrom = bodyStart;
      continue;
    }

    // Find whether `stream` or `endobj` occurs first.
    final nextEndObj = raw.indexOf('endobj', bodyStart);
    if (nextEndObj < 0) break;

    final streamKeyword = _findStreamKeyword(raw, bodyStart, nextEndObj);
    if (streamKeyword >= 0) {
      final dictPart = raw.substring(bodyStart, streamKeyword);
      var dataStart = streamKeyword + 6; // after "stream"
      if (dataStart < raw.length && raw.codeUnitAt(dataStart) == 0x0D) dataStart++;
      if (dataStart < raw.length && raw.codeUnitAt(dataStart) == 0x0A) dataStart++;

      int? dataEnd;
      final lengthMatch = _kPdfLengthDirect.firstMatch(dictPart);
      if (lengthMatch != null) {
        final declared = int.tryParse(lengthMatch.group(1)!);
        if (declared != null && declared >= 0 && dataStart + declared <= raw.length) {
          final after = dataStart + declared;
          final probeEnd = math.min(raw.length, after + 16);
          if (raw.substring(after, probeEnd).trimLeft().startsWith('endstream')) {
            dataEnd = after;
          }
        }
      }

      final endStreamPos = dataEnd != null
          ? raw.indexOf('endstream', dataEnd)
          : raw.indexOf('endstream', dataStart);
      if (endStreamPos < 0) {
        searchFrom = nextEndObj + 6;
        continue;
      }

      if (dataEnd == null) {
        dataEnd = endStreamPos;
        if (dataEnd > dataStart && raw.codeUnitAt(dataEnd - 1) == 0x0A) dataEnd--;
        if (dataEnd > dataStart && raw.codeUnitAt(dataEnd - 1) == 0x0D) dataEnd--;
      }

      final finalEndObj = raw.indexOf('endobj', endStreamPos + 9);
      objects[objNum] = _PdfObject(
        number: objNum,
        body: dictPart,
        streamStart: dataStart,
        streamEnd: dataEnd,
      );
      searchFrom = finalEndObj >= 0 ? finalEndObj + 6 : endStreamPos + 9;
    } else {
      objects[objNum] = _PdfObject(number: objNum, body: raw.substring(bodyStart, nextEndObj));
      searchFrom = nextEndObj + 6;
    }
  }
  return objects;
}

RegExpMatch? _findNextMatch(RegExp pattern, String input, int start) {
  for (final m in pattern.allMatches(input, start)) {
    return m;
  }
  return null;
}

int _findStreamKeyword(String raw, int start, int limit) {
  var pos = start;
  while (pos < limit) {
    final idx = raw.indexOf('stream', pos);
    if (idx < 0 || idx >= limit) return -1;
    final beforeOk = idx == start || _isPdfDelimiterOrSpace(raw.codeUnitAt(idx - 1));
    final afterIdx = idx + 6;
    final afterOk =
        afterIdx < raw.length && (raw.codeUnitAt(afterIdx) == 0x0A || raw.codeUnitAt(afterIdx) == 0x0D);
    if (beforeOk && afterOk) return idx;
    pos = idx + 6;
  }
  return -1;
}

bool _isPdfDelimiterOrSpace(int c) =>
    c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x3E /* > */ || c == 0x5D /* ] */;

({List<_PdfObject> pages, int totalPageCount}) _resolveOrderedPdfPages(Map<int, _PdfObject> objects) {
  // Find root /Pages object (either referenced by /Catalog /Pages or a /Type /Pages without /Parent).
  int? rootPagesId;
  for (final obj in objects.values) {
    if (RegExp(r'/Type\s*/Catalog\b').hasMatch(obj.body)) {
      final m = RegExp(r'/Pages\s+(\d+)\s+\d+\s+R\b').firstMatch(obj.body);
      if (m != null) {
        rootPagesId = int.tryParse(m.group(1)!);
        break;
      }
    }
  }
  if (rootPagesId == null) {
    for (final obj in objects.values) {
      if (_kPdfTypePages.hasMatch(obj.body) && !obj.body.contains('/Parent')) {
        rootPagesId = obj.number;
        break;
      }
    }
  }

  final ordered = <_PdfObject>[];
  var totalPages = 0;
  final visited = <int>{};

  void walkPages(int objNum) {
    if (!visited.add(objNum)) return;
    final obj = objects[objNum];
    if (obj == null) return;
    if (_kPdfTypePage.hasMatch(obj.body)) {
      totalPages++;
      if (ordered.length < _kMaxPdfPages) {
        ordered.add(obj);
      }
      return;
    }
    final kidsMatch = RegExp(r'/Kids\s*\[([\s\S]*?)\]').firstMatch(obj.body);
    if (kidsMatch == null) return;
    for (final ref in _kPdfRef.allMatches(kidsMatch.group(1)!)) {
      final childId = int.tryParse(ref.group(1)!);
      if (childId != null) walkPages(childId);
    }
  }

  if (rootPagesId != null) {
    walkPages(rootPagesId);
  }
  if (totalPages > 0) {
    return (pages: ordered, totalPageCount: totalPages);
  }

  // Fallback: collect all /Type /Page objects sorted by object number.
  final fallback = objects.values.where((o) => _kPdfTypePage.hasMatch(o.body)).toList()
    ..sort((a, b) => a.number.compareTo(b.number));
  return (
    pages: fallback.length > _kMaxPdfPages ? fallback.sublist(0, _kMaxPdfPages) : fallback,
    totalPageCount: fallback.length,
  );
}

List<int> _extractPdfPageContentIds(String pageBody) {
  final arrayMatch = RegExp(r'/Contents\s*\[([\s\S]*?)\]').firstMatch(pageBody);
  if (arrayMatch != null) {
    return [
      for (final m in _kPdfRef.allMatches(arrayMatch.group(1)!)) ?int.tryParse(m.group(1)!),
    ];
  }
  final singleMatch = RegExp(r'/Contents\s+(\d+)\s+\d+\s+R\b').firstMatch(pageBody);
  if (singleMatch != null) {
    final id = int.tryParse(singleMatch.group(1)!);
    if (id != null) return [id];
  }
  return const [];
}

Uint8List _decodeAsciiHex(Uint8List raw, int maxBytes) {
  if (maxBytes <= 0 || raw.isEmpty) return Uint8List(0);
  final builder = BytesBuilder(copy: false);
  final chunk = Uint8List(math.min(maxBytes, 4096));
  var chunkLen = 0;
  var total = 0;
  var highNibble = -1;

  void emitByte(int value) {
    chunk[chunkLen++] = value;
    total++;
    if (chunkLen == chunk.length) {
      builder.add(Uint8List.fromList(chunk));
      chunkLen = 0;
    }
  }

  for (var i = 0; i < raw.length && total < maxBytes; i++) {
    final b = raw[i];
    if (b == 0x3E /* > EOD */) break;
    final int nibble;
    if (b >= 0x30 && b <= 0x39) {
      nibble = b - 0x30;
    } else if (b >= 0x41 && b <= 0x46) {
      nibble = b - 0x41 + 10;
    } else if (b >= 0x61 && b <= 0x66) {
      nibble = b - 0x61 + 10;
    } else {
      continue;
    }
    if (highNibble < 0) {
      highNibble = nibble;
    } else {
      emitByte((highNibble << 4) | nibble);
      highNibble = -1;
    }
  }
  if (highNibble >= 0 && total < maxBytes) {
    emitByte(highNibble << 4);
  }
  if (chunkLen > 0) {
    builder.add(Uint8List.sublistView(chunk, 0, chunkLen));
  }
  return builder.takeBytes();
}

_PdfCMap _parseToUnicodeCMap(String source) {
  final cmap = _PdfCMap();
  for (final block in RegExp(r'beginbfchar([\s\S]*?)endbfchar').allMatches(source)) {
    for (final m in RegExp(r'<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>').allMatches(block.group(1)!)) {
      final srcHex = m.group(1)!.toUpperCase();
      final dst = _decodeHexUtf16Be(m.group(2)!);
      if (dst.isNotEmpty) cmap.singleChar[srcHex] = dst;
    }
  }
  for (final block in RegExp(r'beginbfrange([\s\S]*?)endbfrange').allMatches(source)) {
    final body = block.group(1)!;
    for (final m in RegExp(r'<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>\s*(?:<([0-9A-Fa-f]+)>|\[([\s\S]*?)\])').allMatches(body)) {
      final startHex = m.group(1)!;
      final endHex = m.group(2)!;
      final start = int.tryParse(startHex, radix: 16);
      final end = int.tryParse(endHex, radix: 16);
      if (start == null || end == null || end < start || end - start > 65536) continue;
      final codeLen = math.max(1, startHex.length ~/ 2);
      final singleDst = m.group(3);
      final arrayDst = m.group(4);
      if (singleDst != null) {
        final destStart = int.tryParse(singleDst, radix: 16);
        if (destStart != null && destStart > 0 && destStart <= 0x10FFFF) {
          cmap.ranges.add((start: start, end: end, codeLen: codeLen, destStart: destStart, destArray: null));
        }
      } else if (arrayDst != null) {
        final mapped = [
          for (final h in RegExp(r'<([0-9A-Fa-f]+)>').allMatches(arrayDst)) _decodeHexUtf16Be(h.group(1)!),
        ];
        cmap.ranges.add((start: start, end: end, codeLen: codeLen, destStart: 0, destArray: mapped));
      }
    }
  }
  return cmap;
}

String _decodeHexUtf16Be(String hex) {
  final clean = hex.length.isOdd ? '${hex}0' : hex;
  if (clean.length == 2) {
    final code = int.tryParse(clean, radix: 16);
    return (code != null && _isValidUnicodeScalar(code)) ? String.fromCharCode(code) : '';
  }
  final units = <int>[];
  for (var i = 0; i + 3 < clean.length; i += 4) {
    final unit = int.tryParse(clean.substring(i, i + 4), radix: 16);
    if (unit == null || unit <= 0) continue;
    if (unit >= 0xD800 && unit <= 0xDBFF) {
      if (i + 7 < clean.length) {
        final low = int.tryParse(clean.substring(i + 4, i + 8), radix: 16);
        if (low != null && low >= 0xDC00 && low <= 0xDFFF) {
          units.add(unit);
          units.add(low);
          i += 4;
        }
      }
    } else if (unit < 0xD800 || unit > 0xDFFF) {
      units.add(unit);
    }
  }
  return String.fromCharCodes(units);
}

sealed class _PdfToken {}

class _PdfStringToken extends _PdfToken {
  _PdfStringToken(this.bytes, {required this.isHex});
  final Uint8List bytes;
  final bool isHex;
}

class _PdfArrayToken extends _PdfToken {
  _PdfArrayToken(this.items);
  final List<_PdfToken> items;
}

class _PdfNumberToken extends _PdfToken {
  _PdfNumberToken(this.value);
  final double value;
}

class _PdfNameToken extends _PdfToken {
  _PdfNameToken(this.name);
  final String name;
}

class _PdfOperatorToken extends _PdfToken {
  _PdfOperatorToken(this.op);
  final String op;
}

String _extractPdfContentStreamText(String content, Map<String, _PdfCMap> fontMap) {
  final tokens = _tokenizePdfStream(content);
  final out = StringBuffer();
  var lastCodeUnit = 0;
  var inText = false;
  String? currentFont;
  double? lastTmY;
  final operands = <_PdfToken>[];

  void writeText(String text) {
    if (text.isEmpty) return;
    out.write(text);
    lastCodeUnit = text.codeUnitAt(text.length - 1);
  }

  void emitNewline() {
    if (out.isEmpty || lastCodeUnit == 0x0A) return;
    out.write('\n');
    lastCodeUnit = 0x0A;
  }

  void emitSpaceIfNeeded() {
    if (out.isEmpty) return;
    if (lastCodeUnit != 0x20 && lastCodeUnit != 0x0A && lastCodeUnit != 0x09) {
      out.write(' ');
      lastCodeUnit = 0x20;
    }
  }

  String decodeString(_PdfStringToken tok) {
    final bytes = tok.bytes;
    if (bytes.isEmpty) return '';
    // UTF-16BE BOM inside PDF string.
    if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
      final units = <int>[];
      for (var i = 2; i + 1 < bytes.length; i += 2) {
        units.add((bytes[i] << 8) | bytes[i + 1]);
      }
      return String.fromCharCodes(units);
    }
    final cmap = currentFont == null ? null : fontMap[currentFont];
    if (cmap != null) {
      final mapped = cmap.decodeHexBytes(bytes);
      if (mapped != null) return mapped;
    }
    // Try strict UTF-8 first (supports UTF-8 text streams in modern/synthetic PDFs).
    try {
      return utf8.decode(bytes, allowMalformed: false);
    } on FormatException {
      // Fallback to PDFDocEncoding / Latin-1 printable characters.
      final buf = StringBuffer();
      for (final b in bytes) {
        if (b == 0x09 || b == 0x0A || (b >= 0x20 && b <= 0x7E) || b >= 0xA0) {
          buf.writeCharCode(b);
        }
      }
      return buf.toString();
    }
  }

  for (final tok in tokens) {
    if (tok is! _PdfOperatorToken) {
      operands.add(tok);
      continue;
    }
    final op = tok.op;
    if (op == 'BT') {
      inText = true;
      lastTmY = null;
      operands.clear();
      continue;
    }
    if (op == 'ET') {
      if (inText) emitNewline();
      inText = false;
      operands.clear();
      continue;
    }
    if (!inText) {
      operands.clear();
      continue;
    }

    switch (op) {
      case 'Tf':
        if (operands.length >= 2 && operands[operands.length - 2] is _PdfNameToken) {
          currentFont = (operands[operands.length - 2] as _PdfNameToken).name;
        }
      case 'T*':
        emitNewline();
      case 'Td' || 'TD':
        if (operands.length >= 2 &&
            operands[operands.length - 2] is _PdfNumberToken &&
            operands[operands.length - 1] is _PdfNumberToken) {
          final tx = (operands[operands.length - 2] as _PdfNumberToken).value;
          final ty = (operands[operands.length - 1] as _PdfNumberToken).value;
          if (ty.abs() > 2.0) {
            emitNewline();
          } else if (tx > 4.0) {
            emitSpaceIfNeeded();
          }
        }
      case 'Tm':
        if (operands.length >= 6 && operands[operands.length - 1] is _PdfNumberToken) {
          final y = (operands[operands.length - 1] as _PdfNumberToken).value;
          if (lastTmY != null && (y - lastTmY).abs() > 2.0) {
            emitNewline();
          }
          lastTmY = y;
        }
      case 'Tj':
        if (operands.isNotEmpty && operands.last is _PdfStringToken) {
          writeText(decodeString(operands.last as _PdfStringToken));
        }
      case "'":
        emitNewline();
        if (operands.isNotEmpty && operands.last is _PdfStringToken) {
          writeText(decodeString(operands.last as _PdfStringToken));
        }
      case '"':
        emitNewline();
        if (operands.isNotEmpty && operands.last is _PdfStringToken) {
          writeText(decodeString(operands.last as _PdfStringToken));
        }
      case 'TJ':
        if (operands.isNotEmpty && operands.last is _PdfArrayToken) {
          final arr = operands.last as _PdfArrayToken;
          for (final item in arr.items) {
            if (item is _PdfStringToken) {
              writeText(decodeString(item));
            } else if (item is _PdfNumberToken && item.value <= -180) {
              emitSpaceIfNeeded();
            }
          }
        }
    }
    operands.clear();
  }

  return out
      .toString()
      .replaceAll(RegExp(r'[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]'), '')
      .replaceAll(RegExp(r'[ \t]+\n'), '\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}

List<_PdfToken> _tokenizePdfStream(String s) {
  final tokens = <_PdfToken>[];
  var i = 0;
  final len = s.length;

  _PdfToken? readOne([int depth = 0]) {
    while (i < len) {
      final c = s.codeUnitAt(i);
      if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x0C || c == 0x00) {
        i++;
        continue;
      }
      // PDF comment: % ... EOL
      if (c == 0x25 /* % */) {
        while (i < len && s.codeUnitAt(i) != 0x0A && s.codeUnitAt(i) != 0x0D) {
          i++;
        }
        continue;
      }
      break;
    }
    if (i >= len) return null;

    final c = s.codeUnitAt(i);
    // Literal string (...)
    if (c == 0x28 /* ( */) {
      i++;
      final bytes = <int>[];
      var depth = 1;
      while (i < len && depth > 0) {
        final ch = s.codeUnitAt(i++);
        if (ch == 0x5C /* \ */) {
          if (i >= len) break;
          final esc = s.codeUnitAt(i++);
          switch (esc) {
            case 0x6E: // n
              bytes.add(0x0A);
            case 0x72: // r
              bytes.add(0x0D);
            case 0x74: // t
              bytes.add(0x09);
            case 0x62: // b
              bytes.add(0x08);
            case 0x66: // f
              bytes.add(0x0C);
            case 0x28 || 0x29 || 0x5C:
              bytes.add(esc);
            case 0x0D:
              if (i < len && s.codeUnitAt(i) == 0x0A) i++;
            case 0x0A:
              break;
            default:
              if (esc >= 0x30 && esc <= 0x37) {
                var oct = esc - 0x30;
                for (var k = 0; k < 2 && i < len; k++) {
                  final next = s.codeUnitAt(i);
                  if (next >= 0x30 && next <= 0x37) {
                    oct = (oct << 3) | (next - 0x30);
                    i++;
                  } else {
                    break;
                  }
                }
                bytes.add(oct & 0xFF);
              } else {
                bytes.add(esc & 0xFF);
              }
          }
        } else if (ch == 0x28) {
          depth++;
          bytes.add(ch);
        } else if (ch == 0x29) {
          depth--;
          if (depth > 0) bytes.add(ch);
        } else {
          bytes.add(ch & 0xFF);
        }
      }
      return _PdfStringToken(Uint8List.fromList(bytes), isHex: false);
    }

    // Hex string <...> or dictionary <<...>>
    if (c == 0x3C /* < */) {
      if (i + 1 < len && s.codeUnitAt(i + 1) == 0x3C) {
        i += 2;
        return _PdfOperatorToken('<<');
      }
      i++;
      final hexBuf = StringBuffer();
      while (i < len && s.codeUnitAt(i) != 0x3E /* > */) {
        final ch = s.codeUnitAt(i++);
        if ((ch >= 0x30 && ch <= 0x39) || (ch >= 0x41 && ch <= 0x46) || (ch >= 0x61 && ch <= 0x66)) {
          hexBuf.writeCharCode(ch);
        }
      }
      if (i < len && s.codeUnitAt(i) == 0x3E) i++;
      var hex = hexBuf.toString();
      if (hex.length.isOdd) hex = '${hex}0';
      final bytes = Uint8List(hex.length ~/ 2);
      for (var k = 0; k < bytes.length; k++) {
        bytes[k] = int.parse(hex.substring(k * 2, k * 2 + 2), radix: 16);
      }
      return _PdfStringToken(bytes, isHex: true);
    }

    if (c == 0x3E /* > */) {
      if (i + 1 < len && s.codeUnitAt(i + 1) == 0x3E) {
        i += 2;
        return _PdfOperatorToken('>>');
      }
      i++;
      return _PdfOperatorToken('>');
    }

    // Array [...]
    if (c == 0x5B /* [ */) {
      i++;
      if (depth > _kMaxPdfArrayDepth) {
        // Abort deeply nested arrays cleanly without stack overflow.
        var nested = 1;
        while (i < len && nested > 0) {
          final ch = s.codeUnitAt(i++);
          if (ch == 0x28 /* ( */) {
            var strDepth = 1;
            while (i < len && strDepth > 0) {
              final sc = s.codeUnitAt(i++);
              if (sc == 0x5C /* \ */ && i < len) {
                i++;
              } else if (sc == 0x28) {
                strDepth++;
              } else if (sc == 0x29) {
                strDepth--;
              }
            }
          } else if (ch == 0x5B /* [ */) {
            nested++;
          } else if (ch == 0x5D /* ] */) {
            nested--;
          }
        }
        return _PdfArrayToken(const []);
      }
      final items = <_PdfToken>[];
      while (i < len) {
        while (i < len && (s.codeUnitAt(i) == 0x20 || s.codeUnitAt(i) == 0x09 || s.codeUnitAt(i) == 0x0A || s.codeUnitAt(i) == 0x0D)) {
          i++;
        }
        if (i >= len) break;
        if (s.codeUnitAt(i) == 0x5D /* ] */) {
          i++;
          break;
        }
        final elem = readOne(depth + 1);
        if (elem == null) break;
        items.add(elem);
      }
      return _PdfArrayToken(items);
    }

    if (c == 0x5D /* ] */) {
      i++;
      return _PdfOperatorToken(']');
    }

    // Name /FontName
    if (c == 0x2F /* / */) {
      i++;
      final start = i;
      while (i < len && !_isPdfTokenDelimiter(s.codeUnitAt(i))) {
        i++;
      }
      return _PdfNameToken(s.substring(start, i));
    }

    // Quote text operators: ' and "
    if (c == 0x27 /* ' */ || c == 0x22 /* " */) {
      i++;
      return _PdfOperatorToken(String.fromCharCode(c));
    }

    // Number or operator word
    final start = i;
    while (i < len && !_isPdfTokenDelimiter(s.codeUnitAt(i))) {
      i++;
    }
    final word = s.substring(start, i);
    final numVal = double.tryParse(word);
    if (numVal != null) return _PdfNumberToken(numVal);
    return _PdfOperatorToken(word);
  }

  while (i < len) {
    final tok = readOne();
    if (tok == null) break;
    tokens.add(tok);
  }
  return tokens;
}

bool _isPdfTokenDelimiter(int c) =>
    c == 0x20 ||
    c == 0x09 ||
    c == 0x0A ||
    c == 0x0D ||
    c == 0x0C ||
    c == 0x00 ||
    c == 0x28 ||
    c == 0x29 ||
    c == 0x3C ||
    c == 0x3E ||
    c == 0x5B ||
    c == 0x5D ||
    c == 0x7B ||
    c == 0x7D ||
    c == 0x2F ||
    c == 0x25;

({int readableChars, int nonSpaceChars}) _measurePdfReadability(Iterable<String> texts) {
  var readable = 0;
  var nonSpace = 0;
  for (final text in texts) {
    for (final rune in text.runes) {
      if (rune == 0x20 || rune == 0x09 || rune == 0x0A || rune == 0x0D || rune == 0x3000) continue;
      nonSpace++;
      if ((rune >= 0x30 && rune <= 0x39) || // 0-9
          (rune >= 0x41 && rune <= 0x5A) || // A-Z
          (rune >= 0x61 && rune <= 0x7A) || // a-z
          (rune >= 0x4E00 && rune <= 0x9FFF) || // CJK Unified Ideographs
          (rune >= 0x3400 && rune <= 0x4DBF) || // CJK Extension A
          (rune >= 0x3001 && rune <= 0x303F) || // CJK punctuation
          (rune >= 0xFF01 && rune <= 0xFF5E) || // Full-width forms
          (rune >= 0x0391 && rune <= 0x03C9)) {
        // Greek math letters
        readable++;
      }
    }
  }
  return (readableChars: readable, nonSpaceChars: nonSpace);
}
