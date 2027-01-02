part of 'edu_workspace_bridge.dart';

/// A calendar plan has a separate first pass and retest even on a one-day plan.
/// A missed day stays available until the learner explicitly advances.
final class EduReviewCycle {
  const EduReviewCycle({required this.days, required this.start, required this.questions, this.bookId, this.stage = 0});

  final int days;
  final DateTime start;
  final String? bookId;
  final List<EduParsedQuestion> questions;
  final int stage;

  int get stageCount => days == 1 ? 2 : days;
  bool get hasNext => stage + 1 < stageCount;
  int get day => days == 1 ? 1 : stage + 1;
  DateTime get date => DateTime(start.year, start.month, start.day + day - 1);
  String get duration => formatEduReviewDurationLabel(days * Duration.minutesPerDay);
  String get label => '第 $day 天 · ${date.month} 月 ${date.day} 日 · $activity';
  String get activity => stage == 0
      ? '初练'
      : _end > _begin
      ? '复测与初练'
      : '闭卷复测';

  // Reserve the last stage for recall. Spread the first pass evenly over
  // preceding days, front-loading the ranked weak questions.
  int _boundary(int index) {
    final slots = stageCount - 1;
    return (questions.length * index + slots - 1) ~/ slots;
  }

  int get _begin => _boundary(stage);
  int get _end => hasNext ? _boundary(stage + 1) : questions.length;
  bool isRetest(EduParsedQuestion question) => questions.take(_begin).any((q) => q.id == question.id);

  EduReviewCycle get next =>
      EduReviewCycle(days: days, start: start, bookId: bookId, questions: questions, stage: stage + 1);

  /// Retest yesterday's batch, plus outstanding gaps at the end. For a
  /// small paper, use an earlier question on days with no new batch.
  List<EduParsedQuestion> queue({
    Set<String> assisted = const {},
    Set<String> deferred = const {},
    Set<String> passed = const {},
  }) {
    final prior = stage == 0 ? 0 : _boundary(stage - 1);
    final candidates = [
      for (var i = 0; i < _begin; i++)
        if (i >= prior || (!hasNext && !passed.contains(questions[i].id))) questions[i],
    ];
    if (stage > 0 && candidates.isEmpty) candidates.add(questions[(stage - 1) % _begin]);
    bool weak(EduParsedQuestion q) => assisted.contains(q.id) || deferred.contains(q.id);
    return List.unmodifiable([
      ...candidates.where(weak),
      ...candidates.where((q) => !weak(q)),
      ...questions.getRange(_begin, _end),
    ]);
  }
}

/// Never treat a pending sign-in as the signed-out learner. A repointed
/// SSH profile or a different relay user must not inherit the previous file.
final eduReviewOwnerProvider = Provider<String?>((ref) {
  final host = ref.watch(activeHostProvider);
  final identity = <Object?>[ref.watch(eduHostScopeProvider)];
  switch (host.kind) {
    case HostKind.local:
      final account = ref.watch(accountProvider);
      switch (account.phase) {
        case AccountPhase.unknown || AccountPhase.signingIn:
          return null;
        case AccountPhase.signedIn:
          final id = account.profile?.id;
          if (id == null || id.isEmpty) return null;
          identity.add(id);
        case AccountPhase.signedOut || AccountPhase.unsupported:
          break;
      }
      identity.add(account.phase.name);
    case HostKind.relay:
      final account = ref.watch(relayAccountProvider);
      final user = account.value?.user;
      if (account.isLoading || account.hasError || user == null || account.value!.loggingIn) return null;
      identity.addAll([account.value!.server, user.provider, user.id, account.value!.hostById(host.id)?.fingerprint]);
    case HostKind.ssh:
      final ssh = ref.watch(hostsProvider).sshById(host.id);
      if (ssh == null) return null;
      identity.add(ssh.hostKeyFingerprint);
    case HostKind.computer:
      break;
  }
  return sha256.convert(utf8.encode(jsonEncode(identity))).toString();
});

final eduReviewStoreProvider = Provider((ref) => EduReviewStore());

/// Only question IDs and progress belong here. Re-parse the exact book on
/// restore so removing a paper also withdraws it from future practice.
class EduReviewStore {
  static final _io = EduPersistenceQueue();

  String _key(String owner) => 'edu.review.v1.$owner';
  String _slot(String? session) => session == null ? 'draft' : sha256.convert(utf8.encode(session)).toString();

