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

    test('undo() preserves activeStepIndex across advanceToStep and guards stale wrapUpRequested', () {
      final slowed = const EduLessonPaceState(activeStepIndex: 0).slower().state;
      final advanced = slowed.advanceToStep(4);
      final undone = advanced.undo();
      expect(undone.depth, EduReviewDepth.rusty);
      expect(undone.activeStepIndex, 4);
      expect(undone.faster().command.anchorStepIndex, 4);

      final wrapped = const EduLessonPaceState(activeStepIndex: 1).faster().state.faster().state;
      expect(wrapped.wrapUpRequested, isTrue);
      final afterStepChange = wrapped.advanceToStep(3).slower().state.undo();
      expect(afterStepChange.activeStepIndex, 3);
      expect(afterStepChange.wrapUpRequested, isFalse);

      // honestStatusNote reports pausedLectureStepIndex when advancing during a pending check.
      final pendingAt2 = const EduLessonPaceState(activeStepIndex: 1).requestOneQuestion().state;
      final movedTo5 = pendingAt2.advanceToStep(4);
      expect(movedTo5.honestStatusNote, contains('保留第 2 步进度'));
    });

    test('resetToDefault(queueIfBusy: true) supersedes prior queued directives without orphaning pending checks', () {
      final queuedCheck = const EduLessonPaceState(activeStepIndex: 2)
          .slower(queueIfBusy: true)
          .state
          .requestOneQuestion(queueIfBusy: true)
          .state;
      expect(queuedCheck.pendingCheckSequences, [2]);
      expect(queuedCheck.queuedCommands, hasLength(2));

      final resetBusy = queuedCheck.resetToDefault(queueIfBusy: true);
      expect(resetBusy.state.isDefault, isTrue);
      expect(resetBusy.state.pendingCheckSequences, isEmpty);
      expect(resetBusy.state.pausedLectureStepIndex, isNull);
      expect(resetBusy.state.queuedCommands.map((c) => c.action).toList(), [EduPaceAction.reset]);

      // Undo BEFORE flush restores prior pending check and unflushed queued directives.
      final undoneBeforeFlush = resetBusy.state.undo();
      expect(undoneBeforeFlush.pendingCheckSequences, [2]);
      expect(undoneBeforeFlush.queuedCommands.map((c) => c.action).toList(), [
        EduPaceAction.expand,
        EduPaceAction.oneQuestion,
      ]);

      // Flushing busy reset emits only reset; undoing AFTER flush never resurrects flushed commands.
      final flushed = resetBusy.state.flushQueuedCommands();
      expect(flushed.flushed.map((c) => c.action).toList(), [EduPaceAction.reset]);
      final undoneAfterFlush = flushed.state.undo();
      expect(undoneAfterFlush.queuedCommands, isEmpty);
    });

    test('tryFromJson enforces monotonic commandSeq, clamps memento granularity, bounds collections, and tolerates NaN/Infinity', () {
      final restored = EduLessonPaceState.tryFromJson({
        'depth': 'rusty',
        'pendingCheckSequences': [4],
        'commandSeq': 0,
        'history': [
          {
            'depth': 'lost',
            'activeStepIndex': 1,
            'extraExpansionLevel': 99,
            'pendingCheckSequences': [4],
          },
        ],
      })!;
      expect(restored.commandSeq, 4);
      final nextCheck = restored.requestOneQuestion();
      expect(nextCheck.command.sequence, 5);
      expect(nextCheck.state.pendingCheckSequences, [4, 5]);
      expect(restored.undo().extraExpansionLevel, 2);
      expect(restored.undo().effectiveSubStepGranularity, 8);

      // Non-finite doubles never throw UnsupportedError.
      final nanSafe = EduLessonPaceState.tryFromJson({
        'depth': 'rusty',
        'activeStepIndex': double.nan,
        'commandSeq': double.infinity,
        'completedCheckCount': double.negativeInfinity,
      });
      expect(nanSafe, isNotNull);
      expect(nanSafe!.activeStepIndex, 0);
      expect(nanSafe.commandSeq, 0);

      // History truncation at maxHistoryDepth (16), extraExpansionLevel cap (2), negative step clamp.
      var st = const EduLessonPaceState();
      for (var i = 0; i < 20; i++) {
        st = st.slower().state;
      }
      expect(st.history, hasLength(EduLessonPaceState.maxHistoryDepth));
      expect(st.extraExpansionLevel, 2);
      expect(st.effectiveSubStepGranularity, 8);
      expect(st.advanceToStep(-5).activeStepIndex, 0);
    });
  });

  group('parseColloquialStudyMinutes', () {
    test('parses exact Chinese and English sub-day durations accurately', () {
      expect(parseColloquialStudyMinutes('四十五分钟').studyMinutes, 45);
      expect(parseColloquialStudyMinutes('一百零五分钟').studyMinutes, 105);
      expect(parseColloquialStudyMinutes('半小时').studyMinutes, 30);
      expect(parseColloquialStudyMinutes('半个小时').studyMinutes, 30);
      expect(parseColloquialStudyMinutes('half an hour').studyMinutes, 30);
      expect(parseColloquialStudyMinutes('一个半小时').studyMinutes, 90);
      expect(parseColloquialStudyMinutes('an hour and a half').studyMinutes, 90);
      expect(parseColloquialStudyMinutes('two hours and a half').studyMinutes, 150);
      expect(parseColloquialStudyMinutes('1小时30分').studyMinutes, 90);
      expect(parseColloquialStudyMinutes('1小时又30分钟').studyMinutes, 90);
      expect(parseColloquialStudyMinutes('1 hour and 30 minutes').studyMinutes, 90);
      expect(parseColloquialStudyMinutes('one hour 30 minutes').studyMinutes, 90);
      expect(parseColloquialStudyMinutes('1小时0分').studyMinutes, 60);
      expect(parseColloquialStudyMinutes('2h 0m').studyMinutes, 120);
      expect(parseColloquialStudyMinutes('1h30m').studyMinutes, 90);
      expect(parseColloquialStudyMinutes('两小时').studyMinutes, 120);
      expect(parseColloquialStudyMinutes('2h').studyMinutes, 120);
      expect(parseColloquialStudyMinutes('２小时').studyMinutes, 120);
      expect(parseColloquialStudyMinutes('2.5小时').studyMinutes, 150);
      expect(parseColloquialStudyMinutes('90min').studyMinutes, 90);
      expect(parseColloquialStudyMinutes('1.5 hrs').studyMinutes, 90);
      expect(parseColloquialStudyMinutes('八十小时').studyMinutes, 4800);
      expect(parseColloquialStudyMinutes('八十小时').isApproximate, isFalse);
      expect(parseColloquialStudyMinutes('一刻钟').studyMinutes, 15);
      expect(parseColloquialStudyMinutes('三刻钟').studyMinutes, 45);

      // Explicit numeric unit overrides broader time-of-day word or start clock time in natural sentence.
      expect(parseColloquialStudyMinutes('我今晚大概有1小时复习高数').studyMinutes, 60);
      expect(parseColloquialStudyMinutes('我有1小时30分钟来刷题').studyMinutes, 90);
      expect(parseColloquialStudyMinutes('下午3点后学45分钟').studyMinutes, 45);
      expect(parseColloquialStudyMinutes('14:30开始学30分钟').studyMinutes, 30);
      expect(parseColloquialStudyMinutes('0 math 2 hours').studyMinutes, 120);
      expect(parseColloquialStudyMinutes('零分起步，今晚学2小时').studyMinutes, 120);
      expect(parseColloquialStudyMinutes('two hours').studyMinutes, 120);
      expect(parseColloquialStudyMinutes('thirty minutes').studyMinutes, 30);
    });

    test('parses approximate ranges and colloquial time-of-day blocks with isApproximate=true', () {
      final fuzzy = parseColloquialStudyMinutes('两三个小时');
      expect(fuzzy.isOk, isTrue);
      expect(fuzzy.studyMinutes, 150);
      expect(fuzzy.isApproximate, isTrue);

      for (final expr in const ['一两小时', '一两个小时']) {
        final res = parseColloquialStudyMinutes(expr);
        expect(res.isOk, isTrue, reason: expr);
        expect(res.studyMinutes, 90, reason: expr);
        expect(res.isApproximate, isTrue, reason: expr);
      }

      for (final expr in const ['2-3h', '2 - 3小时', '2–3小时']) {
        final res = parseColloquialStudyMinutes(expr);
        expect(res.isOk, isTrue, reason: expr);
        expect(res.studyMinutes, 150, reason: expr);
        expect(res.isApproximate, isTrue, reason: expr);
      }

      final minRange = parseColloquialStudyMinutes('30 - 45分钟');
      expect(minRange.studyMinutes, 38);
      expect(minRange.isApproximate, isTrue);

      final fuzzyDays = parseColloquialStudyMinutes('一两天');
      expect(fuzzyDays.isOk, isTrue);
      expect(fuzzyDays.studyMinutes, 360);
      expect(fuzzyDays.spanDays, 2);
      expect(fuzzyDays.isApproximate, isTrue);

      final allNighter = parseColloquialStudyMinutes('通宵复习');
      expect(allNighter.studyMinutes, 300);
      expect(allNighter.isApproximate, isTrue);

      for (final expr in const ['一晚上', '今晚', '一下午', '一上午', '半天', 'half a day', 'tonight']) {
        final res = parseColloquialStudyMinutes(expr);
        expect(res.isOk, isTrue, reason: expr);
        expect(res.studyMinutes, 180, reason: expr);
        expect(res.isApproximate, isTrue, reason: expr);
        expect(res.isMultiDay, isFalse, reason: expr);
      }
    });

    test('distinguishes study-budget minutes from wall-clock multi-day spans aligned with exam planner tiers', () {
      for (final expr in const ['一整天', '一天', '1天', 'one day']) {
        final res = parseColloquialStudyMinutes(expr);
        expect(res.isOk, isTrue, reason: expr);
        expect(res.studyMinutes, 240, reason: expr);
        expect(res.wallClockMinutes, 1440, reason: expr);
        expect(res.spanDays, 1, reason: expr);
        expect(res.isMultiDay, isFalse, reason: expr);
        expect(res.isCycle, isTrue, reason: expr);
      }

      final twoDays = parseColloquialStudyMinutes('两天');
      expect(twoDays.studyMinutes, 480);
      expect(twoDays.wallClockMinutes, 2880);
      expect(twoDays.spanDays, 2);
      expect(twoDays.isMultiDay, isTrue);

      final threeDays = parseColloquialStudyMinutes('三天');
      expect(threeDays.isOk, isTrue);
      expect(threeDays.studyMinutes, 450);
      expect(threeDays.wallClockMinutes, 4320);
      expect(threeDays.spanDays, 3);
      expect(threeDays.isMultiDay, isTrue);

      final tonightPlus3 = parseColloquialStudyMinutes('今晚开始复习，一共3天');
      expect(tonightPlus3.studyMinutes, 450);
      expect(tonightPlus3.spanDays, 3);

      final oneWeek = parseColloquialStudyMinutes('一周');
      expect(oneWeek.isOk, isTrue);
      expect(oneWeek.studyMinutes, 1050);
      expect(oneWeek.wallClockMinutes, 10080);
      expect(oneWeek.spanDays, 7);
      expect(oneWeek.isMultiDay, isTrue);

      final oneAndHalfWeeks = parseColloquialStudyMinutes('一个半星期');
      expect(oneAndHalfWeeks.studyMinutes, 1575);
      expect(oneAndHalfWeeks.spanDays, 11);

      final weekAndHalf = parseColloquialStudyMinutes('一周半');
      expect(weekAndHalf.studyMinutes, 1575);

      // Canonical formatted multi-day spans round-trip cleanly.
      final formatted1d1h = parseColloquialStudyMinutes('1 天 1 小时');
      expect(formatted1d1h.isOk, isTrue);
      expect(formatted1d1h.wallClockMinutes, 1500);

      final formatted2d3h = parseColloquialStudyMinutes('2 天 3 小时');
      expect(formatted2d3h.isOk, isTrue);
      expect(formatted2d3h.wallClockMinutes, 3060);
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
        '一天复习2小时',
        '一天能学2小时',
        '一天大概学2小时',
        '一天2-3小时',
        '一天一个半小时',
        '一个星期3小时',
        '2小时／天',
        '2h per day',
        'daily 1h',
        '1.5 hours a day',
        'two hours a day',
        'an hour a day',
        'one hour a day',
        'half an hour a day',
        'thirty minutes a day',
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

    test('rejects empty, negative, zero, clock times, STEM formulas, calendar dates, scores, and absurd inputs as invalid', () {
      const invalidInputs = [
        '',
        '   ',
        '0分钟',
        '0小时',
        '0h',
        '零分钟',
        '0.001天',
        '0.001 days',
        '-30分钟',
        '－30分钟',
        '-2h',
        '-2 - 3小时',
        '负两小时',
        '八十天',
        '九十天',
        '999天',
        '10000小时',
        '下午3点',
        '晚上8点半',
        '晚上8点15分',
        '14:30',
        '3pm',
        '42',
        '目标考90分',
        '目标考80-90分',
        '想考85~95分',
        '考了90分',
        '1-2分数',
        '1-2分子',
        'nowadays',
        'help me plan day 1',
        'exam plan days',
        '复习C2H5OH',
        '讲一下C6H12O6',
        '2H2 + O2',
        '6月15日考试',
        '5月3日考试',
        '2026年5月1日期末',
        '半周期',
        '2周期函数',
        '复习二分法',
        '复习三分之一',
        '随便帮我复习一下',
      ];
      for (final input in invalidInputs) {
        final res = parseColloquialStudyMinutes(input);
        expect(res.status, EduDurationParseStatus.invalid, reason: input);
        expect(res.studyMinutes, isNull, reason: input);
        expect(res.clarificationPrompt, isNotEmpty, reason: input);
      }
      // Length-capped against quadratic backtracking on oversized input.
      expect(parseColloquialStudyMinutes('1' * 2000).status, EduDurationParseStatus.invalid);
    });
  });
}
