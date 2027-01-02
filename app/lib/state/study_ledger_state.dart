// Reactive state and atomic local writer for the on-device DSH-EDU study ledger
// (`$DSH_HOME/dsh-edu/ledger.json`, shared with the dsh-edu skill's `ledger.mjs`).
// Enforces the exact same anti-self-deception invariant on client-native writes.
// Kept free of `lib/ui/` imports to satisfy `test/arch/import_direction_test.dart`.

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../board/edu_board_archive.dart' show EduBoardRetestHistory;
import '../share_code/guest_fs.dart';
import 'composer_insert.dart';
import 'sessions_state.dart';

/// Spaced-retest intervals in days by review stage (0 -> 1d, 1 -> 3d, 2 -> 7d, 3 -> 14d).
const List<int> studyRetestIntervalDays = [1, 3, 7, 14];

/// One item's status in `ledger.mjs`. Names mirror the script's strings.
enum StudyItemStatus {
  unattempted,
  viewed,
  assistedOrGap,
  selfChecked,
  needsReview,
  independentPass,
  missingSource;

  static StudyItemStatus parse(Object? raw) => switch (raw) {
    'viewed' => viewed,
    'assisted_or_gap' => assistedOrGap,
    'self_checked' => selfChecked,
    'needs_review' => needsReview,
    'independent_pass' => independentPass,
    'missing_source' => missingSource,
    _ => unattempted,
  };

  /// Exact status string written to `ledger.json` (shared with `ledger.mjs`).
  String get wireValue => switch (this) {
    unattempted => 'unattempted',
    viewed => 'viewed',
    assistedOrGap => 'assisted_or_gap',
    selfChecked => 'self_checked',
    needsReview => 'needs_review',
    independentPass => 'independent_pass',
    missingSource => 'missing_source',
  };

  /// Same pending rule as `ledger.mjs list --pending`: everything that is
  /// neither an unassisted pass nor a self-checked essay.
  bool get pending => this != independentPass && this != selfChecked;

  /// The short status mark shown beside an item.
  String get badge => switch (this) {
    unattempted => '○ 未做',
    viewed || assistedOrGap || needsReview => '◐ 受助或有漏',
    independentPass => '✓ 独立过',
    missingSource => '？ 缺资料',
    selfChecked => '已自核',
  };
}

String? _trimOrNull(Object? raw) {
  if (raw is! String) return null;
  final s = raw.trim();
  return s.isEmpty ? null : s;
}

/// Formats [dt] as UTC millisecond ISO-8601 (`YYYY-MM-DDTHH:mm:ss.sssZ`),
/// matching Node `ledger.mjs` `Date.prototype.toISOString()`.
String _formatUtcMillisIso(DateTime dt) =>
    DateTime.fromMillisecondsSinceEpoch(dt.toUtc().millisecondsSinceEpoch, isUtc: true).toIso8601String();

int _compareIsoTimestamps(String a, String b) {
  final aTime = DateTime.tryParse(a)?.toUtc();
  final bTime = DateTime.tryParse(b)?.toUtc();
  if (aTime != null && bTime != null) return aTime.compareTo(bTime);
  if (aTime != null) return 1;
  if (bTime != null) return -1;
  return a.compareTo(b);
}

/// One ledger entry; [key] is the skill's `<科目>/<原卷或页题号>`.
class StudyLedgerItem {
  const StudyLedgerItem({
    required this.key,
    required this.subject,
    required this.title,
    required this.sessionId,
    required this.status,
    required this.assisted,
    required this.updatedAt,
    this.source,
    this.note,
    this.sourceRef,
    this.boardId,
    this.mistake,
    this.nextReviewAt,
    this.reviewStage = 0,
    this.seenAnswer = false,
    this.variantOf,
    this.structure,
    this.clearedBy,
  });

  static StudyLedgerItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final rawKey = raw['key'];
    if (rawKey is! String) return null;
    final key = rawKey.trim();
    if (key.isEmpty) return null;
    final slash = key.indexOf('/');
    final split = slash > 0 && slash < key.length - 1;
    final subject = split ? key.substring(0, slash).trim() : '';
    final title = split ? key.substring(slash + 1).trim() : key;
    final sessionId = raw['sessionId'];
    final updatedAt = raw['updatedAt'];
    final rawStage = raw['reviewStage'];
    final reviewStage = rawStage is num && rawStage.isFinite
        ? rawStage.floor().clamp(0, studyRetestIntervalDays.length - 1)
        : 0;
    return StudyLedgerItem(
      key: key,
      subject: subject.isEmpty ? '未分科' : subject,
      title: title.isEmpty ? key : title,
      sessionId: sessionId is String ? sessionId.trim() : '',
      status: StudyItemStatus.parse(raw['status']),
      assisted: raw['assisted'] == true,
      updatedAt: updatedAt is String ? updatedAt : '',
      source: _trimOrNull(raw['source']),
      note: _trimOrNull(raw['note']),
      sourceRef: _trimOrNull(raw['sourceRef']),
      boardId: _trimOrNull(raw['boardId']),
      mistake: _trimOrNull(raw['mistake']),
      nextReviewAt: _trimOrNull(raw['nextReviewAt']),
      reviewStage: reviewStage,
      seenAnswer: raw['seenAnswer'] == true,
      variantOf: _trimOrNull(raw['variantOf']),
      structure: _trimOrNull(raw['structure']),
      clearedBy: _trimOrNull(raw['clearedBy']),
    );
  }

  final String key;
  final String subject;
  final String title;
  final String sessionId;
  final StudyItemStatus status;
  final bool assisted;

  /// ISO-8601 UTC timestamp written by `ledger.mjs` or [StudyLedgerLocalWriter].
  final String updatedAt;
  final String? source;
  final String? note;

  /// Provenance anchor (e.g. textbook/slide/exam page reference).
  final String? sourceRef;

  /// Linked interactive whiteboard document id, if any.
  final String? boardId;

  /// Concise attribution of the first substantive mistake on this item.
  final String? mistake;

  /// Scheduled ISO-8601 timestamp for the next spaced retest (`1d -> 3d -> 7d -> 14d`).
  final String? nextReviewAt;

  /// Spaced-retest stage (`0..3`).
  final int reviewStage;

  final bool seenAnswer;
  final String? variantOf;
  final String? structure;
  final String? clearedBy;

  bool get pending => status.pending;

  // Passing a variant clears the old flags, but does not unsee the original.
  bool get canRetestOriginal =>
      !assisted &&
      !seenAnswer &&
      clearedBy == null &&
      (status == StudyItemStatus.unattempted || status == StudyItemStatus.independentPass);

  /// Whether [nextReviewAt] is set and due at or before [now] (defaults to `DateTime.now()`).
  bool isDueForRetest([DateTime? now]) {
    final raw = nextReviewAt;
    if (raw == null || raw.isEmpty) return false;
    final dueAt = DateTime.tryParse(raw);
    if (dueAt == null) return false;
    final refNow = (now ?? DateTime.now()).toUtc();
    return !dueAt.toUtc().isAfter(refNow);
  }

  /// 科目·题号 for capsules; a key without a subject shows as written.
  String get label => key.replaceFirst('/', '·');
}

