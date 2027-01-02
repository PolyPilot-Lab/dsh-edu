import 'dart:async';

import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/state/account_state.dart';
import 'package:dsh_app/state/composer_insert.dart';
import 'package:dsh_app/state/draft_store.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/edu/edu_study_desk.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

final _paper = EduMaterialRecord(
  id: 'paper',
  fileName: '试卷.csv',
  format: 'csv',
  importedAt: '2026-12-31',
  pages: [
    EduSourcePageRecord(
      pageNumber: 1,
      text: ['题目,答案,解析', for (int i = 1; i <= 12; i++) '计算 $i 加十的结果是多少？,${10 + i},秘密解析$i'].join('\n'),
    ),
  ],
);
final _book = EduSubjectBook(id: 'book', name: '数学', updatedAt: '2026-12-31', materials: [_paper, _paper]);
final _questions = eduSprintQuestionsForBook(_book);

class _Shelf extends EduBookshelfNotifier {
  @override
  EduBookshelfState build() => EduBookshelfState(books: [_book]);
}

class _Account extends AccountController {
  @override
  AccountState build() => const AccountState(
    phase: AccountPhase.signedIn,
    profile: AccountProfile(id: 'student-a'),
  );
  void setIdentity(String id) => state = AccountState(
    phase: AccountPhase.signedIn,
    profile: AccountProfile(id: id),
  );
}

class _Host extends ActiveHostController {
  @override
  HostRef build() => HostRef.local;
}

class _DelayedStore extends EduReviewStore {
  final response = Completer<String?>();
  @override
  Future<String?> load(String owner, String? session) => response.future;
}

class _FailingStore extends EduReviewStore {
  bool fail = true;
  @override
  Future<void> save(String owner, String? session, EduActiveSprint? sprint, {bool bindDraft = false}) async {
    if (fail) throw StateError('unavailable');
    return super.save(owner, session, sprint, bindDraft: bindDraft);
  }
}

final _start = DateTime(2026, 12, 31, 23, 50);

