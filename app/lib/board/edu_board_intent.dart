// Pure-Dart learning-intent detector and lightweight board-followup harness for DSH-EDU.
// Kept outside lib/ui/ to obey test/arch/import_direction_test.dart.

import 'dart:convert';

import '../diagnostics/secret_mask.dart' show maskSecrets;
import 'edu_board_model.dart' show EduBoardStep;

/// High-level pedagogical intent detected from a student's newly sent prompt.
enum EduLearningKind {
  /// Ordinary chat, acknowledgement, command, or non-study input.
  none,

  /// The student already asked for a board, including the material intake action.
  whiteboard,

  /// Asking to learn or understand a concept, intuition, principle, or comparison.
  concept,

  /// Asking for a step-by-step derivation, proof, or formula walkthrough.
  derivation,

  /// Asking to solve, break down, or explain a concrete exercise/example.
  problem,

  /// Asking for exam review, chapter summary, or concept consolidation.
  review,

  /// Uploading study material or problem photos to learn/solve.
  uploadStudy,
}

/// Detection outcome for whether a student message expresses learning intent.
final class EduLearningIntent {
  const EduLearningIntent({
    required this.kind,
    this.topic = '',
  });

  static const none = EduLearningIntent(kind: EduLearningKind.none);

  final EduLearningKind kind;

  /// Clean, concise topic snippet (<= 20 chars) for prompt copy, or empty when generic.
  final String topic;

  bool get isLearning => kind != EduLearningKind.none;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EduLearningIntent && other.kind == kind && other.topic == topic;

  @override
  int get hashCode => Object.hash(kind, topic);

  @override
  String toString() => 'EduLearningIntent(kind: $kind, topic: "$topic")';
}

final RegExp _kControlOrBidiRe = RegExp(r'[\u0000-\u001F\u007F\u202A-\u202E\u2066-\u2069]');
final RegExp _kAttachedFileLineRe = RegExp(r'^Attached file:\s*.*$', multiLine: true);
final RegExp _kPureAckOrShortAnswerRe = RegExp(
  r'^(?:'
  r'好(?:的|呀|啦|吧|哦|噢)?|行(?:吧)?|可以|收到|明白(?:了)?|懂了|知道了|了解|没问题|谢谢(?:你|老师)?|多谢|感谢|嗯(?:嗯)?|哦(?:哦)?|继续|下一步|下一题|下一个|跳过|算了|不用了|再见|拜拜|你好|嗨|哈喽'
  r'|ok(?:ay)?|yes|yep|yeah|no|nope|thanks?|thank you|thx|got it|understood|clear|next|continue|skip|bye|hi|hello'
  r'|[A-Ha-h]'
  r'|[+-]?\d+(?:\.\d+)?(?:/\d+)?%?'
  r'|[a-zA-Z]\s*=\s*[+-]?\d+(?:\.\d+)?(?:/\d+)?'
  r')[\s!！。.,，~～?？]*$',
  caseSensitive: false,
);
final RegExp _kNonStudyUploadActionRe = RegExp(
  r'(?:压缩(?:一下)?|转格式|转换格式|改名|重命名|裁剪|去水印|合并\s*pdf|拆分\s*pdf|\bcompress\b|\bconvert format\b|\brename\b)',
  caseSensitive: false,
);

// The first complete step can be rendered while the rest of the reply is still
// streaming. Leave the board id to the host's session/message fallback.
const eduBoardTeachingNote = r'''
本轮在 DSH-EDU 中。讲新概念、推导或例题时，应用会直接渲染回复里的原生互动白板。普通讲解无需先加载 edu-board/dsh-edu 技能或调用工具绘图，不要创建 HTML、网页、文件或附件。
题意清楚就从下面的 Markdown 围栏开始，填入本题内容。先写完一个简短、有用的步骤，再在同一 steps 数组续写，不要先报计划。
```dsh-board
{"title":"课题","reveal":"step","steps":[{"id":"s1","title":"第一步","body":"关键思路及理由","say":"一句口语讲解"}]}
```
每步 id 唯一。按需补 formula、cues、lab，有原页时用 sourceRef 标注 file 和 page。围栏后简述要点。
追问已有板书用 dsh-board-patch。资料不足先问清，不猜题。只要提示、练习、查阅或不需要讲解时遵从原请求。
''';

/// Compact payload prepared for an in-board follow-up so the model streams a
/// targeted `dsh-board-patch` branch immediately without preamble or tool detours.
final class EduBoardFollowUpPayload {
  const EduBoardFollowUpPayload({
    required this.visibleMessage,
    required this.modelNote,
    required this.parentStepId,
  });

