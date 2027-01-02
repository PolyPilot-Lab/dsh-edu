// Launch coordination helpers between DSH-EDU onboarding flows
// (RootGate / OnboardingFlow / DesktopFirstRun) and ChatScreen / EduStudyDesk.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../edu/edu_onboarding_profile.dart';
import '../../state/edu_host_scope.dart';
import '../../state/edu_onboarding_state.dart';
import '../../state/sessions_state.dart';

/// Returns `true` only when the student actually completed (and did not skip)
/// onboarding and still has unfinished day-one checklist items.
///
/// Existing users upgrading without a persisted onboarding record
/// (`hasPersistedProfile == false`) and users who tapped Skip are never nagged.
bool eduShouldShowDeskFirstDayChecklist(EduOnboardingState state) =>
    state.loaded &&
    state.hasPersistedProfile &&
    state.profile.completed &&
    !state.profile.skipped &&
    state.profile.shouldShowFirstDayChecklist;

/// Whether real study actions in `ChatScreen` should advance onboarding
/// day-one milestones for [state].
bool eduShouldTrackOnboardingMilestones(EduOnboardingState state) =>
    state.loaded &&
    state.hasPersistedProfile &&
    state.profile.completed &&
    !state.profile.skipped &&
    !state.profile.isChecklistAllDone;

/// Whether [EduStudyDesk] should keep an independent replay-setup entry
/// available for users who completed onboarding (including after the day-one
/// checklist finishes 3/3 or is dismissed), while leaving legacy upgraded users
/// without a persisted onboarding profile undisturbed.
bool eduShouldShowDeskReplayOnboarding(EduOnboardingState state) =>
    state.loaded &&
    state.hasPersistedProfile &&
    state.profile.completed &&
    !state.profile.skipped;

final RegExp _kStudyControlRe = RegExp(r'[\u0000-\u001F\u007F\u202A-\u202E\u2066-\u2069]');
final RegExp _kStudyAttachedLineRe = RegExp(r'^Attached file:\s*.*$', multiLine: true);
final RegExp _kStudyUtilityUploadRe = RegExp(
  r'(?:压缩(?:一下)?|转格式|转换格式|改名|重命名|裁剪|去水印|合并\s*pdf|拆分\s*pdf|\bcompress\b|\bconvert format\b|\brename\b)',
  caseSensitive: false,
);
final RegExp _kStudyChitchatRe = RegExp(
  r'^(?:'
  r'好(?:的|呀|啦|吧|哦|噢)?|行(?:吧)?|可以|收到|明白(?:了)?|懂了|知道了|了解|没问题|谢谢(?:你|老师)?|多谢|感谢|嗯(?:嗯)?|哦(?:哦)?|继续|下一步|下一题|下一个|跳过|算了|不用了|再见|拜拜|你好|嗨|哈喽|在吗|吃了吗'
  r'|你的名字是什么|你叫什么(?:名字)?|你是谁|你是哪(?:个|家)模型|今天天气怎么样'
  r'|(?:请\s*)?(?:帮我\s*)?讲一?个笑话(?:吧|吗)?'
  r'|ok(?:ay)?|yes|yep|yeah|no|nope|thanks?|thank you|thx|got it|understood|clear|next|continue|skip|bye|hi|hello'
  r"|what(?:'s| is) your name|who are you|how are you|tell me a joke"
  r'|[A-Ha-h]'
  r'|[+-]?\d+(?:\.\d+)?(?:/\d+)?%?'
  r'|[a-zA-Z]\s*=\s*[+-]?\d+(?:\.\d+)?(?:/\d+)?'
  r')[\s!！。.,，~～?？]*$',
  caseSensitive: false,
);
final RegExp _kStudyDomainRe = RegExp(
  r'(?:'
  r'微积分|高数|高等数学|导数|求导|偏导|定积分|不定积分|二重积分|曲线积分|极限|级数|微分方程|线性代数|线代|矩阵|行列式|秩|向量空间|概率论|概率|贝叶斯|正态分布|方差|期望|统计学|假设检验'
  r'|力学|电磁学|热力学|光学|量子力学|电路|基尔霍夫|信号与系统|卷积|自动控制|传递函数'
  r'|算法|数据结构|动态规划|贪心|图论|二叉树|红黑树|操作系统|进程|线程|死锁|计算机网络|编译原理|数据库|机器学习|深度学习|反向传播|梯度下降'
  r'|有机化学|无机化学|物理化学|分子生物|遗传学|微观经济|宏观经济|博弈论|会计|财务管理|民法|商法|刑法|宪法|行政法'
  r'|calculus|derivative|integral|matrix|eigenvalue|bayes|fourier|laplace|algorithm|thermodynamics|electromagnetism|quantum|equation|theorem|polynomial|function'
  r')',
  caseSensitive: false,
);
final RegExp _kStudyProblemOrActionRe = RegExp(
  r'(?:'
  r'这道题|这题|下面这题|例题|真题|习题|试卷|作业|讲义|原页|课本|考点|知识点|易错点'
  r'|推导|证明|求导|求解|解方程|因式分解|展开|化简|计算|复测|冲刺|复习'
  r'|只(?:给|要)(?:我)?(?:一|1)?步提示|只提示下一步|不要直接给(?:完整)?答案|暂不显示完整解答|闭卷|待独立过|换结构新题'
  r'|帮我(?:讲|解|拆|推|证|算|复习|梳理)|怎么(?:解|推|证|求|算|理解)|如何(?:解|推|证|求|算|理解)|原理是什么|几何意义|物理意义|有什么区别|区别(?:是什么|在哪)'
  r'|solve (?:this|the)|how to solve|step[- ]by[- ]step|derive |prove (?:that|why)|exam review|just a hint|give me a hint'
  r')',
  caseSensitive: false,
);
final RegExp _kStudyMathExprRe = RegExp(
  r'(?:[a-zA-Z]\s*\(\s*[a-zA-Z]\s*\)|\bd[a-zA-Z]\s*/\s*d[a-zA-Z]\b|[a-zA-Z]\s*\^\s*\d|\\(?:frac|int|sum|sqrt|lim)\b|[∫∑√∂∇≤≥≠∞])',
);