ProviderContainer _container({String? session, EduReviewStore? store}) {
  final container = ProviderContainer(
    overrides: [
      accountProvider.overrideWith(_Account.new),
      activeHostProvider.overrideWith(_Host.new),
      currentSessionProvider.overrideWith(() => FixedSession(session)),
      eduBookshelfProvider.overrideWith(_Shelf.new),
      eduBookshelfClockProvider.overrideWithValue(() => _start),
      if (store != null) eduReviewStoreProvider.overrideWithValue(store),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final days in [1, 2, 7]) {
    test('$days-day review covers each original once, then retests without a countdown', () {
      final ctrl = _container().read(eduSprintControllerProvider.notifier);
      ctrl.start(subject: '数学', minutes: days * Duration.minutesPerDay, allQuestions: _questions);
      final originals = <String>[];
      final retests = <String>{};
      expect(ctrl.activeSprint!.cycle!.questions, hasLength(12));
      for (int stage = 0; stage < (days == 1 ? 2 : days); stage++) {
        final sprint = ctrl.activeSprint!;
        final cycle = sprint.cycle!;
        expect(cycle.date, DateTime(2026, 12, days == 1 ? 31 : 31 + stage));
        expect(sprint.paused, stage != 0);
        if (sprint.paused) ctrl.togglePause();
        expect(sprint.queue, isNotEmpty);
        expect(sprint.queue.map((q) => q.id).toSet(), hasLength(sprint.queue.length));
        expect(sprint.isTimeUp, isFalse);
        ctrl.tickSecond();
        expect(ctrl.activeSprint!.remainingSeconds, 0);
        for (final question in sprint.queue) {
          expect(ctrl.activeSprint!.currentQuestion, same(question));
          if (cycle.isRetest(question)) {
            expect(originals, contains(question.id));
            retests.add(question.id);
          } else {
            originals.add(question.id);
          }
          ctrl.markPassed(question.id);
          ctrl.nextQuestion();
        }
      }
      expect(originals, _questions.map((q) => q.id));
      expect(retests, originals.toSet());
      expect(ctrl.activeSprint!.summaryMarkdown(), contains('复习周期'));
      expect(ctrl.activeSprint!.summaryMarkdown(), isNot(contains('分钟')));
    });
  }

  test('bind and rapid writes restore only the right host, account and session, without paper contents', () async {
    final c = _container();
    final ctrl = c.read(eduSprintControllerProvider.notifier);
    final store = c.read(eduReviewStoreProvider);
    final owner = c.read(eduReviewOwnerProvider)!;
    ctrl.start(subject: '数学', minutes: 10080, allQuestions: _questions, bookId: _book.id);
    final oldGate = ctrl.bindQuestion(eduLedgerKeyForQuestion(subject: '数学', question: _questions.first), null)!;
    ctrl.markPassed(_questions.first.id);
    ctrl.nextQuestion();
    ctrl.deferCurrent();
    ctrl.nextQuestion();
    ctrl.togglePause();
    ctrl.nextQuestion();
    ctrl.bindNewSession('session');
    c.read(currentSessionProvider.notifier).select('session');
    oldGate(false);
    expect(await store.load(owner, null), isNull);
    final saved = (await store.load(owner, 'session'))!;
    expect(saved, isNot(contains('计算')));
    expect(saved, isNot(contains('秘密解析')));
    expect(EduReviewStore.restore(saved, EduBookshelfState.empty), isNull);

    final fresh = _container(session: 'session');
    final restored = fresh.read(eduSprintControllerProvider.notifier)..enableReviewCycles();
    await Future<void>.delayed(Duration.zero);
    final active = restored.activeSprint!;
    expect(active.paused, isTrue);
    expect(active.currentIndex, 1);
    expect(active.cycle!.day, 2);
    expect(active.passedIds, {_questions.first.id});
    expect(active.deferredIds, {_questions[1].id});
    expect(active.queue.first.id, _questions[1].id);
    final account = fresh.read(accountProvider.notifier) as _Account;
    account.setIdentity('student-b');
    await Future<void>.delayed(Duration.zero);
    expect(restored.activeSprint, isNull);
    account.setIdentity('student-a');
    await Future<void>.delayed(Duration.zero);
    expect(restored.activeSprint?.currentIndex, 1);
    fresh.read(activeHostProvider.notifier).select(HostRef.thisComputer);
    await Future<void>.delayed(Duration.zero);
    expect(restored.activeSprint, isNull);
    fresh.read(activeHostProvider.notifier).select(HostRef.local);
    fresh.read(currentSessionProvider.notifier).select('other');
    await Future<void>.delayed(Duration.zero);
    expect(restored.activeSprint, isNull);
    fresh.read(currentSessionProvider.notifier).select('session');
    await Future<void>.delayed(Duration.zero);
    expect(restored.activeSprint?.currentIndex, 1);
    expect(await restored.end(), isTrue);
    expect(await store.load(owner, 'session'), isNull);
  });

  test('failed writes are visible and a failed end keeps the cycle available for retry', () async {
    final store = _FailingStore();
    final c = _container(store: store);
    final ctrl = c.read(eduSprintControllerProvider.notifier);
    ctrl.start(subject: '数学', minutes: 2880, allQuestions: _questions, bookId: _book.id);
    await Future<void>.delayed(Duration.zero);
    expect(ctrl.activeSprint?.saveFailed, isTrue);
    store.fail = false;
    ctrl.nextQuestion();
    await Future<void>.delayed(Duration.zero);
    expect(ctrl.activeSprint?.saveFailed, isFalse);
    store.fail = true;
    expect(await ctrl.end(), isFalse);
    expect(ctrl.activeSprint?.currentIndex, 1);
    store.fail = false;
    expect(await ctrl.end(), isTrue);
    expect(await store.load(c.read(eduReviewOwnerProvider)!, null), isNull);
  });

  test('a delayed restore cannot replace a newer practice choice', () async {
    final c = _container();
    c
        .read(eduSprintControllerProvider.notifier)
        .start(subject: '数学', minutes: 1440, allQuestions: _questions, bookId: _book.id);
    final raw = await c.read(eduReviewStoreProvider).load(c.read(eduReviewOwnerProvider)!, null);
    expect(raw, isNotNull);
    final store = _DelayedStore();
    final fresh = _container(store: store);
    final ctrl = fresh.read(eduSprintControllerProvider.notifier)..enableReviewCycles();
    ctrl.start(subject: '其他练习', minutes: 30, allQuestions: _questions);
    store.response.complete(raw);
    await Future<void>.delayed(Duration.zero);
    expect(ctrl.activeSprint?.subject, '其他练习');
    expect(ctrl.activeSprint?.remainingSeconds, 1800);
  });

  testWidgets('desk → week → finish stage → resume → retest → review sheet without losing progress', (tester) async {
    usePhoneView(tester);
    mockClipboard(tester);
    final harness = ChatHarness(connected: true, session: null);
    await tester.pumpWidget(
      testApp(
        const ChatScreen(),
        overrides: [
          ...harness.overrides,
          eduReviewOwnerProvider.overrideWithValue('student'),
          eduBookshelfProvider.overrideWith(_Shelf.new),
          eduBookshelfClockProvider.overrideWithValue(() => _start),
          studyLedgerProvider.overrideWith((ref) async => StudyLedger.empty),
        ],
      ),
    );
    await pumpFrames(tester, 8);
    final c = ProviderScope.containerOf(tester.element(find.byType(ChatScreen)));
    String draft() => c.read(draftStoreProvider).drafts['new']!.text;
    Future<void> tap(String key) async {
      final finder = find.byKey(ValueKey(key));
      await tester.ensureVisible(finder);
      await pumpFrames(tester);
      await tester.tap(finder);
      await pumpFrames(tester);
    }

    tester.widget<EduStudyDesk>(find.byType(EduStudyDesk)).onStartSprint!();
    await pumpFrames(tester);
    await tap('edu-sprint-duration-10080');
    expect(draft(), contains('复习周期：1 周'));
    expect(draft(), isNot(contains('10080')));
    expect(find.byKey(const ValueKey('edu-sprint-bar-timer')), findsNothing);
    expect(find.textContaining('第 1 天'), findsWidgets);
    await tap('edu-sprint-bar-next');
    final before = draft();
    await tap('edu-sprint-bar-next');
    expect(draft(), before);
    expect(find.text('继续'), findsOneWidget);
    await tap('edu-sprint-bar-pause');
    expect(draft(), contains('第 2 天'));
    expect(draft(), contains('换结构新题'));
    expect(draft(), isNot(contains('秘密解析')));
    await tap('edu-sprint-bar-pause');
    c.read(composerInsertProvider.notifier).request(const ComposerInsert(sessionId: null, token: '自己的解题步骤'));
    await pumpFrames(tester);
    await tap('edu-sprint-bar-pause');
    expect(draft(), contains('自己的解题步骤'));
    await tap('edu-sprint-cycle-summary');
    await tester.tap(find.text('收起'));
    await pumpFrames(tester);
    expect(c.read(eduSprintControllerProvider)?.cycle?.day, 2);
    await tap('edu-sprint-cycle-summary');
    await tester.tap(find.text('结束周期'));
    await pumpFrames(tester);
    expect(c.read(eduSprintControllerProvider), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