  final String visibleMessage;
  final String modelNote;
  final String parentStepId;
}

/// Builds a minimal, fast-path whiteboard follow-up prompt + hidden model harness
/// note targeting [steps] (anchoring the branch on `steps.first.id`).
///
/// Leaving [question] empty produces a concise default request to unpack the step
/// directly so the student can tap the right-side button and start listening at once.
EduBoardFollowUpPayload buildEduBoardFollowUpPayload({
  required List<EduBoardStep> steps,
  String? regionLabel,
  String? question,
}) {
  assert(steps.isNotEmpty, 'Follow-up requires at least one target whiteboard step.');
  final primary = steps.first;
  final region = regionLabel?.trim();
  final regionNote = region != null && region.isNotEmpty ? '（$region）' : '';
  final stepAnchor = steps.length == 1
      ? '白板第 ${primary.order + 1} 步「${primary.title.trim()}」$regionNote'
      : '白板${steps.map((s) => '第 ${s.order + 1} 步').join('、')}$regionNote';
  final asked = question?.trim() ?? '';
  final visible = asked.isEmpty ? '请把$stepAnchor再讲细一点' : '针对$stepAnchor：$asked';

  final stepIds = jsonEncode([for (final step in steps) step.id]);
  final note =
      '白板快捷追问（直接开讲）：无需开场白、无需调用工具/账本/建文件，直接以 ```dsh-board-patch 开头，'
      '按 {"op":"branch_from","from":${jsonEncode(primary.id)},"title":"追问精讲","steps":[{"id":"b1","title":"核心拆解","body":"简短板书要点","formula":"可选纯LaTeX","say":"自然口语，不写LaTeX"}]} '
      '输出 1–2 个简短步骤（关联步骤 $stepIds）。先写完第 1 步应用即刻开讲；围栏后最多 1 句收尾，不复述板书。';

  return EduBoardFollowUpPayload(
    visibleMessage: visible,
    modelNote: note,
    parentStepId: primary.id,
  );
}

/// Returns true when [rawText] is a direct whiteboard follow-up message that
/// should stay inside the active board instead of spawning the 3s auto-prompt.
bool isEduBoardFollowUpMessage(String rawText) {
  final t = rawText.trimLeft();
  return t.startsWith('针对白板第 ') || t.startsWith('请把白板第 ') || t.startsWith('请把白板第');
}

final _boardRequest = RegExp(
  r'秒讲|(?:用|打开|开启|开|上|在)(?:一块)?(?:互动|原生)?白板|白板(?:分步)?(?:精讲|讲解|讲讲|讲一下)|\b(?:use|open|on) (?:a |the )?whiteboard\b',
  caseSensitive: false,
);

final _boardDeclined = RegExp(
  r'(?:不(?:要|用|需要|想|希望|必|能|准|许|得)?|别|无需|禁止|勿)\s*(?:(?:再|自动|给我|帮我|为我)\s*)*'
  r'(?:(?:(?:使用|用|打开|开启|开|上|在|切换到)\s*)?(?:一块)?(?:原生|互动)?白板|秒讲)'
  r"|\b(?:do\s+not|don['’]t|never|not\s+to|without|no)\s+(?:want\s+to\s+)?(?:automatically\s+)?"
  r'(?:(?:use|using|open|opening|show|showing|want|'
  // Keep the object of "explain … on" inside its own clause.
  r"(?:explain|teach|draw|show)(?:\s+(?!(?:but|then|instead|and)\b)[\w’'-]+)*\s+on)"
  r'\s+)?(?:(?:a|the)\s+)?whiteboard\b',
  caseSensitive: false,
);

/// A model may still send a board after the student explicitly declined one.
bool explicitlyDeclinesEduBoard(String text) => _boardDeclined.hasMatch(text.replaceAll(_kControlOrBidiRe, ' '));

final _skipLesson = RegExp(
  r'只(?:要|给|用)(?:我)?(?:文字|文本|答案|结论|(?:一|1|下一)?步?提示)'
  r'|只提示下一步|暂不显示完整解答'
  r'|参考答案已遮挡|闭卷复测|到期复测|待独立过|不要(?:给)?提示|只查原页|查找讲义中的相关原文'
  r'|(?:写|生成|制作|创建|导出|做)(?:一[个份张])?\s*(?:HTML|网页|文件|PPT)'
  r'|\b(?:text only|just (?:the answer|a hint))\b',
  caseSensitive: false,
);