/// Determines whether a sent user message in EDU chat counts as a real study
/// question or material submission for [EduFirstDayMilestone.importOrAskQuestion].
///
/// Intentionally decoupled from `detectEduLearningIntent` (which suppresses
/// automatic whiteboard popups for hint-only / closed-book / text-only prompts):
/// - Hint-only study prompts (e.g. Study Desk "只给一步提示" + derivative problem)
///   DO count as real study questions even though they skip auto-whiteboard popups.
/// - Ordinary identity/chitchat questions (e.g. "你的名字是什么？", "你好") do NOT.
bool eduCountsAsStudySubmission(
  String rawText, {
  bool hasAttachments = false,
  Iterable<String> handedSkillNames = const [],
}) {
  if (handedSkillNames.any((name) => name.startsWith('dsh-edu') || name.startsWith('edu-'))) {
    return true;
  }
  final sanitized = rawText
      .replaceAll(_kStudyControlRe, ' ')
      .replaceAll(_kStudyAttachedLineRe, '')
      .trim();

  if (sanitized.startsWith('[白板实时上下文]') || sanitized.startsWith('[dsh-ui reply]')) {
    return false;
  }
  if (hasAttachments) {
    return !_kStudyUtilityUploadRe.hasMatch(sanitized);
  }
  if (sanitized.isEmpty || sanitized.startsWith('/')) {
    return false;
  }
  if (_kStudyChitchatRe.hasMatch(sanitized)) {
    return false;
  }
  if (sanitized.startsWith('【白板分步精讲】') ||
      sanitized.startsWith('【遮答案练题】') ||
      sanitized.startsWith('【原页速查】') ||
      sanitized.startsWith('【白板手写截图')) {
    return true;
  }
  return _kStudyDomainRe.hasMatch(sanitized) ||
      _kStudyProblemOrActionRe.hasMatch(sanitized) ||
      _kStudyMathExprRe.hasMatch(sanitized);
}

/// Appends the student's chosen [EduTutorStyle] directive to a Study Desk prompt
/// ONLY when onboarding is hydrated, completed, and not skipped (so remote users
/// who merely tried the Welcome sandbox are never opted into tutor injection).
///
/// When [closedBook] is `true`, closed-book no-hint guardrails strictly take
/// priority over step-by-step hint phrasing (such as Socratic hints).
String eduDeskPromptWithTutorStyle(
  String basePrompt,
  EduOnboardingState onboardingState, {
  bool closedBook = false,
}) {
  if (!onboardingState.loaded ||
      !onboardingState.hasPersistedProfile ||
      !onboardingState.profile.completed ||
      onboardingState.profile.skipped) {
    return basePrompt;
  }
  if (closedBook) {
    final closedBookDirective =
        '闭卷禁提示优先：严格禁止先给任何提示或泄底；须待学生独立作答提交后，再按「${onboardingState.profile.tutorStyle.labelZh}」风格点评复盘。';
    if (basePrompt.contains(closedBookDirective)) return basePrompt;
    return '$basePrompt\n\n$closedBookDirective';
  }
  final directive = onboardingState.profile.tutorStyle.directiveZh;
  if (basePrompt.contains(directive)) return basePrompt;
  return '$basePrompt\n\n$directive';
}

/// Holds a one-shot starter lesson requested from [EduOnboardingWizard] so
/// [ChatScreen] opens that interactive whiteboard as soon as the desk mounts.
class EduPendingStarterLessonController extends Notifier<EduOnboardingStarterLesson?> {
  int? _selectionRevision;

  @override
  EduOnboardingStarterLesson? build() {
    // A queued board belongs to the host and conversation that requested it.
    ref.watch(eduHostScopeProvider);
    ref.watch(currentSessionProvider);
    return null;
  }

  void queue(EduOnboardingStarterLesson lesson) {
    _selectionRevision = ref.read(currentSessionProvider.notifier).selectionRevision;
    state = lesson;
  }

  EduOnboardingStarterLesson? take() {
    final current = state;
    if (current == null) return null;
    // Explicitly selecting another new chat can leave both session IDs null.
    final sameSelection = _selectionRevision == ref.read(currentSessionProvider.notifier).selectionRevision;
    state = null;
    return sameSelection ? current : null;
  }
}

final eduPendingStarterLessonProvider =
    NotifierProvider<EduPendingStarterLessonController, EduOnboardingStarterLesson?>(
      EduPendingStarterLessonController.new,
    );
