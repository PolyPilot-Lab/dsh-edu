import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_app/edu/edu_material_parser.dart';
import 'package:flutter_test/flutter_test.dart';

const _first = 'BT /F1 12 Tf (First readable page) Tj ET';
const _last = 'BT /F1 12 Tf (Last readable page) Tj ET';
const _image = 'q /Im0 Do Q';
const _blank = 'q Q';

// Minimal uncompressed page tree with a one-pixel image and ASCII content streams.
Uint8List _pdf(List<String> streams) {
  final kids = [for (var i = 0; i < streams.length; i++) '${5 + 2 * i} 0 R'].join(' ');
  final pdf = StringBuffer()
    ..writeln('%PDF-1.4')
    ..writeln('1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj')
    ..writeln('2 0 obj << /Type /Pages /Count ${streams.length} /Kids [$kids] >> endobj')
    ..writeln('3 0 obj << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> endobj')
    ..writeln(
      '4 0 obj << /Type /XObject /Subtype /Image /Width 1 /Height 1 '
      '/ColorSpace /DeviceGray /BitsPerComponent 8 /Length 1 >>\nstream\nX\nendstream\nendobj',
    );
  for (var i = 0; i < streams.length; i++) {
    final id = 5 + 2 * i;
    final content = streams[i];
    pdf
      ..writeln(
        '$id 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 600 800] '
        '/Resources << /Font << /F1 3 0 R >> /XObject << /Im0 4 0 R >> >> '
        '/Contents ${id + 1} 0 R >> endobj',
      )
      ..writeln('${id + 1} 0 obj << /Length ${content.length} >>\nstream\n$content\nendstream\nendobj');
  }
  return latin1.encode('$pdf%%EOF\n');
}

void main() {
  test('image-only middle page is reported without renumbering readable pages', () {
    final result = extractMaterialBytes('mixed.pdf', _pdf([_first, _image, _last]));

    expect(result.pages.map((p) => p.pageNumber), [1, 3]);
    expect(result.pages.map((p) => p.label), ['第 1 页', '第 3 页']);
    expect(result.pages.map((p) => p.text), ['First readable page', 'Last readable page']);
    expect(result.truncated, isFalse);
    expect(result.warning, contains('第 2 页未提取到文字'));
    expect(result.warning, isNot(contains('扫描件')));
    expect(result.warning, isNot(contains('OCR')));
  });

  test('blank pages are identified by number without guessing why', () {
    final result = extractMaterialBytes('blanks.pdf', _pdf([_blank, _first, _blank]));

    expect(result.pages.single.pageNumber, 2);
    expect(result.warning, contains('第 1、3 页未提取到文字'));
    expect(result.warning, isNot(contains('扫描件')));
    expect(result.truncated, isFalse);
  });

  test('page and character limits preserve missing-page warnings within the inspected range', () {
    final result = extractMaterialBytes(
      'limited.pdf',
      _pdf([_first, _image, ...List.filled(197, _last), _blank, _image]),
      maxChars: 5,
    );

    expect(result.pages.single.text, 'First');
    expect(result.truncated, isTrue);
    expect(result.sourcePageCount, 201);
    expect(result.inspectedPageCount, 200);
    expect(result.extractableTextPageCount, 198);
    expect(result.warning, contains('共 201 页'));
    expect(result.warning, contains('第 2、200 页未提取到文字'));
    expect(result.warning, contains('仅处理了前 200 页'));
    expect(result.warning, contains('正文仅保留前 5 字'));
    expect(result.warning, isNot(contains('200、201')));
  });

  test('page limit only flags actual overflow', () {
    final exact = extractMaterialBytes('exact.pdf', _pdf(List.filled(200, _first)));
    expect(exact.pages, hasLength(200));
    expect(exact.truncated, isFalse);
    expect(exact.warning, isNull);

    final over = extractMaterialBytes('over.pdf', _pdf([...List.filled(200, _first), _last]));
    expect(over.pages, hasLength(200));
    expect(over.pages.last.pageNumber, 200);
    expect(over.truncated, isTrue);
    expect(over.warning, '仅处理了前 200 页');
  });

  test('stream-only fallback counts only extra readable streams toward overflow', () {
    final pdf = StringBuffer('%PDF-1.4\n');
    void writeStream(int id, String content) {
      pdf.writeln('$id 0 obj << /Length ${content.length} >>\nstream\n$content\nendstream\nendobj');
    }

    for (var i = 1; i <= 200; i++) {
      writeStream(i, _first);
    }
    writeStream(201, _blank);
    final exact = extractMaterialBytes('streams.pdf', latin1.encode('$pdf%%EOF'));
    expect(exact.warning, isNull);
    expect(exact.truncated, isFalse);

    writeStream(202, _last);
    final over = extractMaterialBytes('streams.pdf', latin1.encode('$pdf%%EOF'));
    expect(over.pages, hasLength(200));
    expect(over.warning, '仅处理了前 200 页');
    expect(over.truncated, isTrue);
  });

  test('fully image-only documents keep existing extraction guidance', () {
    final result = extractMaterialBytes('images.pdf', _pdf([_image, _image]));
    expect(result.pages, isEmpty);
    expect(result.warning, kEduPdfScannedWarning);
    expect(result.truncated, isFalse);
  });
}
