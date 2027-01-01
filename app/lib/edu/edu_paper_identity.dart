import 'dart:convert';

import 'package:crypto/crypto.dart';

// Use the display name and ordered source pages, not import time, a temporary file path or a
// decoded PDF's warning text. JSON keeps page breaks distinct.
String eduPaperTag(String fileName, Iterable<String> pages) {
  final content = [for (final text in pages) text.replaceAll('\r\n', '\n').replaceAll('\r', '\n')];
  return sha256.convert(utf8.encode(jsonEncode([fileName.trim(), content]))).toString().substring(0, 16);
}
