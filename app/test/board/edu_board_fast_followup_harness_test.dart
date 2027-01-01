import 'package:dsh_app/board/edu_board_intent.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_patch.dart';
import 'package:dsh_app/board/edu_board_player.dart';
import 'package:dsh_app/state/app_notes.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const baseJson = '''
{
  "id": "board-deriv",
  "title": "导数推导",
  "steps": [
    {"id": "s1", "kind": "intuition", "title": "割线逼近", "body": "两点连线斜率", "say": "先看割线斜率"},
    {"id": "s2", "kind": "derivation", "title": "幂函数求导", "body": "把指数提到前面", "formula": "f'(x)=2x", "say": "把指数二提到前面"}
  ]
}
''';
  final baseDoc = parseEduBoard(baseJson)!;

  group('extractStreamingEduBoardPatches', () {
    test('retains inline steps through every fragment of the closing fence', () {
      for (final fence in ['```', '~~~~']) {
        final start = '${fence}dsh-board-patch\r\n{"op":"append_step","body":"补充"}\r\n  ';
        for (var n = 0; n <= fence.length; n++) {
          final snap = extractStreamingEduBoardPatches(start + fence.substring(0, n));
          expect(snap.isStreaming, n < fence.length);
          expect(snap.ops, hasLength(1), reason: 'fence $fence fragment $n');
          expect(applyEduBoardPatches(baseDoc, snap.ops).doc.steps.last.body, '补充');
        }
      }
    });

    test('emits step 1 immediately while branch_from fence is still streaming step 2', () {
      const streaming = '''