/// A subject's items in ledger order (原序).
class StudyLedgerSubject {
  const StudyLedgerSubject({required this.name, required this.items});

  final String name;
  final List<StudyLedgerItem> items;

  int get pendingCount => items.where((item) => item.pending).length;
}

class StudyLedger {
  const StudyLedger({this.items = const []});

  static const empty = StudyLedger();

  /// Ledger insertion order: 「全部原序」 and the subject groups keep it.
  final List<StudyLedgerItem> items;

  bool get isEmpty => items.isEmpty;
  bool get isNotEmpty => items.isNotEmpty;

  Iterable<StudyLedgerItem> get pendingItems => items.where((item) => item.pending);

  int get pendingCount => pendingItems.length;

  /// Items whose scheduled spaced retest is due at or before [now].
  Iterable<StudyLedgerItem> dueRetestItems([DateTime? now]) =>
      items.where((item) => item.isDueForRetest(now));

  int dueRetestCount([DateTime? now]) => dueRetestItems(now).length;

  StudyLedgerItem? findByKey(String key) {
    final needle = key.trim();
    for (final item in items) {
      if (item.key == needle) return item;
    }
    return null;
  }

  /// 「继续上次」: the most recently touched pending item, or the most
  /// recently touched item when everything is already passed/self-checked.
  StudyLedgerItem? get resumeItem {
    StudyLedgerItem? latest(Iterable<StudyLedgerItem> pool) {
      StudyLedgerItem? best;
      for (final item in pool) {
        if (best == null || _compareIsoTimestamps(item.updatedAt, best.updatedAt) > 0) best = item;
      }
      return best;
    }

    return latest(pendingItems) ?? latest(items);
  }

  /// Subjects in first-seen order; items keep their ledger order.
  List<StudyLedgerSubject> get subjects {
    final grouped = <String, List<StudyLedgerItem>>{};
    for (final item in items) {
      grouped.putIfAbsent(item.subject, () => []).add(item);
    }
    return [
      for (final entry in grouped.entries) StudyLedgerSubject(name: entry.key, items: List.unmodifiable(entry.value)),
    ];
  }

  /// Parses the ledger document; anything malformed is an empty ledger.
  static StudyLedger parse(String? source) {
    if (source == null || source.trim().isEmpty) return empty;
    try {
      final decoded = jsonDecode(source);
      if (decoded is! Map || decoded['v'] != 1) return empty;
      final rawItems = decoded['items'];
      if (rawItems is! List) return empty;
      final items = <StudyLedgerItem>[];
      for (final raw in rawItems) {
        if (StudyLedgerItem.fromJson(raw) case final item?) items.add(item);
      }
      return StudyLedger(items: List.unmodifiable(items));
    } on FormatException {
      return empty;
    }
  }
}

/// Monotonic revision counter watched by [studyLedgerProvider] so client-native
/// writes refresh the UI immediately without waiting for a session switch.
class StudyLedgerRevision extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

final studyLedgerRevisionProvider = NotifierProvider<StudyLedgerRevision, int>(
  StudyLedgerRevision.new,
);

/// Immediately triggers [studyLedgerProvider] to re-read `ledger.json`.
/// Accepts a [WidgetRef], [Ref], or [ProviderContainer].
void bumpStudyLedger(Object ref) {
  switch (ref) {
    case final WidgetRef r:
      r.read(studyLedgerRevisionProvider.notifier).bump();
    case final Ref r:
      r.read(studyLedgerRevisionProvider.notifier).bump();
    case final ProviderContainer c:
      c.read(studyLedgerRevisionProvider.notifier).bump();
    default:
      throw ArgumentError.value(ref, 'ref', 'Expected WidgetRef, Ref, or ProviderContainer');
  }
}

/// Desktop hosts override only the ledger location, never the guest filesystem.
final studyLedgerFileProvider = FutureProvider<File?>((ref) async {
  final fs = await ref.watch(guestFsProvider.future);
  return fs?.file(StudyLedgerLocalWriter._ledgerGuestPath);
});

