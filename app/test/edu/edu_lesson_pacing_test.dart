import 'package:dsh_app/edu/edu_lesson_pacing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('EduLessonPaceState state machine', () {
    test('faster() compresses rusty -> kept and requests concise wrap-up when already kept', () {
      const initial = EduLessonPaceState(activeStepIndex: 2);
      expect(initial.depth, EduReviewDepth.rusty);
      expect(initial.isDefault, isTrue);

      final t1 = initial.faster();
      expect(t1.state.depth, EduReviewDepth.kept);
      expect(t1.state.wrapUpRequested, isFalse);
      expect(t1.command.action, EduPaceAction.compress);
      expect(t1.command.targetDepth, EduReviewDepth.kept);
      expect(t1.command.anchorStepIndex, 2);
      expect(t1.command.requestConciseWrapUp, isFalse);
      expect(t1.command.subStepGranularity, 1);

      // Calling faster() again while already `kept` requests concise wrap-up.
      final t2 = t1.state.faster();
      expect(t2.state.depth, EduReviewDepth.kept);
      expect(t2.state.wrapUpRequested, isTrue);
      expect(t2.command.action, EduPaceAction.wrapUp);
      expect(t2.command.requestConciseWrapUp, isTrue);
      expect(t2.command.sequence, 2);

      // Advancing to next step clears the stale wrap-up request.
      final nextStep = t2.state.advanceToStep(3);
      expect(nextStep.activeStepIndex, 3);
      expect(nextStep.wrapUpRequested, isFalse);
    });

    test('slower() expands depth toward lost from active anchor and deepens granularity on repeat', () {
      const initial = EduLessonPaceState(depth: EduReviewDepth.kept, activeStepIndex: 4);

      final t1 = initial.slower();
      expect(t1.state.depth, EduReviewDepth.rusty);
      expect(t1.command.action, EduPaceAction.expand);
      expect(t1.command.expandFromAnchor, isTrue);
      expect(t1.command.anchorStepIndex, 4);
      expect(t1.command.subStepGranularity, 2);

      final t2 = t1.state.slower();
      expect(t2.state.depth, EduReviewDepth.lost);
      expect(t2.command.action, EduPaceAction.expand);
      expect(t2.command.subStepGranularity, 4);

      // Pressing slower() again while already `lost` emits elaborateMore with finer granularity.
      final t3 = t2.state.slower();
      expect(t3.state.depth, EduReviewDepth.lost);
      expect(t3.state.extraExpansionLevel, 1);
      expect(t3.command.action, EduPaceAction.elaborateMore);
      expect(t3.command.subStepGranularity, 6);
    });

    test('requestOneQuestion() preserves step cursor, enforces closed-book honesty, and only credits independent passes', () {
      const initial = EduLessonPaceState(activeStepIndex: 3);

      final t1 = initial.requestOneQuestion();
      expect(t1.state.activeStepIndex, 3);
      expect(t1.state.pausedLectureStepIndex, 3);
      expect(t1.state.pendingCheckCount, 1);
      expect(t1.command.action, EduPaceAction.oneQuestion);
      expect(t1.command.requireClosedBookCheck, isTrue);
      expect(t1.command.preservesLectureCursor, isTrue);
      expect(t1.command.anchorStepIndex, 3);
      expect(t1.command.honestCheckReminder, contains('听懂不等于会做'));
      expect(t1.command.honestCheckReminder, contains('第 4 步'));

      // Assisted / non-independent check completes queue slot without inflating completedCheckCount.
      final assistedDone = t1.state.completeClosedBookCheck(passedIndependently: false);
      expect(assistedDone.pendingCheckCount, 0);
      expect(assistedDone.completedCheckCount, 0);
      expect(assistedDone.pausedLectureStepIndex, isNull);
      expect(assistedDone.activeStepIndex, 3);

      // Independent pass DOES increment completedCheckCount.
      final t2 = assistedDone.requestOneQuestion();
      final independentDone = t2.state.completeClosedBookCheck(passedIndependently: true);
      expect(independentDone.pendingCheckCount, 0);
      expect(independentDone.completedCheckCount, 1);
      expect(independentDone.honestStatusNote, contains('1 次闭卷检验'));
    });

    test('ignores unsolicited and repeated closed-book completions', () {
      const initial = EduLessonPaceState(activeStepIndex: 3);
      final unsolicited = initial.completeClosedBookCheck(passedIndependently: true);
      expect(unsolicited.completedCheckCount, 0);
      expect(unsolicited, same(initial));
      for (final passed in [false, true]) {
        final pending = initial.requestOneQuestion().state;
        final done = pending.completeClosedBookCheck(passedIndependently: passed);
        expect(done.completedCheckCount, passed ? 1 : 0);
        expect(done.completeClosedBookCheck(passedIndependently: true), same(done));
      }
    });

    test('a replay cannot consume another pending request, even after restoration', () {
      final first = const EduLessonPaceState(activeStepIndex: 3).requestOneQuestion();
      final second = first.state.requestOneQuestion();
      expect(second.state.completeClosedBookCheck(passedIndependently: true), same(second.state));
      final partial = second.state.completeClosedBookCheck(
        requestSequence: second.command.sequence,
        passedIndependently: true,
      );
      final restored = EduLessonPaceState.tryFromJson(partial.toJson())!;
      expect(restored.pendingCheckCount, 1);
      expect(restored.pausedLectureStepIndex, 3);
      expect(
        restored.completeClosedBookCheck(requestSequence: second.command.sequence, passedIndependently: true),
        same(restored),
      );
      final done = restored.completeClosedBookCheck(
        requestSequence: first.command.sequence,
        passedIndependently: false,
      );
      expect(done.pendingCheckCount, 0);
      expect(done.pausedLectureStepIndex, isNull);
      expect(done.completedCheckCount, 1);
      expect(done.undo().pendingCheckCount, 0);
    });

    test('a legacy count without request IDs cannot restore credit or a stale pause', () {
      final restored = EduLessonPaceState.tryFromJson({
        'depth': 'rusty',
        'activeStepIndex': 4,
        'pausedLectureStepIndex': 1,
        'pendingCheckCount': 1,
        'completedCheckCount': 2,
        'commandSeq': 3,
      })!;
      expect(restored.completeClosedBookCheck(passedIndependently: true).completedCheckCount, 2);
      expect(restored.requestOneQuestion().command.anchorStepIndex, 4);
    });

    test('undoing a pace change cannot reopen a settled question', () {
      final pending = const EduLessonPaceState(activeStepIndex: 3).requestOneQuestion().state;
      final done = pending.slower().state.completeClosedBookCheck(passedIndependently: true);
      final undone = EduLessonPaceState.tryFromJson(done.toJson())!.undo();
      expect(undone.depth, pending.depth);
      expect(undone.pendingCheckCount, 0);
      expect(undone.pausedLectureStepIndex, isNull);
      expect(undone.completeClosedBookCheck(passedIndependently: true).completedCheckCount, 1);
    });

    test('supports busy command queuing, flush, undo, resetToDefault, and JSON round-trip', () {
      const initial = EduLessonPaceState(activeStepIndex: 1);

      final t1 = initial.slower(queueIfBusy: true);
      final t2 = t1.state.requestOneQuestion(queueIfBusy: true);
      expect(t2.state.queuedCommands, hasLength(2));
      expect(t2.state.queuedCommands.map((c) => c.action).toList(), [
        EduPaceAction.expand,
        EduPaceAction.oneQuestion,
      ]);

      // JSON round-trip preserves full state including queued commands and undo history.
      final decoded = EduLessonPaceState.tryFromJson(t2.state.toJson());
      expect(decoded, t2.state);

      // Undo while still queued drops the undone queued directive cleanly.
      final undoBeforeFlush = t2.state.undo();
      expect(undoBeforeFlush.pendingCheckCount, 0);
      expect(undoBeforeFlush.queuedCommands, hasLength(1));
      expect(undoBeforeFlush.queuedCommands.single.action, EduPaceAction.expand);

      // Flush drains queued directives cleanly.
      final flushed = t2.state.flushQueuedCommands();
      expect(flushed.flushed, hasLength(2));
      expect(flushed.state.queuedCommands, isEmpty);

      // Undo steps back cleanly.
      final afterUndo1 = flushed.state.undo();
      expect(afterUndo1.pendingCheckCount, 0);
      expect(afterUndo1.depth, EduReviewDepth.lost);
      final afterUndo2 = afterUndo1.undo();
      expect(afterUndo2.depth, EduReviewDepth.rusty);
      expect(afterUndo2.canUndo, isFalse);

      // Reset returns to defaultDepth while remaining undoable.
      final custom = initial.faster().state.requestOneQuestion().state;
      final reset = custom.resetToDefault();
      expect(reset.state.depth, EduReviewDepth.rusty);
      expect(reset.state.pendingCheckCount, 0);
      expect(reset.state.isDefault, isTrue);
      expect(reset.command.action, EduPaceAction.reset);
      expect(reset.state.undo().depth, EduReviewDepth.kept);
    });
  });

  group('parseColloquialStudyMinutes', () {
    test('parses exact Chinese and English sub-day durations accurately', () {
      expect(parseColloquialStudyMinutes('四十五分钟').studyMinutes, 45);
      expect(parseColloquialStudyMinutes('半小时').studyMinutes, 30);
      expect(parseColloquialStudyMinutes('半个小时').studyMinutes, 30);
      expect(parseColloquialStudyMinutes('half an hour').studyMinutes, 30);
      expect(parseColloquialStudyMinutes('一个半小时').studyMinutes, 90);
      expect(parseColloquialStudyMinutes('1小时30分').studyMinutes, 90);
      expect(parseColloquialStudyMinutes('1h30m').studyMinutes, 90);
      expect(parseColloquialStudyMinutes('两小时').studyMinutes, 120);
      expect(parseColloquialStudyMinutes('2h').studyMinutes, 120);
      expect(parseColloquialStudyMinutes('2.5小时').studyMinutes, 150);
      expect(parseColloquialStudyMinutes('90min').studyMinutes, 90);
      expect(parseColloquialStudyMinutes('1.5 hrs').studyMinutes, 90);
      expect(parseColloquialStudyMinutes('一刻钟').studyMinutes, 15);
      expect(parseColloquialStudyMinutes('三刻钟').studyMinutes, 45);

      // Explicit numeric unit overrides broader time-of-day word in natural sentence.
      expect(parseColloquialStudyMinutes('我今晚大概有1小时复习高数').studyMinutes, 60);
      expect(parseColloquialStudyMinutes('我有1小时30分钟来刷题').studyMinutes, 90);
      expect(parseColloquialStudyMinutes('two hours').studyMinutes, 120);
      expect(parseColloquialStudyMinutes('thirty minutes').studyMinutes, 30);
    });

    test('parses approximate ranges and colloquial time-of-day blocks with isApproximate=true', () {
      final fuzzy = parseColloquialStudyMinutes('两三个小时');
      expect(fuzzy.isOk, isTrue);
      expect(fuzzy.studyMinutes, 150);
      expect(fuzzy.isApproximate, isTrue);

      final dashRange = parseColloquialStudyMinutes('2-3h');
      expect(dashRange.studyMinutes, 150);
      expect(dashRange.isApproximate, isTrue);

      for (final expr in const ['一晚上', '今晚', '一下午', '一上午', '半天', 'tonight']) {
        final res = parseColloquialStudyMinutes(expr);
        expect(res.isOk, isTrue, reason: expr);
        expect(res.studyMinutes, 180, reason: expr);
        expect(res.isApproximate, isTrue, reason: expr);
        expect(res.isMultiDay, isFalse, reason: expr);
      }
    });

    test('distinguishes study-budget minutes from wall-clock multi-day spans for full-day & multi-day inputs', () {
      for (final expr in const ['一整天', '一天', '1天', 'one day']) {
        final res = parseColloquialStudyMinutes(expr);
        expect(res.isOk, isTrue, reason: expr);
        expect(res.studyMinutes, 360, reason: expr);
        expect(res.wallClockMinutes, 1440, reason: expr);
        expect(res.spanDays, 1, reason: expr);
        expect(res.isMultiDay, isFalse, reason: expr);
      }

      final threeDays = parseColloquialStudyMinutes('三天');
      expect(threeDays.isOk, isTrue);
      expect(threeDays.studyMinutes, 1080);
      expect(threeDays.wallClockMinutes, 4320);
      expect(threeDays.spanDays, 3);
      expect(threeDays.isMultiDay, isTrue);

      final oneWeek = parseColloquialStudyMinutes('一周');
      expect(oneWeek.isOk, isTrue);
      expect(oneWeek.studyMinutes, 2520);
      expect(oneWeek.wallClockMinutes, 10080);
      expect(oneWeek.spanDays, 7);
      expect(oneWeek.isMultiDay, isTrue);
    });

    test('strictly rejects recurring per-day/per-week rates as ambiguousRecurring', () {
      const recurringInputs = [
        '每天2小时',
        '每天两小时',
        '每日1.5小时',
        '每晚半小时',
        '每周3小时',
        '一天2小时',
        '一天两小时',
        '2h per day',
        'daily 1h',
        '1.5 hours a day',
        '2h/day',
        '2小时/天',
        '30 min every night',
      ];
      for (final input in recurringInputs) {
        final res = parseColloquialStudyMinutes(input);
        expect(res.status, EduDurationParseStatus.ambiguousRecurring, reason: input);
        expect(res.studyMinutes, isNull, reason: input);
        expect(res.clarificationPrompt, isNotEmpty, reason: input);
      }
    });

    test('rejects empty, negative, zero, clock times, absurdly large, and unrecognized inputs as invalid', () {
      const invalidInputs = [
        '',
        '   ',
        '0分钟',
        '0小时',
        '0h',
        '零分钟',
        '-30分钟',
        '-2h',
        '负两小时',
        '999天',
        '10000小时',
        '下午3点',
        '晚上8点半',
        '14:30',
        '3pm',
        '42',
        '目标考90分',
        '随便帮我复习一下',
      ];
      for (final input in invalidInputs) {
        final res = parseColloquialStudyMinutes(input);
        expect(res.status, EduDurationParseStatus.invalid, reason: input);
        expect(res.studyMinutes, isNull, reason: input);
        expect(res.clarificationPrompt, isNotEmpty, reason: input);
      }
    });
  });
}