final RegExp _kExplicitLearnConceptRe = RegExp(
  r'(?:'
  r'(?:我)?想(?:要)?学(?:习|一下|一学)?|带我学|帮我学|教(?:会)?我|从零(?:开始)?学|入门(?:一下)?|怎么学|如何学'
  r'|给我讲|帮我讲|讲讲|讲一下|讲一讲|讲解(?:一下)?|细讲|精讲|通俗(?:地)?讲|讲透|科普(?:一下)?'
  r'|怎么理解|如何理解|帮我理解|理解不了|没太?懂|看不懂|听不懂|不太明白|弄不懂|搞不懂'
  r'|什么是|是什么(?:意思)?|啥是|为什么(?:会|要|是)?|怎么回事|原理(?:是什么)?|本质(?:是什么)?|直觉(?:是什么)?|几何意义|物理意义'
  r'|有什么区别|区别(?:是什么|在哪)|对比一下|比较一下'
  r'|want to learn|learn about|teach me|explain(?:\s+to\s+me)?|walk me through|help me understand|intuition (?:of|for|behind)|how does .* work|what is (?:a |an |the )?|why does '
  r')',
  caseSensitive: false,
);

final RegExp _kDerivationRe = RegExp(
  r'(?:'
  r'推导(?:一下|过程)?|怎么推(?:导)?|如何推(?:导)?|证明(?:一下|过程)?|怎么证(?:明)?|如何证(?:明)?'
  r'|公式(?:怎么来的|推导)|展开(?:一下)?|求导(?:过程)?|积分(?:过程)?|泰勒展开|傅里叶(?:变换|级数)|拉普拉斯|拉格朗日|洛必达|高斯消元|特征值|特征向量'
  r'|derive|proof of|prove (?:that|why)|derivation'
  r')',
  caseSensitive: false,
);

final RegExp _kProblemSolveRe = RegExp(
  r'(?:'
  r'这道题|这题|下面这题|例题|拆解(?:一下)?|帮我解|怎么解|如何解|怎么做|怎么算|怎么求|解法|解题思路|解题步骤|算一下|求一下'
  r'|解一下|讲这题|讲题'
  r'|solve (?:this|the)|how to solve|step[- ]by[- ]step'
  r')',
  caseSensitive: false,
);

final RegExp _kReviewStudyRe = RegExp(
  r'(?:'
  r'复习(?:一下)?|考前(?:冲刺|复习|梳理)?|期末(?:复习|重点)?|期中(?:复习|重点)?|知识点(?:梳理|总结)|考点(?:梳理|总结)|串讲|梳理一下|总结一下.*(?:知识|章节|公式|定理|概念)'
  r'|exam review|study guide|review for'
  r')',
  caseSensitive: false,
);

final RegExp _kAcademicDomainRe = RegExp(
  r'(?:'
  r'微积分|高数|高等数学|导数|偏导|定积分|不定积分|二重积分|曲线积分|极限|级数|微分方程|线性代数|矩阵|行列式|秩|向量空间|概率论|贝叶斯|条件概率|正态分布|二项分布|泊松分布|方差|期望|统计学|假设检验'
  r'|力学|电磁学|热力学|光学|量子力学|电路|基尔霍夫|信号与系统|卷积|采样定理|自动控制|传递函数'
  r'|算法|数据结构|动态规划|贪心|图论|二叉树|红黑树|操作系统|进程|线程|死锁|计算机网络|tcp|http|编译原理|数据库|索引|事务|机器学习|深度学习|反向传播|梯度下降|注意力机制|transformer'
  r'|有机化学|无机化学|物理化学|分子生物|遗传学|细胞呼吸|微观经济|宏观经济|博弈论|会计|财务管理|民法|商法|刑法|宪法|行政法|要约|承诺|无因性'
  r'|calculus|derivative|integral|matrix|eigenvalue|bayes|fourier|laplace|algorithm|thermodynamics|electromagnetism|quantum'
  r')',
  caseSensitive: false,
);

final RegExp _kQuestionCueRe = RegExp(
  r'[?？]|怎么|如何|为何|为什么|是什么|求|算|解|画|图|举例|例子|区别|关系|条件|性质|定理|公式|法则|how |what |why ',
  caseSensitive: false,
);