/// Reads the same file as the engine's ledger script.
/// Tests override it with a fixed [StudyLedger].
final studyLedgerProvider = FutureProvider.autoDispose<StudyLedger>((ref) async {
  // Switching conversations or bumping revision re-reads ledger.json immediately.
  ref.watch(currentSessionProvider);
  ref.watch(studyLedgerRevisionProvider);
  final file = await ref.watch(studyLedgerFileProvider.future);
  if (file == null) return StudyLedger.empty;
  try {
    if (!file.existsSync()) return StudyLedger.empty;
    return StudyLedger.parse(file.readAsStringSync());
  } catch (_) {
    // Unreadable or corrupt external file: degrade to an empty ledger.
    return StudyLedger.empty;
  }
});

/// Outcome of a local atomic write to `ledger.json`.
class StudyLedgerWriteResult {
  const StudyLedgerWriteResult({
    required this.ok,
    this.item,
    this.blocked,
    this.error,
    this.message,
  });

  final bool ok;
  final StudyLedgerItem? item;

  /// Non-null when the anti-self-deception guardrail rejected the transition
  /// (`'assisted_attempt'`, `'same_key_variant'`, `'not_independent_pass'`,
  /// `'retest_owner_mismatch'`, or `'stale_retest'`).
  final String? blocked;
  final String? error;
  final String? message;
}

/// Client-native atomic writer for `$DSH_HOME/dsh-edu/ledger.json`.
/// Enforces the exact same anti-self-deception invariant as `ledger.mjs` and
/// coordinates via the same `.lock` + atomic-rename protocol.
class StudyLedgerLocalWriter {
  StudyLedgerLocalWriter({
    required Future<GuestFs?> Function() resolveFs,
    this.onChanged,
    DateTime Function()? clock,
  }) : resolveFile = (() async => (await resolveFs())?.file(_ledgerGuestPath)),
       _clock = clock ?? DateTime.now;

