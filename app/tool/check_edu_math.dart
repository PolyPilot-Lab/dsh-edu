// Check the whiteboard against a JSON corpus of [reference, answer, expected]
// rows, e.g. the study ledger's test/board/fixtures/real_equivalence.json.
// Pure Dart so this can run against the corpus from a separate checkout.
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/board/edu_math_expr.dart';

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln('Usage: dart tool/check_edu_math.dart <cases.json>');
    exitCode = 64;
    return;
  }
  final rows = jsonDecode(File(args.single).readAsStringSync()) as List;
  if (rows.isEmpty) throw const FormatException('Expected at least one grading case');
  var failed = 0;
  for (final row in rows) {
    final [String reference, String answer, expected] = row as List;
    final result = EduMathVerifier.checkEquivalence(reference, answer);
    // A domain that cannot be resolved may go to self-check but never earn credit.
    if (expected == 'no-credit' ? result.equivalent == true : result.equivalent != expected) {
      stderr.writeln('$reference ↔ $answer: expected $expected, got ${result.equivalent} (${result.reason})');
      failed++;
    }
  }
  stdout.writeln('${rows.length - failed}/${rows.length} grading cases passed');
  if (failed != 0) exitCode = 1;
}