final RegExp _kLeadingFillerRe = RegExp(
  r'^(?:'
  r'(?:请问|老师|你好|嗨|麻烦|能不能|可以|请)?\s*'
  r'(?:【(?:白板分步精讲|遮答案练题)】\s*(?:科目\s*[:：]\s*\S+\s*)?)?'
  r'(?:帮我|给我|替我|带我|陪我|我想(?:要)?|我要|想(?:要)?)?\s*'
  r'(?:学习|学一下|学一学|学|教会我|教我|讲解一下|讲解|讲一下|讲一讲|讲讲|细讲|精讲|解释一下|解释|科普一下|科普|介绍一下|介绍|推导一下|推导|证明一下|证明|拆解一下|拆解|梳理一下|梳理|复习一下|复习|解一下|做一下|算一下|看一下|看看|理解一下|理解)?\s*'
  r'(?:一下|关于|什么是|啥是|为什么|怎么理解|如何理解|怎么学|如何学|怎么算|怎么求|怎么解|这道题|这题)?\s*'
  r'|could you (?:please )?(?:explain|teach me|help me learn|walk me through)\s*'
  r'|please (?:explain|teach me|help me understand|solve)\s*'
  r'|i want to learn (?:about )?\s*'
  r'|teach me (?:about )?\s*'
  r'|explain (?:to me )?\s*'
  r'|what is (?:a |an |the )?\s*'
  r'|how does \s*'
  r')+',
  caseSensitive: false,
);

final RegExp _kTrailingFillerRe = RegExp(
  r'(?:怎么(?:用|算|求|解|理解|推|证|做|回事)|如何(?:理解|求解|计算|推导)|是什么(?:意思)?|的原理|的直觉|的概念|怎么来的|吗|呢|呀|啊|吧|[?？。！!，,；;:：\s])+$',
);

final _kExplicitEduBoardSkillRe = RegExp(r'(?<!\S)/edu-board(?=\s|$)');
final _kTopicWordRe = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// Detects whether [rawText] (and optional attached files/images or quoted
/// passage) expresses a learning/explanation/problem-solving intent suitable
/// for offering an automatic whiteboard popup.
EduLearningIntent detectEduLearningIntent(
  String rawText, {
  bool hasAttachments = false,
  List<String> attachmentNames = const [],
  String? quotedText,
}) {
  final sanitized = rawText
      .replaceAll(_kControlOrBidiRe, ' ')
      .replaceAll(_kAttachedFileLineRe, '')
      .trim();

  // Intake excerpts may themselves ask how to create a web page or contain
  // practice instructions. The selected mode describes what to do with them.
  if (sanitized.startsWith('【白板分步精讲】')) {
    return EduLearningIntent(
      kind: EduLearningKind.whiteboard,
      topic: _extractTopic(sanitized, fallbackAttachments: attachmentNames),
    );
  }

  // The material picker hands off the explicit board mode as a skill plus a file.
  // Other slash commands and uploads without a selected mode keep their own behavior.
  if (hasAttachments && rawText.trim() == '/edu-board') {
    return EduLearningIntent(kind: EduLearningKind.whiteboard, topic: _topicFromAttachmentNames(attachmentNames));
  }

  // Quoting an AI passage together with the explicit `/edu-board` skill asks for
  // a whiteboard walkthrough of that passage (still honoring explicit opt-outs).
  final quote = quotedText?.replaceAll(_kControlOrBidiRe, ' ').trim() ?? '';
  if (quote.isNotEmpty && _kExplicitEduBoardSkillRe.hasMatch(sanitized)) {
    if (_boardDeclined.hasMatch(sanitized) || _skipLesson.hasMatch(sanitized)) {
      return EduLearningIntent.none;
    }
    final rest = sanitized.replaceAll(_kExplicitEduBoardSkillRe, ' ').trim();
    final topicSource = _kTopicWordRe.hasMatch(rest) ? rest : quote;
    return EduLearningIntent(
      kind: EduLearningKind.whiteboard,
      topic: _extractTopic(topicSource, fallbackAttachments: attachmentNames),
    );
  }

  // Exclude slash commands, internal whiteboard voice/UI context messages, and
  // explicit view-and-leave quick-reference lookups.
  if (sanitized.startsWith('/')) return EduLearningIntent.none;
  if (sanitized.startsWith('[白板实时上下文]') ||
      sanitized.startsWith('[dsh-ui reply]') ||
      sanitized.startsWith('【原页速查】') ||
      sanitized.startsWith('【遮答案练题】') ||
      sanitized.startsWith('【白板手写截图') ||
      isEduBoardFollowUpMessage(sanitized) ||
      _boardDeclined.hasMatch(sanitized) ||
      _skipLesson.hasMatch(sanitized)) {
    return EduLearningIntent.none;
  }

  if (sanitized.isEmpty) {
    if (!hasAttachments) return EduLearningIntent.none;
    return EduLearningIntent(
      kind: EduLearningKind.uploadStudy,
      topic: _topicFromAttachmentNames(attachmentNames),
    );
  }

  if (!hasAttachments && _kPureAckOrShortAnswerRe.hasMatch(sanitized)) {
    return EduLearningIntent.none;
  }

  // Explicit non-study file utility commands shouldn't offer a whiteboard.
  if (hasAttachments && _kNonStudyUploadActionRe.hasMatch(sanitized)) {
    return EduLearningIntent.none;
  }

  // Extract the first meaningful line for topic display.
  final topic = _extractTopic(sanitized, fallbackAttachments: attachmentNames);

  if (_boardRequest.hasMatch(sanitized)) {
    return EduLearningIntent(kind: EduLearningKind.whiteboard, topic: topic);
  }
  if (_kDerivationRe.hasMatch(sanitized)) {
    return EduLearningIntent(kind: EduLearningKind.derivation, topic: topic);
  }
  if (_kProblemSolveRe.hasMatch(sanitized)) {
    return EduLearningIntent(kind: EduLearningKind.problem, topic: topic);
  }
  if (_kReviewStudyRe.hasMatch(sanitized)) {
    return EduLearningIntent(kind: EduLearningKind.review, topic: topic);
  }
  if (_kExplicitLearnConceptRe.hasMatch(sanitized)) {
    return EduLearningIntent(kind: EduLearningKind.concept, topic: topic);
  }
  if (_kAcademicDomainRe.hasMatch(sanitized) &&
      (_kQuestionCueRe.hasMatch(sanitized) || sanitized.length <= 28)) {
    return EduLearningIntent(kind: EduLearningKind.concept, topic: topic);
  }
  if (hasAttachments && !_kPureAckOrShortAnswerRe.hasMatch(sanitized)) {
    return EduLearningIntent(kind: EduLearningKind.uploadStudy, topic: topic);
  }

  return EduLearningIntent.none;
}