```dsh-board-patch
{"op":"branch_from","from":"s2","title":"追问精讲","steps":[
  {"id":"b1","title":"为什么降幂","body":"展开 (x+h)^2 后高阶项趋近零","formula":"\\\\frac{(x+h)^2-x^2}{h}=2x+h","say":"展开平方后只剩 2x 加 h"},
  {"id":"b2","title":"取极限看结果","body":"令 h 趋近''';

      final snap = extractStreamingEduBoardPatches(streaming);
      expect(snap.isStreaming, isTrue);
      expect(snap.pendingStepTitle, '取极限看结果');
      expect(snap.ops, hasLength(1));

      final op = snap.ops.single as EduBoardBranchFromPatch;
      expect(op.fromStepId, 's2');
      expect(op.branchTitle, '追问精讲');
      expect(op.steps, hasLength(1));
      expect(op.steps.single.id, 'b1');
      expect(op.steps.single.say, '展开平方后只剩 2x 加 h');

      final applied = applyEduBoardPatches(baseDoc, snap.ops);
      expect(applied.doc.steps.map((s) => s.id), ['s1', 's2', 'b1']);
      expect(applied.branchLinks.single.fromStepId, 's2');
    });

    test('combines previously closed patch fences with an open trailing patch fence', () {
      const combined = '''
```dsh-board-patch
{"op":"branch_from","from":"s1","title":"先补直觉","steps":[{"id":"b0","title":"直觉","body":"割线斜率","say":"先看斜率"}]}
```
```dsh-board-patch
{"op":"append_step","steps":[{"id":"b1","title":"继续拆解","body":"代入 h 趋近 0","say":"再令 h 趋近零"},{"id":"b2","title":"验证特例","body":"取 x=1''';

      final snap = extractStreamingEduBoardPatches(combined);
      expect(snap.isStreaming, isTrue);
      expect(snap.ops, hasLength(2));
      expect(snap.pendingStepTitle, '验证特例');

      final applied = applyEduBoardPatches(baseDoc, snap.ops);
      expect(applied.doc.steps.map((s) => s.id), ['s1', 's2', 'b0', 'b1']);
    });

    test('returns isStreaming=false when all patch fences are closed', () {
      const closed = '''
```dsh-board-patch
{"op":"branch_from","from":"s2","title":"追问精讲","steps":[{"id":"b1","title":"展开","body":"二项展开","say":"展开即可"}]}
```
''';
      final snap = extractStreamingEduBoardPatches(closed);
      expect(snap.isStreaming, isFalse);
      expect(snap.pendingStepTitle, isNull);
      expect(snap.ops, hasLength(1));
    });
  });

  group('buildEduBoardFollowUpPayload', () {
    test('builds concise default follow-up when question is empty and pins parentStepId in hidden note', () {
      final payload = buildEduBoardFollowUpPayload(steps: [baseDoc.steps[1]], regionLabel: '公式区', question: '   ');

      expect(payload.parentStepId, 's2');
      expect(payload.visibleMessage, '请把白板第 2 步「幂函数求导」（公式区）再讲细一点');
      expect(payload.modelNote, contains('"from":"s2"'));
      expect(payload.modelNote, contains('dsh-board-patch'));
      expect(payload.modelNote, contains('无需开场白'));

      final wire = '${payload.visibleMessage}\n${appNote(payload.modelNote)}';
      expect(withoutAppNotes(wire), payload.visibleMessage);
      expect(isEduBoardFollowUpMessage(payload.visibleMessage), isTrue);
      expect(detectEduLearningIntent(payload.visibleMessage), EduLearningIntent.none);
    });

    test('serializes quotes inside follow-up anchors as JSON', () {
      final doc = parseEduBoard(baseJson.replaceFirst('s1', r's\"1'))!;
      final payload = buildEduBoardFollowUpPayload(steps: [doc.steps.first]);
      expect(payload.modelNote, contains(r'"from":"s\"1"'));
      expect(payload.modelNote, contains(r'["s\"1"]'));
    });

    test('preserves custom user question and multi-step anchor', () {
      final payload = buildEduBoardFollowUpPayload(steps: baseDoc.steps, question: '为什么 h 平方可以直接丢掉？');

      expect(payload.parentStepId, 's1');
      expect(payload.visibleMessage, '针对白板第 1 步、第 2 步：为什么 h 平方可以直接丢掉？');
      expect(payload.modelNote, contains('["s1","s2"]'));
    });
  });

  group('EduBoardPlayer.followStream', () {
    test('seamlessly extends active playback when streaming appends step 2', () {
      final step1Only = applyEduBoardPatches(baseDoc, [
        const EduBoardBranchFromPatch(
          fromStepId: 's2',
          branchTitle: '追问精讲',
          steps: [EduBoardStepDraft(id: 'b1', title: '第一步', body: '要点一', say: '第一步口语')],
        ),
      ]).doc;

      final player = EduBoardPlayer(doc: step1Only, gateMs: 0, minWriteMs: 500, maxWriteMs: 500, gapMs: 100);
      player.start(fromIndex: 2, nowMs: 0);
      player.tick(0);
      player.onVoiceStarted('b1', nowMs: 10);
      expect(player.currentStepId, 'b1');
      expect(player.phase, EduPlayerPhase.writing);

      // Step 2 streams in while step 1 ("b1") is actively writing & speaking.
      final withStep2 = applyEduBoardPatches(baseDoc, [
        const EduBoardBranchFromPatch(
          fromStepId: 's2',
          branchTitle: '追问精讲',
          steps: [
            EduBoardStepDraft(id: 'b1', title: '第一步', body: '要点一', say: '第一步口语'),
            EduBoardStepDraft(id: 'b2', title: '第二步', body: '要点二', say: '第二步口语'),
          ],
        ),
      ]).doc;

      expect(player.followStream(withStep2), isTrue);
      expect(player.currentStepId, 'b1');
      expect(player.phase, EduPlayerPhase.writing);

      // Finish writing + voice on b1 -> advances seamlessly into newly streamed b2.
      player.tick(520);
      player.onVoiceEnded('b1', nowMs: 600);
      final effects = player.tick(720);
      expect(effects.whereType<EduPlayerAdvanceEffect>().single.toStepId, 'b2');
    });

    test('rejects a rewritten step with the same IDs and leaves playback unchanged', () {
      final player = EduBoardPlayer(doc: baseDoc)..start(fromIndex: 0, nowMs: 0);
      final revision = parseEduBoard(baseJson.replaceFirst('两点连线斜率', '改后的第一步'))!;
      expect(revision.effectiveLedgerKey, baseDoc.effectiveLedgerKey);
      expect(player.followStream(revision), isFalse);
      expect(player.doc, same(baseDoc));
      expect(player.currentStepId, 's1');
    });

    test('returns false when active step id changed', () {
      final player = EduBoardPlayer(doc: baseDoc);
      player.start(fromIndex: 1, nowMs: 0);
      final replaced = parseEduBoard('{"id":"other","title":"新板","steps":[{"id":"x1","title":"A","body":"B"}]}')!;
      expect(player.followStream(replaced), isFalse);
    });
  });
}