  StudyLedgerLocalWriter.forFile({
    required this.resolveFile,
    this.onChanged,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Convenience constructor bound to a fixed [GuestFs] instance (handy in tests).
  StudyLedgerLocalWriter.forFs(
    GuestFs fs, {
    this.onChanged,
    DateTime Function()? clock,
  }) : resolveFile = (() async => fs.file(_ledgerGuestPath)),
       _clock = clock ?? DateTime.now;

  static const _ledgerGuestPath = '${GuestFs.dshHome}/dsh-edu/ledger.json';
  static const _staleLockMs = 10000;
  static const _lockTimeoutMs = 2000;
  static final _rng = Random.secure();

  final Future<File?> Function() resolveFile;
  final void Function()? onChanged;
  final DateTime Function() _clock;

  static bool _hasViewedOrAssisted(Map<String, Object?> item) =>
      item['assisted'] == true || item['seenAnswer'] == true || item['status'] == 'viewed';

  static String _addDaysIso(DateTime utcNow, int days) =>
      _formatUtcMillisIso(utcNow.toUtc().add(Duration(days: days)));

  static bool _isLockExistsError(FileSystemException e) {
    final code = e.osError?.errorCode;
    if (Platform.isWindows) {
      // ERROR_FILE_EXISTS (80) / ERROR_ALREADY_EXISTS (183)
      return code == 80 || code == 183;
    }
    // POSIX EEXIST (17 on macOS / Linux / iOS / Android)
    return code == 17;
  }

  static String _randomLockToken() {
    final a = _rng.nextInt(1 << 32).toRadixString(16).padLeft(8, '0');
    final b = _rng.nextInt(1 << 32).toRadixString(16).padLeft(8, '0');
    return '$pid:$a$b';
  }

  static void _applyMetadata(
    Map<String, Object?> item, {
    String? sessionId,
    String? source,
    String? sourceRef,
    String? boardId,
    String? note,
    String? mistake,
  }) {
    if (sessionId != null && sessionId.trim().isNotEmpty) item['sessionId'] = sessionId.trim();
    if (source != null && source.trim().isNotEmpty) item['source'] = source.trim();
    if (sourceRef != null && sourceRef.trim().isNotEmpty) item['sourceRef'] = sourceRef.trim();
    if (boardId != null && boardId.trim().isNotEmpty) item['boardId'] = boardId.trim();
    if (mistake != null && mistake.trim().isNotEmpty) item['mistake'] = mistake.trim();
    if (note != null && note.trim().isNotEmpty) item['note'] = note.trim();
  }

  static Map<String, Object?>? _findItem(List<Map<String, Object?>> items, String key) {
    for (final item in items) {
      if (item['key'] == key) return item;
    }
    return null;
  }

  static Map<String, Object?> _findOrCreate(
    List<Map<String, Object?>> items,
    String key,
    String nowIso, {
    String? sessionId,
    String? source,
    String? sourceRef,
    String? boardId,
    String? note,
    String? mistake,
  }) {
    var item = _findItem(items, key);
    if (item == null) {
      item = <String, Object?>{
        'key': key,
        'sessionId': sessionId?.trim() ?? '',
        'status': 'unattempted',
        'assisted': false,
        'updatedAt': nowIso,
      };
      items.add(item);
    } else {
      item['updatedAt'] = nowIso;
    }
    _applyMetadata(
      item,
      sessionId: sessionId,
      source: source,
      sourceRef: sourceRef,
      boardId: boardId,
      note: note,
      mistake: mistake,
    );
    return item;
  }

  Future<StudyLedgerWriteResult> _mutate(
    StudyLedgerWriteResult? Function(List<Map<String, Object?>> items, DateTime utcNow, String nowIso) fn, {
    DateTime? now,
  }) async {
    final file = await resolveFile();
    if (file == null) return const StudyLedgerWriteResult(ok: false, error: 'no_guest_fs');
    final lockFile = File('${file.path}.lock');
    final lockToken = _randomLockToken();
    final deadline = DateTime.now().millisecondsSinceEpoch + _lockTimeoutMs;

    // Cross-process O_EXCL lock acquisition mirroring `ledger.mjs` `openSync(lockPath, "wx")`.
    var lockAcquired = false;
    var tokenWritten = false;
    try {
      file.parent.createSync(recursive: true);

      while (true) {
        try {
          lockFile.createSync(exclusive: true);
          lockAcquired = true;
          lockFile.writeAsStringSync('$lockToken\n', flush: true);
          tokenWritten = true;
          break;
        } on FileSystemException catch (e) {
          if (lockAcquired) {
            return StudyLedgerWriteResult(ok: false, error: 'ledger_lock_write_failed: $e');
          }
          if (!_isLockExistsError(e)) {
            return StudyLedgerWriteResult(ok: false, error: 'ledger_lock_failed: $e');
          }
          try {
            if (lockFile.existsSync()) {
              final ageMs =
                  DateTime.now().millisecondsSinceEpoch - lockFile.lastModifiedSync().millisecondsSinceEpoch;
              if (ageMs > _staleLockMs) {
                lockFile.deleteSync();
                continue;
              }
            }
          } catch (_) {}
          if (DateTime.now().millisecondsSinceEpoch >= deadline) {
            return const StudyLedgerWriteResult(ok: false, error: 'ledger_lock_timeout');
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      }

      Map<String, Object?> doc;
      if (!file.existsSync()) {
        doc = <String, Object?>{'v': 1, 'items': <Object?>[]};
      } else {
        final decoded = jsonDecode(file.readAsStringSync());
        if (decoded is! Map || decoded['v'] != 1 || decoded['items'] is! List) {
          return const StudyLedgerWriteResult(ok: false, error: 'invalid_ledger_format');
        }
        doc = Map<String, Object?>.from(decoded);
      }

      final rawItems = doc['items']! as List;
      final items = <Map<String, Object?>>[
        for (final entry in rawItems)
          if (entry is Map) Map<String, Object?>.from(entry),
      ];

      final utcNow = (now ?? _clock()).toUtc();
      final nowIso = _formatUtcMillisIso(utcNow);
      final result = fn(items, utcNow, nowIso);
      // No matching history: leave the file (including an absent ledger) alone.
      if (result == null) return const StudyLedgerWriteResult(ok: true);
      if (!result.ok) {
        return result;
      }

      doc['v'] = 1;
      doc['items'] = items;

      final suffix = '$pid.${DateTime.now().microsecondsSinceEpoch}.${_rng.nextInt(1 << 32).toRadixString(16)}';
      final tmp = File('${file.path}.tmp.$suffix');
      final payload = '${const JsonEncoder.withIndent('  ').convert(doc)}\n';
      try {
        tmp.createSync(exclusive: true);
        tmp.writeAsStringSync(payload, flush: true);
        tmp.renameSync(file.path);
      } catch (err) {
        try {
          if (tmp.existsSync()) tmp.deleteSync();
        } catch (_) {}
        return StudyLedgerWriteResult(ok: false, error: 'write_failed: $err');
      }

      onChanged?.call();
      return result;
    } on FormatException {
      return const StudyLedgerWriteResult(ok: false, error: 'invalid_ledger_format');
    } on FileSystemException catch (e) {
      return StudyLedgerWriteResult(ok: false, error: 'ledger_lock_failed: $e');
    } catch (err) {
      return StudyLedgerWriteResult(ok: false, error: '$err');
    } finally {
      if (lockAcquired) {
        try {
          if (lockFile.existsSync()) {
            final current = lockFile.readAsStringSync().trim();
            if ((!tokenWritten && (current.isEmpty || lockToken.startsWith(current))) || current == lockToken) {
              lockFile.deleteSync();
            }
          }
        } catch (_) {}
      }
    }
  }

  /// Marks an item as viewed (answer or original source opened before answering).
  Future<StudyLedgerWriteResult> recordView({
    required String key,
    Iterable<String> relatedKeys = const [],
    String? sessionId,
    String? source,
    String? sourceRef,
    String? boardId,
    String? note,
    String? mistake,
    DateTime? now,
  }) async {
    final trimmedKey = key.trim();
    if (trimmedKey.isEmpty) return const StudyLedgerWriteResult(ok: false, error: 'missing_key');
    return _mutate((items, utcNow, nowIso) {
      final keys = {trimmedKey, ...relatedKeys.map((k) => k.trim())}..remove('');
      for (final viewedKey in keys) {
        final item = _findOrCreate(
          items,
          viewedKey,
          nowIso,
          sessionId: sessionId,
          source: source,
          sourceRef: sourceRef,
          boardId: boardId,
          note: note,
          mistake: mistake,
        );
        item['seenAnswer'] = true;
        final status = item['status'];
        if (status == 'unattempted') {
          item['status'] = 'viewed';
        } else if (status == 'assisted_or_gap' || status == 'needs_review') {
          item['assisted'] = true;
        }
      }
      return StudyLedgerWriteResult(ok: true, item: StudyLedgerItem.fromJson(_findItem(items, trimmedKey)));
    }, now: now);
  }

  /// A wrong choice or a hint affects both keys in the same transaction.
  Future<StudyLedgerWriteResult> recordGateExposure({
    required String variantKey,
    required String originalKey,
    required bool needsReview,
    required String boardId,
    String? sessionId,
    String? mistake,
  }) {
    return _mutate((items, utcNow, nowIso) {
      for (final key in {variantKey, originalKey}) {
        final item = _findOrCreate(
          items,
          key,
          nowIso,
          sessionId: sessionId,
          boardId: boardId,
          mistake: mistake,
          note: needsReview ? '白板闭卷复测待复习' : '白板闭卷复测查看提示',
        );
        item['assisted'] = true;
        if (needsReview) {
          item['status'] = 'needs_review';
          item['reviewStage'] = 0;
          item.remove('nextReviewAt');
        } else if (item['status'] != 'independent_pass' && item['status'] != 'needs_review') {
          item['status'] = 'assisted_or_gap';
        }
      }
      return StudyLedgerWriteResult(ok: true, item: StudyLedgerItem.fromJson(_findItem(items, variantKey)));
    });
  }

  /// Marks an item as assisted (hint or walkthrough used before independent answer).
  Future<StudyLedgerWriteResult> recordAssist({
    required String key,
    String? sessionId,
    String? source,
    String? sourceRef,
    String? boardId,
    String? note,
    String? mistake,
    DateTime? now,
  }) async {
    final trimmedKey = key.trim();
    if (trimmedKey.isEmpty) return const StudyLedgerWriteResult(ok: false, error: 'missing_key');
    return _mutate((items, utcNow, nowIso) {
      final item = _findOrCreate(
        items,
        trimmedKey,
        nowIso,
        sessionId: sessionId,
        source: source,
        sourceRef: sourceRef,
        boardId: boardId,
        note: note,
        mistake: mistake,
      );
      item['assisted'] = true;
      if (item['status'] != 'independent_pass') {
        item['status'] = 'assisted_or_gap';
      }
      return StudyLedgerWriteResult(ok: true, item: StudyLedgerItem.fromJson(item));
    }, now: now);
  }

  /// Before replacing an old board, carry only exposure forward under the
  /// visible prompt's key. Never move a pass or rewrite an explicit alias.
  Future<StudyLedgerWriteResult> preserveRetestHistory(EduBoardRetestHistory history) =>
      _mutate((items, utcNow, nowIso) {
        bool belongsToBoard(Map<String, Object?>? item) =>
            item != null &&
            item['boardId'] == history.boardId &&
            _trimOrNull(item['sessionId']) == history.sessionId;

        // A successful no-op would let the page replace a sessionless legacy
        // fence, destroying the evidence its actual owner needs on replay.
        const mismatch = StudyLedgerWriteResult(ok: false, blocked: 'retest_owner_mismatch');
        final original = _findItem(items, history.original);
        if (original?['boardId'] == history.boardId && !belongsToBoard(original)) return mismatch;
        var changed = false;
        for (final entry in history.aliases.entries) {
          final old = _findItem(items, entry.key);
          if (old == null || old['boardId'] != history.boardId || !_hasViewedOrAssisted(old)) continue;
          if (old['variantOf'] != null && old['variantOf'] != history.original) continue;
          if (!belongsToBoard(old) || !belongsToBoard(original)) return mismatch;
          final existing = _findItem(items, entry.value);
          if (existing != null && _hasViewedOrAssisted(existing)) continue;
          final item = existing ?? _findOrCreate(
            items,
            entry.value,
            _trimOrNull(old['updatedAt']) ?? nowIso,
            sessionId: history.sessionId,
            boardId: history.boardId,
          );
          item['variantOf'] = history.original;
          if (old['seenAnswer'] == true || old['status'] == 'viewed') item['seenAnswer'] = true;
          if (old['assisted'] == true) item['assisted'] = true;
          if (item['status'] == 'unattempted') {
            item['status'] = item['assisted'] == true ? 'assisted_or_gap' : 'viewed';
          }
          changed = true;
        }
        return changed ? const StudyLedgerWriteResult(ok: true) : null;
      });

  /// Marks an item `independent_pass` ONLY if unassisted & unseen (or via an unseen
  /// structurally distinct variant passing `--variant-of`). Rejects without writing
  /// when the anti-self-deception invariant would be violated.
  Future<StudyLedgerWriteResult> recordIndependentPass({
    required String key,
    String? sessionId,
    String? source,
    String? sourceRef,
    String? boardId,
    String? note,
    String? mistake,
    String? variantOf,
    String? structure,
    DateTime? now,
  }) async {
    final trimmedKey = key.trim();
    if (trimmedKey.isEmpty) return const StudyLedgerWriteResult(ok: false, error: 'missing_key');
    final trimmedVariantOf = variantOf?.trim() ?? '';
    final trimmedStructure = structure?.trim() ?? '';

    return _mutate((items, utcNow, nowIso) {
      final existing = _findItem(items, trimmedKey);
      if (existing != null && _hasViewedOrAssisted(existing)) {
        return StudyLedgerWriteResult(
          ok: false,
          blocked: 'assisted_attempt',
          item: StudyLedgerItem.fromJson(existing),
          message: '本轮已查看提示、原页或答案，不能在原题直接记为独立过；请出换结构新题（新 --key 并传 --variant-of）零求助通过后再记独立过。',
        );
      }
      if (trimmedVariantOf.isNotEmpty && trimmedVariantOf == trimmedKey) {
        return StudyLedgerWriteResult(
          ok: false,
          blocked: 'same_key_variant',
          item: existing == null ? null : StudyLedgerItem.fromJson(existing),
          message: '换新题复测的 --variant-of 不能与当前 --key 相同，请使用新的变式题号。',
        );
      }

      if (trimmedVariantOf.isNotEmpty && existing != null && existing['status'] != 'unattempted') {
        final orig = _findItem(items, trimmedVariantOf);
        if (existing['variantOf'] == trimmedVariantOf &&
            existing['status'] == 'independent_pass' &&
            (orig == null || (orig['status'] == 'independent_pass' && !_hasViewedOrAssisted(orig)))) {
          return StudyLedgerWriteResult(ok: true, item: StudyLedgerItem.fromJson(existing));
        }
        return StudyLedgerWriteResult(
          ok: false,
          blocked: 'used_variant',
          item: StudyLedgerItem.fromJson(existing),
          message: '该变式已做过，请换一道新变式复测。',
        );
      }
      final wasIndependentPass = existing?['status'] == 'independent_pass';
      final item = _findOrCreate(
        items,
        trimmedKey,
        nowIso,
        sessionId: sessionId,
        source: source,
        sourceRef: sourceRef,
        boardId: boardId,
        note: note,
        mistake: mistake,
      );
      item['status'] = 'independent_pass';
      item['assisted'] = false;
      item.remove('seenAnswer');
      if (!wasIndependentPass || item['nextReviewAt'] is! String) {
        _scheduleReview(item, utcNow, 0);
      }
      if (trimmedVariantOf.isNotEmpty) item['variantOf'] = trimmedVariantOf;
      if (trimmedStructure.isNotEmpty) item['structure'] = trimmedStructure;

      if (trimmedVariantOf.isNotEmpty) {
        final orig = _findItem(items, trimmedVariantOf);
        if (orig != null &&
            (orig['status'] != StudyItemStatus.independentPass.wireValue || _hasViewedOrAssisted(orig))) {
          orig['status'] = StudyItemStatus.independentPass.wireValue;
          orig['assisted'] = false;
          orig.remove('seenAnswer');
          orig['clearedBy'] = trimmedKey;
          _scheduleReview(orig, utcNow, 0);
          orig['updatedAt'] = nowIso;
        }
      }
      return StudyLedgerWriteResult(ok: true, item: StudyLedgerItem.fromJson(item));
    }, now: now);
  }

  /// Records an essay self-check (`self_checked` when unassisted and [ok] is true;
  /// stays `assisted_or_gap` if previously assisted/viewed; `needs_review` if [ok] is false).
  Future<StudyLedgerWriteResult> recordSelfCheck({
    required String key,
    bool ok = true,
    String? sessionId,
    String? source,
    String? sourceRef,
    String? boardId,
    String? note,
    String? mistake,
    DateTime? now,
  }) async {
    final trimmedKey = key.trim();
    if (trimmedKey.isEmpty) return const StudyLedgerWriteResult(ok: false, error: 'missing_key');
    return _mutate((items, utcNow, nowIso) {
      final item = _findOrCreate(
        items,
        trimmedKey,
        nowIso,
        sessionId: sessionId,
        source: source,
        sourceRef: sourceRef,
        boardId: boardId,
        note: note,
        mistake: mistake,
      );
      if (ok) {
        item['status'] = _hasViewedOrAssisted(item) ? 'assisted_or_gap' : 'self_checked';
      } else {
        item['status'] = 'needs_review';
        item['reviewStage'] = 0;
        item.remove('nextReviewAt');
      }
      return StudyLedgerWriteResult(ok: true, item: StudyLedgerItem.fromJson(item));
    }, now: now);
  }

  /// Marks an item `needs_review` and resets spaced-retest schedule to stage 0.
  Future<StudyLedgerWriteResult> recordNeedsReview({
    required String key,
    String? sessionId,
    String? source,
    String? sourceRef,
    String? boardId,
    String? note,
    String? mistake,
    DateTime? now,
  }) async {
    final trimmedKey = key.trim();
    if (trimmedKey.isEmpty) return const StudyLedgerWriteResult(ok: false, error: 'missing_key');
    return _mutate((items, utcNow, nowIso) {
      final item = _findOrCreate(
        items,
        trimmedKey,
        nowIso,
        sessionId: sessionId,
        source: source,
        sourceRef: sourceRef,
        boardId: boardId,
        note: note,
        mistake: mistake,
      );
      item['status'] = 'needs_review';
      item['reviewStage'] = 0;
      item.remove('nextReviewAt');
      return StudyLedgerWriteResult(ok: true, item: StudyLedgerItem.fromJson(item));
    }, now: now);
  }

  /// The drawer shows feedback immediately, even if the student closes the
  /// sheet before rating the card. Persist that first verdict under the lock.
  Future<StudyLedgerWriteResult> recordPendingRetest({
    required StudyLedgerItem original,
    required bool passed,
    required bool Function() isCurrent,
    Set<String> samePromptKeys = const {},
    DateTime? now,
  }) => _mutate((items, utcNow, nowIso) {
    const stale = StudyLedgerWriteResult(ok: false, blocked: 'stale_retest');
    if (!isCurrent() || !original.canRetestOriginal) return stale;
    final originalKey = original.key.trim();
    final relatedKeys = {
      for (final key in samePromptKeys)
        if (key.trim().isNotEmpty) key.trim(),
    };
    Map<String, Object?>? item;
    StudyLedgerItem? parsed;
    for (final row in items) {
      final candidate = StudyLedgerItem.fromJson(row);
      if (candidate == null) continue;
      if (candidate.key == originalKey) {
        if (item != null) return stale;
        item = row;
        parsed = candidate;
      } else if (relatedKeys.contains(candidate.key) && !candidate.canRetestOriginal) {
        return stale;
      }
    }
    if (item == null ||
        parsed == null ||
        !parsed.canRetestOriginal ||
        parsed.status != original.status ||
        parsed.sessionId != original.sessionId ||
        parsed.updatedAt != original.updatedAt ||
        parsed.nextReviewAt != original.nextReviewAt ||
        parsed.reviewStage != original.reviewStage) {
      return stale;
    }
    final duePass = original.status == StudyItemStatus.independentPass;
    if (duePass && !original.isDueForRetest(utcNow)) return stale;

    item['key'] = originalKey;
    item['updatedAt'] = nowIso;
    if (passed) {
      item['status'] = 'independent_pass';
      _scheduleReview(item, utcNow, duePass ? original.reviewStage + 1 : 0);
    } else {
      // Both an explicit reveal and wrong-answer feedback show the solution.
      // Mark every sibling key sharing this prompt exposed under the same lock
      // so duplicate imports cannot bypass closed-book mastery on another surface.
      item['seenAnswer'] = true;
      item['status'] = 'needs_review';
      item['reviewStage'] = 0;
      item.remove('nextReviewAt');
      for (final siblingKey in relatedKeys) {
        if (siblingKey == originalKey) continue;
        var matchedAny = false;
        for (final row in items) {
          if (_trimOrNull(row['key']) != siblingKey) continue;
          matchedAny = true;
          row['key'] = siblingKey;
          row['updatedAt'] = nowIso;
          row['seenAnswer'] = true;
          final siblingStatus = StudyItemStatus.parse(row['status']);
          if (siblingStatus == StudyItemStatus.unattempted) {
            row['status'] = 'viewed';
          } else if (siblingStatus == StudyItemStatus.assistedOrGap || siblingStatus == StudyItemStatus.needsReview) {
            row['assisted'] = true;
          }
        }
        if (!matchedAny) {
          final sibling = _findOrCreate(items, siblingKey, nowIso);
          sibling['seenAnswer'] = true;
          sibling['status'] = 'viewed';
        }
      }
    }
    return StudyLedgerWriteResult(ok: true, item: StudyLedgerItem.fromJson(item));
  }, now: now);

  static void _scheduleReview(Map<String, Object?> item, DateTime utcNow, int stage) {
    final next = stage.clamp(0, studyRetestIntervalDays.length - 1);
    item['reviewStage'] = next;
    item['nextReviewAt'] = _addDaysIso(utcNow, studyRetestIntervalDays[next]);
  }

  /// Advances spaced-retest stage (`1d -> 3d -> 7d -> 14d`) on pass, or resets to
  /// `needs_review` + stage 0 on fail. Passing requires existing unassisted `independent_pass`.
  Future<StudyLedgerWriteResult> recordRetest({
    required String key,
    required bool passed,
    String? sessionId,
    String? source,
    String? sourceRef,
    String? boardId,
    String? note,
    String? mistake,
    DateTime? now,
  }) async {
    final trimmedKey = key.trim();
    if (trimmedKey.isEmpty) return const StudyLedgerWriteResult(ok: false, error: 'missing_key');
    return _mutate((items, utcNow, nowIso) {
      final existing = _findItem(items, trimmedKey);
      if (passed) {
        if (existing == null) {
          return const StudyLedgerWriteResult(
            ok: false,
            blocked: 'not_independent_pass',
            message: '题目尚未记录独立过，不能直接推进间隔复测。',
          );
        }
        if (_hasViewedOrAssisted(existing)) {
          return StudyLedgerWriteResult(
            ok: false,
            blocked: 'assisted_attempt',
            item: StudyLedgerItem.fromJson(existing),
            message: '本轮已查看提示、原页或答案，不能通过 retest 直接记为独立过。',
          );
        }
        if (existing['status'] != 'independent_pass') {
          return StudyLedgerWriteResult(
            ok: false,
            blocked: 'not_independent_pass',
            item: StudyLedgerItem.fromJson(existing),
            message: '只有已达到 independent_pass 的题目才能推进间隔复测。',
          );
        }
        final rawStage = existing['reviewStage'];
        final curStage = rawStage is num && rawStage.isFinite
            ? rawStage.floor().clamp(0, studyRetestIntervalDays.length - 1)
            : 0;
        existing['updatedAt'] = nowIso;
        _applyMetadata(
          existing,
          sessionId: sessionId,
          source: source,
          sourceRef: sourceRef,
          boardId: boardId,
          note: note,
          mistake: mistake,
        );
        _scheduleReview(existing, utcNow, curStage + 1);
        return StudyLedgerWriteResult(ok: true, item: StudyLedgerItem.fromJson(existing));
      }

      final item = _findOrCreate(
        items,
        trimmedKey,
        nowIso,
        sessionId: sessionId,
        source: source,
        sourceRef: sourceRef,
        boardId: boardId,
        note: note,
        mistake: mistake,
      );
      item['status'] = 'needs_review';
      item['reviewStage'] = 0;
      item.remove('nextReviewAt');
      return StudyLedgerWriteResult(ok: true, item: StudyLedgerItem.fromJson(item));
    }, now: now);
  }

  /// Links a whiteboard [boardId] to ledger entry [key] without altering its status.
  Future<StudyLedgerWriteResult> linkBoard({
    required String key,
    required String boardId,
    String? sessionId,
    String? source,
    String? sourceRef,
    String? note,
    DateTime? now,
  }) async {
    final trimmedKey = key.trim();
    final trimmedBoard = boardId.trim();
    if (trimmedKey.isEmpty) return const StudyLedgerWriteResult(ok: false, error: 'missing_key');
    if (trimmedBoard.isEmpty) return const StudyLedgerWriteResult(ok: false, error: 'missing_board_id');
    return _mutate((items, utcNow, nowIso) {
      final item = _findOrCreate(
        items,
        trimmedKey,
        nowIso,
        sessionId: sessionId,
        source: source,
        sourceRef: sourceRef,
        boardId: trimmedBoard,
        note: note,
      );
      return StudyLedgerWriteResult(ok: true, item: StudyLedgerItem.fromJson(item));
    }, now: now);
  }
}

/// Provides a [StudyLedgerLocalWriter] wired to [studyLedgerFileProvider] and
/// [studyLedgerRevisionProvider] so writes refresh UI with 0ms latency.
final studyLedgerWriterProvider = Provider<StudyLedgerLocalWriter>((ref) {
  return StudyLedgerLocalWriter.forFile(
    resolveFile: () => ref.read(studyLedgerFileProvider.future),
    onChanged: () => ref.read(studyLedgerRevisionProvider.notifier).bump(),
  );
});

StudyLedgerLocalWriter _readLedgerWriter(Object ref) => switch (ref) {
  final WidgetRef r => r.read(studyLedgerWriterProvider),
  final Ref r => r.read(studyLedgerWriterProvider),
  final ProviderContainer c => c.read(studyLedgerWriterProvider),
  _ => throw ArgumentError.value(ref, 'ref', 'Expected WidgetRef, Ref, or ProviderContainer'),
};

/// Client-native helper: atomically records `assist` and refreshes [studyLedgerProvider].
Future<StudyLedgerWriteResult> recordLocalAssist(
  Object ref, {
  required String key,
  String? sessionId,
  String? source,
  String? sourceRef,
  String? boardId,
  String? note,
  String? mistake,
  DateTime? now,
}) => _readLedgerWriter(ref).recordAssist(
  key: key,
  sessionId: sessionId,
  source: source,
  sourceRef: sourceRef,
  boardId: boardId,
  note: note,
  mistake: mistake,
  now: now,
);

/// Client-native helper: atomically records `view` and refreshes [studyLedgerProvider].
Future<StudyLedgerWriteResult> recordLocalView(
  Object ref, {
  required String key,
  String? sessionId,
  String? source,
  String? sourceRef,
  String? boardId,
  String? note,
  String? mistake,
  DateTime? now,
}) => _readLedgerWriter(ref).recordView(
  key: key,
  sessionId: sessionId,
  source: source,
  sourceRef: sourceRef,
  boardId: boardId,
  note: note,
  mistake: mistake,
  now: now,
);

/// Client-native helper: atomically records `independent_pass` (enforcing the
/// anti-self-deception invariant) and refreshes [studyLedgerProvider].
Future<StudyLedgerWriteResult> recordLocalIndependentPass(
  Object ref, {
  required String key,
  String? sessionId,
  String? source,
  String? sourceRef,
  String? boardId,
  String? note,
  String? mistake,
  String? variantOf,
  String? structure,
  DateTime? now,
}) => _readLedgerWriter(ref).recordIndependentPass(
  key: key,
  sessionId: sessionId,
  source: source,
  sourceRef: sourceRef,
  boardId: boardId,
  note: note,
  mistake: mistake,
  variantOf: variantOf,
  structure: structure,
  now: now,
);

/// Client-native helper: atomically records an essay `self_checked` / `needs_review`
/// outcome and refreshes [studyLedgerProvider].
Future<StudyLedgerWriteResult> recordLocalSelfCheck(
  Object ref, {
  required String key,
  bool ok = true,
  String? sessionId,
  String? source,
  String? sourceRef,
  String? boardId,
  String? note,
  String? mistake,
  DateTime? now,
}) => _readLedgerWriter(ref).recordSelfCheck(
  key: key,
  ok: ok,
  sessionId: sessionId,
  source: source,
  sourceRef: sourceRef,
  boardId: boardId,
  note: note,
  mistake: mistake,
  now: now,
);

/// Client-native helper: atomically records `needs_review` and refreshes [studyLedgerProvider].
Future<StudyLedgerWriteResult> recordLocalNeedsReview(
  Object ref, {
  required String key,
  String? sessionId,
  String? source,
  String? sourceRef,
  String? boardId,
  String? note,
  String? mistake,
  DateTime? now,
}) => _readLedgerWriter(ref).recordNeedsReview(
  key: key,
  sessionId: sessionId,
  source: source,
  sourceRef: sourceRef,
  boardId: boardId,
  note: note,
  mistake: mistake,
  now: now,
);

/// Client-native helper: links [boardId] to [key] and refreshes [studyLedgerProvider].
Future<StudyLedgerWriteResult> recordLocalLinkBoard(
  Object ref, {
  required String key,
  required String boardId,
  String? sessionId,
  String? source,
  String? sourceRef,
  String? note,
  DateTime? now,
}) => _readLedgerWriter(ref).linkBoard(
  key: key,
  boardId: boardId,
  sessionId: sessionId,
  source: source,
  sourceRef: sourceRef,
  note: note,
  now: now,
);

/// The prompt placed in a new chat's composer when continuing an item whose
/// conversation is no longer on the host.
String studyResumePrompt(StudyLedgerItem item) =>
    '继续上次这道题：${item.key}（当前状态：${item.status.badge}）。先核对这道题目前的进度，再只给下一步提示，不要直接贴完整答案。';

/// Opens the conversation an item was studied in, or starts a new question
/// chat with [studyResumePrompt] in its composer when that conversation is gone.
void resumeStudyLedgerItem(WidgetRef ref, StudyLedgerItem item) {
  final id = item.sessionId;
  final listed = id.isNotEmpty && (ref.read(sessionsProvider).value?.any((s) => s.sessionId == id) ?? false);
  if (listed) {
    ref.read(currentSessionProvider.notifier).select(id);
    return;
  }
  ref.read(currentSessionProvider.notifier).select(null);
  ref.read(composerInsertProvider.notifier).request(ComposerInsert(token: studyResumePrompt(item), sessionId: null));
}