String _extractTopic(String source, {List<String> fallbackAttachments = const []}) {
  // Match the whole credential before Markdown cleanup or clipping breaks its format.
  final sanitized = maskSecrets(source, mark: '•');
  // Prefer structured subject/material markers if present.
  final materialMatch = RegExp(r'资料\s*[:：]\s*《([^》]+)》').firstMatch(sanitized);
  if (materialMatch != null) {
    final name = _clipTopic(_stripFileExtension(materialMatch.group(1)!.trim()));
    if (name.isNotEmpty) return name;
  }

  final firstLine = sanitized
      .split('\n')
      .map((l) => l.trim())
      .firstWhere((l) => l.isNotEmpty, orElse: () => sanitized);

  var cleaned = firstLine
      .replaceAll(r'$$', '')
      .replaceAll(r'$', '')
      .replaceAll(RegExp(r'[`*_#]+'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  cleaned = cleaned.replaceFirst(_kLeadingFillerRe, '').trim();
  cleaned = cleaned.replaceFirst(_kTrailingFillerRe, '').trim();

  // If stripping left it empty or too tiny, fall back to a cleaned prefix of firstLine.
  if (cleaned.length < 2) {
    cleaned = firstLine
        .replaceAll(RegExp(r'^[请问老师你好，,、\s]+'), '')
        .replaceAll(RegExp(r'[?？。！!\s]+$'), '')
        .trim();
  }
  if (cleaned.isEmpty) {
    return _topicFromAttachmentNames(fallbackAttachments);
  }
  return _clipTopic(cleaned);
}

String _topicFromAttachmentNames(List<String> names) {
  for (final raw in names) {
    final trimmed = maskSecrets(raw, mark: '•').trim();
    if (trimmed.isEmpty) continue;
    final base = trimmed.split(RegExp(r'[/\\]')).last;
    final stem = _stripFileExtension(base).trim();
    if (stem.isNotEmpty) return _clipTopic(stem);
  }
  return '这份学习资料';
}

String _stripFileExtension(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot >= name.length - 1) return name;
  final ext = name.substring(dot + 1);
  if (ext.length > 6) return name;
  return name.substring(0, dot);
}

String _clipTopic(String value, {int maxChars = 18}) {
  final trimmed = value.trim();
  if (trimmed.length <= maxChars) return trimmed;
  return '${trimmed.substring(0, maxChars).trimRight()}…';
}
