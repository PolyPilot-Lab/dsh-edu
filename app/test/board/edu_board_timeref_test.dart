import 'package:dsh_app/board/edu_board_cue.dart';
import 'package:dsh_app/board/edu_board_timeref.dart';
import 'package:dsh_app/speech/edge_tts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('resolveCueTimings', () {
    test('matches Chinese phrases across split WordBoundary tokens (punctuation-insensitive)', () {
      const cues = [
        EduBoardCue(id: 'c1', kind: EduCueKind.circle, stepId: 's1', note: '注意负号！'),
        EduBoardCue(id: 'c2', kind: EduCueKind.laser, stepId: 's1', note: '展开后'),
      ];
      const boundaries = [
        EdgeWordBoundary(offsetMs: 50, durationMs: 220, text: '这里'),
        EdgeWordBoundary(offsetMs: 270, durationMs: 130, text: '要'),
        EdgeWordBoundary(offsetMs: 400, durationMs: 280, text: '注意'),
        EdgeWordBoundary(offsetMs: 680, durationMs: 170, text: '负'),
        EdgeWordBoundary(offsetMs: 850, durationMs: 190, text: '号'),
        EdgeWordBoundary(offsetMs: 1040, durationMs: 40, text: '！'),
        EdgeWordBoundary(offsetMs: 1200, durationMs: 320, text: '展开'),
        EdgeWordBoundary(offsetMs: 1520, durationMs: 180, text: '后'),
        EdgeWordBoundary(offsetMs: 1700, durationMs: 300, text: '得到答案'),
      ];

      final timings = resolveCueTimings(
        cues: cues,
        spokenText: '这里要注意负号！展开后得到答案。',
        boundaries: boundaries,
        cuePhrases: const {'c1': '注意，负号！'},
      );

      expect(timings, hasLength(2));
      expect(timings[0].cue.id, 'c1');
      expect(timings[0].triggerMs, 400);
      expect(timings[0].matchedPhrase, isTrue);

      expect(timings[1].cue.id, 'c2');
      expect(timings[1].triggerMs, 1200);
      expect(timings[1].matchedPhrase, isTrue);
    });

    test('matches cue.note keywords when explicit cuePhrases entry is absent', () {
      const cues = [
        EduBoardCue(id: 'c1', kind: EduCueKind.circle, stepId: 's2', note: '易错点：负号变化'),
        EduBoardCue(id: 'c2', kind: EduCueKind.arrow, stepId: 's2', note: 'Tip: negative sign'),
      ];
      const boundaries = [
        EdgeWordBoundary(offsetMs: 100, durationMs: 300, text: '我们'),
        EdgeWordBoundary(offsetMs: 400, durationMs: 300, text: '看'),
        EdgeWordBoundary(offsetMs: 700, durationMs: 400, text: '负号'),
        EdgeWordBoundary(offsetMs: 1100, durationMs: 350, text: '变化'),
        EdgeWordBoundary(offsetMs: 1600, durationMs: 250, text: 'and'),
        EdgeWordBoundary(offsetMs: 1850, durationMs: 380, text: 'negative'),
        EdgeWordBoundary(offsetMs: 2230, durationMs: 270, text: 'sign'),
      ];

      final timings = resolveCueTimings(
        cues: cues,
        spokenText: '我们看负号变化 and negative sign',
        boundaries: boundaries,
      );

      expect(timings[0].triggerMs, 700);
      expect(timings[0].matchedPhrase, isTrue);
      expect(timings[1].triggerMs, 1850);
      expect(timings[1].matchedPhrase, isTrue);
    });

    test('matches English phrases case- and punctuation-insensitively and prefers whole-token alignment', () {
      const cues = [
        EduBoardCue(id: 'e1', kind: EduCueKind.underline, stepId: 's1'),
        EduBoardCue(id: 'e2', kind: EduCueKind.circle, stepId: 's1'),
      ];
      const boundaries = [
        EdgeWordBoundary(offsetMs: 0, durationMs: 300, text: 'First'),
        EdgeWordBoundary(offsetMs: 300, durationMs: 400, text: 'design'),
        EdgeWordBoundary(offsetMs: 700, durationMs: 200, text: 'the'),
        EdgeWordBoundary(offsetMs: 900, durationMs: 350, text: 'sign'),
        EdgeWordBoundary(offsetMs: 1250, durationMs: 250, text: 'of'),
        EdgeWordBoundary(offsetMs: 1500, durationMs: 450, text: 'derivative'),
        EdgeWordBoundary(offsetMs: 1950, durationMs: 50, text: '.'),
      ];

      final timings = resolveCueTimings(
        cues: cues,
        spokenText: 'First design the sign of derivative.',
        boundaries: boundaries,
        cuePhrases: const {
          'e1': 'Sign',
          'e2': 'OF DERIVATIVE!',
        },
      );

      // Should match standalone "sign" (900ms), NOT substring inside "design" (300ms).
      expect(timings[0].triggerMs, 900);
      expect(timings[0].matchedPhrase, isTrue);
      expect(timings[1].triggerMs, 1250);
      expect(timings[1].matchedPhrase, isTrue);
    });

    test('interpolates timestamp when Chinese keyword begins mid-token', () {
      const cues = [
        EduBoardCue(id: 'm1', kind: EduCueKind.circle, stepId: 's1', note: '负号'),
      ];
      const boundaries = [
        EdgeWordBoundary(offsetMs: 200, durationMs: 800, text: '注意负号'),
      ];

      final timings = resolveCueTimings(
        cues: cues,
        spokenText: '注意负号',
        boundaries: boundaries,
      );

      // '负' is char index 2 of 4 in a 800ms token starting at 200ms -> 200 + 400 = 600ms.
      expect(timings.single.triggerMs, 600);
      expect(timings.single.matchedPhrase, isTrue);
    });

    test('advances cursor monotonically when identical phrases repeat sequentially', () {
      const cues = [
        EduBoardCue(id: 'r1', kind: EduCueKind.focus, stepId: 's1', note: '代入'),
        EduBoardCue(id: 'r2', kind: EduCueKind.circle, stepId: 's2', note: '代入'),
      ];
      const boundaries = [
        EdgeWordBoundary(offsetMs: 100, durationMs: 250, text: '先'),
        EdgeWordBoundary(offsetMs: 350, durationMs: 300, text: '代入'),
        EdgeWordBoundary(offsetMs: 650, durationMs: 250, text: '上限'),
        EdgeWordBoundary(offsetMs: 1200, durationMs: 200, text: '再'),
        EdgeWordBoundary(offsetMs: 1400, durationMs: 300, text: '代入'),
        EdgeWordBoundary(offsetMs: 1700, durationMs: 250, text: '下限'),
      ];

      final timings = resolveCueTimings(
        cues: cues,
        spokenText: '先代入上限，再代入下限。',
        boundaries: boundaries,
      );

      expect(timings[0].triggerMs, 350);
      expect(timings[0].matchedPhrase, isTrue);
      expect(timings[1].triggerMs, 1400);
      expect(timings[1].matchedPhrase, isTrue);
    });

    test('falls back gracefully to staggered timing when boundaries are empty', () {
      const cues = [
        EduBoardCue(id: 'f1', kind: EduCueKind.focus, stepId: 's1', note: '第一步'),
        EduBoardCue(id: 'f2', kind: EduCueKind.circle, stepId: 's1', note: '第二步'),
        EduBoardCue(id: 'f3', kind: EduCueKind.laser, stepId: 's1'),
      ];

      final timings = resolveCueTimings(
        cues: cues,
        spokenText: '第一步先移项，第二步合并同类项。',
        boundaries: const [],
        fallbackStartMs: 450,
        fallbackStaggerMs: 550,
      );

      expect(timings, hasLength(3));
      expect(timings.map((t) => t.triggerMs).toList(), [450, 1000, 1550]);
      expect(timings.every((t) => !t.matchedPhrase), isTrue);
    });

    test('falls back proportionally for unmatched cues while preserving matched cues', () {
      const cues = [
        EduBoardCue(id: 'u1', kind: EduCueKind.circle, stepId: 's1'),
        EduBoardCue(id: 'u2', kind: EduCueKind.laser, stepId: 's1'),
      ];
      const boundaries = [
        EdgeWordBoundary(offsetMs: 100, durationMs: 300, text: '这里'),
        EdgeWordBoundary(offsetMs: 400, durationMs: 400, text: '消元'),
        EdgeWordBoundary(offsetMs: 800, durationMs: 200, text: '完成'),
      ];

      final timings = resolveCueTimings(
        cues: cues,
        spokenText: '这里消元完成',
        boundaries: boundaries,
        cuePhrases: const {
          'u1': '消元',
          'u2': '不存在的词组',
        },
        fallbackStartMs: 450,
        fallbackStaggerMs: 550,
      );

      expect(timings[0].triggerMs, 400);
      expect(timings[0].matchedPhrase, isTrue);
      expect(timings[1].matchedPhrase, isFalse);
      expect(timings[1].triggerMs, inInclusiveRange(0, 1000));
    });
  });

  group('progressAtMs', () {
    test('interpolates smoothly within words, holds across pauses, and clamps 0..1', () {
      const boundaries = [
        EdgeWordBoundary(offsetMs: 100, durationMs: 400, text: '你好'),
        EdgeWordBoundary(offsetMs: 900, durationMs: 400, text: '世界'),
      ];

      expect(progressAtMs(-50, boundaries, totalDurationMs: 1300), 0.0);
      expect(progressAtMs(0, boundaries, totalDurationMs: 1300), 0.0);
      expect(progressAtMs(100, boundaries, totalDurationMs: 1300), 0.0);
      // Halfway through first 2-char token (out of 4 total chars) -> 0.25.
      expect(progressAtMs(300, boundaries, totalDurationMs: 1300), closeTo(0.25, 1e-9));
      // End of first token -> 0.50.
      expect(progressAtMs(500, boundaries, totalDurationMs: 1300), closeTo(0.5, 1e-9));
      // Breath pause between 500ms and 900ms holds steady at 0.50.
      expect(progressAtMs(700, boundaries, totalDurationMs: 1300), closeTo(0.5, 1e-9));
      // Halfway through second token -> 0.75.
      expect(progressAtMs(1100, boundaries, totalDurationMs: 1300), closeTo(0.75, 1e-9));
      // End of speech and beyond -> 1.0.
      expect(progressAtMs(1300, boundaries, totalDurationMs: 1300), 1.0);
      expect(progressAtMs(2000, boundaries, totalDurationMs: 1300), 1.0);

      // Strictly monotonically non-decreasing across the timeline.
      var prev = 0.0;
      for (var ms = 0; ms <= 1500; ms += 25) {
        final p = progressAtMs(ms, boundaries, totalDurationMs: 1300);
        expect(p, greaterThanOrEqualTo(prev));
        expect(p, inInclusiveRange(0.0, 1.0));
        prev = p;
      }
    });

    test('falls back to linear progress when boundaries are empty', () {
      expect(progressAtMs(0, const [], totalDurationMs: 2000), 0.0);
      expect(progressAtMs(500, const [], totalDurationMs: 2000), closeTo(0.25, 1e-9));
      expect(progressAtMs(1000, const [], totalDurationMs: 2000), closeTo(0.5, 1e-9));
      expect(progressAtMs(2500, const [], totalDurationMs: 2000), 1.0);
      expect(progressAtMs(500, const [], totalDurationMs: 0), 0.0);
      expect(progressAtMs(500, const [], totalDurationMs: -100), 0.0);
    });
  });
}