  Map<String, dynamic> _sessions(SharedPreferences prefs, String owner) {
    final raw = prefs.getString(_key(owner));
    return raw == null ? {} : jsonDecode(raw) as Map<String, dynamic>;
  }

  Future<String?> load(String owner, String? session) => _io.run(() async {
    final prefs = await SharedPreferences.getInstance();
    return _sessions(prefs, owner)[_slot(session)] as String?;
  });

  // A first send moves the new-chat draft and the bound session together.
  // The entire read/modify/write must be one turn even across containers.
  Future<void> save(String owner, String? session, EduActiveSprint? sprint, {bool bindDraft = false}) =>
      _io.run(() async {
        final prefs = await SharedPreferences.getInstance();
        final sessions = _sessions(prefs, owner);
        final slot = _slot(session);
        final cycle = sprint?.cycle;
        if (bindDraft) sessions.remove(_slot(null));
        if (sprint == null || cycle == null || cycle.bookId == null) {
          sessions.remove(slot);
        } else {
          sessions[slot] = jsonEncode({
            'book': cycle.bookId,
            'days': cycle.days,
            'start': cycle.start.toIso8601String(),
            'stage': cycle.stage,
            'questions': cycle.questions.map((q) => q.id).toList(),
            'queue': sprint.queue.map((q) => q.id).toList(),
            'index': sprint.currentIndex,
            'passed': sprint.passedIds.toList(),
            'assisted': sprint.assistedIds.toList(),
            'deferred': sprint.deferredIds.toList(),
          });
        }
        try {
          final saved = sessions.isEmpty
              ? await prefs.remove(_key(owner))
              : await prefs.setString(_key(owner), jsonEncode(sessions));
          if (!saved) throw StateError('无法保存复习进度');
        } on Object {
          // The legacy preferences API updates its cache before the host
          // confirms a write. Do not restore from an uncommitted cache value.
          await prefs.reload();
          rethrow;
        }
      });

  static EduActiveSprint? restore(String raw, EduBookshelfState shelf) {
    try {
      final data = jsonDecode(raw) as Map;
      final book = shelf.bookById(data['book'] as String);
      if (book == null || book.archived) return null;
      final byId = {for (final q in eduSprintQuestionsForBook(book)) q.id: q};
      List<EduParsedQuestion> questions(String name) => List.unmodifiable((data[name] as List).map((id) => byId[id]!));
      final days = data['days'] as int;
      final stage = data['stage'] as int;
      final cycle = EduReviewCycle(
        days: days,
        start: DateTime.parse(data['start'] as String),
        bookId: book.id,
        questions: questions('questions'),
        stage: stage,
      );
      final queue = questions('queue');
      final index = data['index'] as int;
      if (!const {1, 2, 7}.contains(days) ||
          stage < 0 ||
          stage >= cycle.stageCount ||
          cycle.questions.isEmpty ||
          index < 0 ||
          index >= queue.length) {
        return null;
      }
      Set<String> ids(String name) => Set.unmodifiable((data[name] as List).cast<String>());
      return EduActiveSprint(
        subject: book.effectiveLedgerSubject,
        totalMinutes: days * Duration.minutesPerDay,
        remainingSeconds: 0,
        queue: queue,
        cycle: cycle,
        currentIndex: index,
        passedIds: ids('passed'),
        assistedIds: ids('assisted'),
        deferredIds: ids('deferred'),
        paused: true,
      );
    } on FormatException {
      return null;
    } on TypeError {
      // A changed or deleted paper no longer resolves to its original IDs.
      return null;
    }
  }
}

/// Formats a positive review duration in minutes into concise written Chinese
/// (`30 分钟`, `2 小时`, `6 小时`, `1 天`, `2 天`, `1 周`).
String formatEduReviewDurationLabel(int minutes) {
  if (minutes <= 0) return '0 分钟';
  if (minutes >= 10080 && minutes % 10080 == 0) return '${minutes ~/ 10080} 周';
  if (minutes >= 1440) {
    final days = minutes ~/ 1440;
    final remHours = (minutes % 1440) ~/ 60;
    final remMins = minutes % 60;
    return ['$days 天', if (remHours > 0) '$remHours 小时', if (remMins > 0) '$remMins 分钟'].join(' ');
  }
  if (minutes >= 60) {
    final hours = minutes ~/ 60;
    final remMins = minutes % 60;
    return remMins > 0 ? '$hours 小时 $remMins 分钟' : '$hours 小时';
  }
  return '$minutes 分钟';
}
