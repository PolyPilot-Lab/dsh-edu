// Pure-Dart onboarding profile, study-stage presets, curated interactive
// starter lessons, and first-day milestone model for DSH-EDU.
// Kept outside lib/ui/ to satisfy test/arch/import_direction_test.dart.

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'edu_bookshelf_model.dart';

/// Current schema version for persisted [EduOnboardingProfile] payloads.
const int eduOnboardingSchemaVersion = 1;

/// Maximum subjects a student can pin during first-run setup.
const int eduOnboardingMaxSubjects = 8;

/// Curated student learning stages with default subject recommendations.
enum EduStudyStage {
  postgrad(
    labelZh: '考研冲刺',
    labelEn: 'Graduate Entrance',
    taglineZh: '高数线代概统 + 错题闭卷防自欺',
    taglineEn: 'Calculus, linear algebra & closed-book retests',
    defaultSubjects: ['高等数学', '线性代数', '概率统计', '英语'],
    recommendedExamDays: 120,
    recommendedExamLabelZh: '考研初试',
    recommendedExamLabelEn: 'Entrance Exam',
  ),
  universityStem(
    labelZh: '大学理工',
    labelEn: 'University STEM',
    taglineZh: '微积分 / 物理 / 编程互动实验与推导',
    taglineEn: 'Interactive labs, derivations & lecture review',
    defaultSubjects: ['高等数学', '大学物理', '数据结构与算法', '线性代数'],
    recommendedExamDays: 45,
    recommendedExamLabelZh: '期末考试',
    recommendedExamLabelEn: 'Final Exam',
  ),
  highSchool(
    labelZh: '高中备考',
    labelEn: 'High School',
    taglineZh: '原卷遮答案、逐行查漏根、稳步提分',
    taglineEn: 'Masked exam papers & step-by-step error checks',
    defaultSubjects: ['数学', '物理', '化学', '英语'],
    recommendedExamDays: 60,
    recommendedExamLabelZh: '阶段大考',
    recommendedExamLabelEn: 'Mock Exam',
  ),
  competition(
    labelZh: '竞赛自修',
    labelEn: 'Competition & Self-Study',
    taglineZh: '证明结构图 + 严师追问边界条件',
    taglineEn: 'Proof graphs & rigorous boundary challenges',
    defaultSubjects: ['高等数学', '数据结构与算法', '离散数学', '物理'],
    recommendedExamDays: 90,
    recommendedExamLabelZh: '竞赛初赛',
    recommendedExamLabelEn: 'Contest',
  ),
  careerSwitch(
    labelZh: '跨考转码',
    labelEn: 'Career & CS Switch',
    taglineZh: '从零搭骨架、费曼复述确保真掌握',
    taglineEn: 'Build foundations from scratch with Feynman checks',
    defaultSubjects: ['数据结构与算法', '计算机组成', '操作系统', '概率统计'],
    recommendedExamDays: 90,
    recommendedExamLabelZh: '目标考核',
    recommendedExamLabelEn: 'Target Milestone',
  );

  const EduStudyStage({
    required this.labelZh,
    required this.labelEn,
    required this.taglineZh,
    required this.taglineEn,
    required this.defaultSubjects,
    required this.recommendedExamDays,
    required this.recommendedExamLabelZh,
    required this.recommendedExamLabelEn,
  });

  final String labelZh;
  final String labelEn;
  final String taglineZh;
  final String taglineEn;
  final List<String> defaultSubjects;
  final int recommendedExamDays;
  final String recommendedExamLabelZh;
  final String recommendedExamLabelEn;

  String label({required bool english}) => english ? labelEn : labelZh;
  String tagline({required bool english}) => english ? taglineEn : taglineZh;
  String recommendedExamLabel({required bool english}) => english ? recommendedExamLabelEn : recommendedExamLabelZh;

  static EduStudyStage parse(Object? raw) => switch (raw) {
    'postgrad' => EduStudyStage.postgrad,
    'universityStem' || 'university_stem' => EduStudyStage.universityStem,
    'highSchool' || 'high_school' => EduStudyStage.highSchool,
    'competition' => EduStudyStage.competition,
    'careerSwitch' || 'career_switch' => EduStudyStage.careerSwitch,
    _ => EduStudyStage.universityStem,
  };
}

/// Pedagogical rigor chosen during onboarding.
enum EduTutorStyle {
  socratic(
    labelZh: '苏格拉底引导',
    labelEn: 'Socratic Guide',
    badgeZh: '推荐',
    badgeEn: 'Recommended',
    subtitleZh: '先给一步方向提示，不直接泄底；你写一步我评一步',
    subtitleEn: 'One gentle hint at a time — never spoils the full answer',
    directiveZh: '采用苏格拉底引导：先只给下一步切入提示，不直接抛出完整解答，引导学生自己写出关键推导。',
  ),
  strictClosedBook(
    labelZh: '严师闭卷把关',
    labelEn: 'Strict Closed-Book',
    badgeZh: '防自欺',
    badgeEn: 'No Shortcuts',
    subtitleZh: '必须无提示独立做出变式题，并能用自己的话讲清边界才算过关',
    subtitleEn: 'Requires an unassisted variant pass and Feynman teach-back',
    directiveZh: '采用严师闭卷模式：严格追问定义域与前提条件，讲解完后必须给一道变式题无提示独立过关。',
  ),
  examSprint(
    labelZh: '考前高效直推',
    labelEn: 'Exam Sprint',
    badgeZh: '提分向',
    badgeEn: 'Exam-Focused',
    subtitleZh: '紧扣高频考点、得分步骤与易错陷阱，节奏紧凑不绕弯',
    subtitleEn: 'Tight focus on high-yield scoring steps and common exam traps',
    directiveZh: '采用考前高效直推模式：优先点出得分关键步与高频易错陷阱，节奏紧凑并保留最后一步由学生闭卷收口。',
  );

  const EduTutorStyle({
    required this.labelZh,
    required this.labelEn,
    required this.badgeZh,
    required this.badgeEn,
    required this.subtitleZh,
    required this.subtitleEn,
    required this.directiveZh,
  });

  final String labelZh;
  final String labelEn;
  final String badgeZh;
  final String badgeEn;
  final String subtitleZh;
  final String subtitleEn;
  final String directiveZh;

  String label({required bool english}) => english ? labelEn : labelZh;
  String badge({required bool english}) => english ? badgeEn : badgeZh;
  String subtitle({required bool english}) => english ? subtitleEn : subtitleZh;

  static EduTutorStyle parse(Object? raw) => switch (raw) {
    'strictClosedBook' || 'strict_closed_book' => EduTutorStyle.strictClosedBook,
    'examSprint' || 'exam_sprint' => EduTutorStyle.examSprint,
    _ => EduTutorStyle.socratic,
  };
}

/// Wire-compatible mirror of paper surface styles (kept pure-Dart outside lib/ui/).
enum EduPaperPreference {
  plain('纯纸', 'Plain Paper', 'plain'),
  dotGrid('点阵', 'Dot Grid', 'dot_grid'),
  graphGrid('方格', 'Graph Grid', 'graph_grid'),
  cornell('康奈尔', 'Cornell Notes', 'cornell'),
  chalkboard('黑板', 'Slate Chalk', 'chalkboard');

  const EduPaperPreference(this.labelZh, this.labelEn, this.wireName);

  final String labelZh;
  final String labelEn;
  final String wireName;

  String label({required bool english}) => english ? labelEn : labelZh;

  static EduPaperPreference parse(Object? raw) => switch (raw) {
    'plain' || 'whiteboard' => EduPaperPreference.plain,
    'dot_grid' || 'dotGrid' || 'dot' => EduPaperPreference.dotGrid,
    'graph_grid' || 'graphGrid' || 'graph' || 'gridPaper' => EduPaperPreference.graphGrid,
    'cornell' || 'cornellNotes' => EduPaperPreference.cornell,
    'chalkboard' || 'slateChalk' || 'slate_chalk' => EduPaperPreference.chalkboard,
    _ => EduPaperPreference.dotGrid,
  };
}

/// Preferred live handwriting reveal pace on the interactive whiteboard.
enum EduWritingPace {
  slow('偏慢', 'Calm', '7 字/秒 · 边听边消化', '7 chars/s · unhurried'),
  medium('适中', 'Balanced', '12 字/秒 · 约等于阅读速度', '12 chars/s · reading pace'),
  fast('较快', 'Brisk', '18 字/秒 · 复习速览', '18 chars/s · quick review'),
  instant('最快', 'Model Speed', '跟随上游大模型输出速度', 'Matches upstream LLM stream');

  const EduWritingPace(this.labelZh, this.labelEn, this.detailZh, this.detailEn);

  final String labelZh;
  final String labelEn;
  final String detailZh;
  final String detailEn;

  String label({required bool english}) => english ? labelEn : labelZh;
  String detail({required bool english}) => english ? detailEn : detailZh;

  static EduWritingPace parse(Object? raw) => switch (raw) {
    'slow' => EduWritingPace.slow,
    'fast' => EduWritingPace.fast,
    'instant' => EduWritingPace.instant,
    _ => EduWritingPace.medium,
  };
}

/// Lightweight progressive milestones shown on the study desk on day one.
enum EduFirstDayMilestone {
  tryInteractiveBoard(
    titleZh: '试一次活体公式或互动白板',
    titleEn: 'Try a live equation or interactive board',
    hintZh: '拖动参数看曲线实时响应，或圈出任意一步追问',
    hintEn: 'Scrub a live parameter or circle any step to ask',
  ),
  importOrAskQuestion(
    titleZh: '导入讲义或发一道卡住的题',
    titleEn: 'Import notes or ask a tough problem',
    hintZh: '自动遮挡参考答案，留出先自己思考的空间',
    hintEn: 'Reference answers stay masked so you think first',
  ),
  passFirstClosedBook(
    titleZh: '独立通过首道闭卷复测题',
    titleEn: 'Pass your first closed-book retest',
    hintZh: '无提示换题做对，点亮第一枚真懂掌握徽章',
    hintEn: 'Solve a fresh variant unassisted to earn mastery',
  );

  const EduFirstDayMilestone({
    required this.titleZh,
    required this.titleEn,
    required this.hintZh,
    required this.hintEn,
  });

  final String titleZh;
  final String titleEn;
  final String hintZh;
  final String hintEn;

  String title({required bool english}) => english ? titleEn : titleZh;
  String hint({required bool english}) => english ? hintEn : hintZh;

  static EduFirstDayMilestone? tryParse(Object? raw) => switch (raw) {
    'tryInteractiveBoard' => EduFirstDayMilestone.tryInteractiveBoard,
    'importOrAskQuestion' => EduFirstDayMilestone.importOrAskQuestion,
    'passFirstClosedBook' => EduFirstDayMilestone.passFirstClosedBook,
    _ => null,
  };
}

/// Curated subject chip pool surfaced in step 1 of the studio forging wizard.
const List<String> eduOnboardingSubjectCatalog = [
  '高等数学',
  '线性代数',
  '概率统计',
  '大学物理',
  '数据结构与算法',
  '离散数学',
  '计算机组成',
  '操作系统',
  '数学',
  '物理',
  '化学',
  '英语',
];

/// Ready-to-launch interactive starter lesson matched to the student's #1 subject.
final class EduOnboardingStarterLesson {
  const EduOnboardingStarterLesson({
    required this.id,
    required this.subject,
    required this.title,
    required this.tagline,
    required this.sampleFormula,
    required this.promptToTutor,
    required this.boardJson,
  });

  final String id;
  final String subject;
  final String title;
  final String tagline;
  final String sampleFormula;
  final String promptToTutor;

  /// Valid `dsh-board` JSON ready for immediate offline opening with zero latency.
  final String boardJson;
}

/// Returns a curated, immediately interactive starter board for [subject] and [style].
EduOnboardingStarterLesson eduStarterLessonFor({
  required String subject,
  EduTutorStyle style = EduTutorStyle.socratic,
}) {
  final normalized = normalizeEduSubjectDisplayName(subject);
  final lower = normalized.toLowerCase();

  // A template shares its quiz across subjects. Its ink and archive belong
  // to one subject only. Keep existing IDs for the original default lessons.
  String boardId(String template, String primary) {
    if (lower.isEmpty || lower == primary) return template;
    return '$template-${sha256.convert(utf8.encode(lower)).toString().substring(0, 20)}';
  }

  final directive = style.directiveZh;
  final boardTutorWhy = '当前导师策略：$directive（闭卷自检环节严格禁提示优先，须先独立作答。）';

  if (lower.contains('高数') || lower.contains('微积分') || lower.contains('数学') || lower.contains('math')) {
    final effectiveSubject = normalized.isEmpty ? '高等数学' : normalized;
    return EduOnboardingStarterLesson(
      id: 'starter-calculus-tangent',
      subject: effectiveSubject,
      title: '首节互动课：导数切线与极值直觉',
      tagline: '拖动切点观察斜率由正变零再变负，并用 1 道变式题闭卷验证',
      sampleFormula: r"f(x) = x^2 - 2x - 3,\quad f'(x) = 2x - 2",
      promptToTutor: '我想用互动白板开始我的第一节「$effectiveSubject」课：带我从导数几何意义与切线斜率切入，然后出一道闭卷变式题检查我是否真懂。$directive',
      boardJson: jsonEncode({
        'id': boardId('starter-calculus-tangent', '高等数学'),
        'title': '首节互动课：导数切线与极值直觉',
        'subject': effectiveSubject,
        'ledgerKey': '高等数学::导数切线与极值直觉',
        'reveal': 'step',
        'columns': [
          {
            'id': 'intuition',
            'title': '1. 几何直觉',
            'steps': [
              {
                'id': 's1',
                'kind': 'concept',
                'title': '把切线斜率看成瞬时变化率',
                'body': '拖动下方实验中的切点 x₀：当切线从下坡变水平再变上坡时，导数 f\'(x₀) 正好跨过 0。',
                'why': boardTutorWhy,
                'formula': r"f(x) = x^2 - 2x - 3,\quad f'(x_0) = 2x_0 - 2",
                'lab': {
                  'type': 'expr_calculus',
                  'mode': 'tangent',
                  'label': '动手拖切点找斜率为 0 的驻点',
                  'fn': 'x^2 - 2*x - 3',
                  'at': 2.0,
                  'xMin': -2.5,
                  'xMax': 4.5,
                  'goalPrompt': '把切点拖到斜率为 0 的驻点',
                  'goalTargetX': 1.0,
                  'goalTolerance': 0.15,
                },
              },
              {
                'id': 's2',
                'kind': 'warning',
                'title': '高频易错边界：f\'(x₀)=0 不一定是极值',
                'body': '例如 f(x)=x³ 在 x=0 处导数为 0，但左右导数同正，是拐点而非极值点。',
                'formula': r"f'(x_0)=0 \;\not\!\!\implies x_0\text{ 必为极值点}",
              },
            ],
          },
          {
            'id': 'retest',
            'title': '2. 闭卷验证',
            'steps': [
              {
                'id': 's3',
                'kind': 'check',
                'title': '无提示求极值点',
                'body': '试着独立找出 g(x) = x² - 4x + 5 的驻点 x₀。',
                'closedBook': {
                  'stem': '求 g(x) = x^2 - 4x + 5 导数为 0 的点 x =',
                  'kind': 'calculation',
                  'expectedAnswer': '2',
                  'hint': '先求一阶导数 g\'(x) = 2x - 4，再令它等于 0。',
                  'variantKey': '高等数学::导数切线与极值直觉::v1',
                },
              },
            ],
          },
        ],
      }),
    );
  }

  if (lower.contains('线代') || lower.contains('线性代数') || lower.contains('矩阵')) {
    return EduOnboardingStarterLesson(
      id: 'starter-linalg-vectors',
      subject: normalized,
      title: '首节互动课：线性变换与行列式面积缩放',
      tagline: '拖动「矩阵变换」滑杆，观察单位正方形怎样变成面积为 3 的平行四边形',
      sampleFormula: r'\det(A) = ad - bc',
      promptToTutor: '我想用互动白板开始我的第一节「$normalized」课：从 2×2 矩阵对基向量的几何变换讲起，再出闭卷小检。$directive',
      boardJson: jsonEncode({
        'id': boardId('starter-linalg-vectors', '线性代数'),
        'title': '首节互动课：线性变换与行列式面积缩放',
        'subject': normalized,
        'ledgerKey': '线性代数::线性变换与行列式面积缩放',
        'reveal': 'step',
        'columns': [
          {
            'id': 'transform',
            'title': '1. 空间变换',
            'steps': [
              {
                'id': 's1',
                'kind': 'concept',
                'title': '矩阵的列就是变换后的基向量',
                'body': '先把「矩阵变换」滑杆拉到 0%，此时是单位矩阵，正方形面积为 1。再拉到 100%，观察面积如何增至 3，恰好等于行列式的绝对值。',
                'why': boardTutorWhy,
                'formula': r'A = \begin{pmatrix} 2 & 1 \\ 0 & 1.5 \end{pmatrix},\quad \det(A) = 3',
                'lab': {
                  'type': 'vector_plane',
                  'label': '拖动滑杆，观察面积 |det| 的变化',
                  'matrix': [2.0, 1.0, 0.0, 1.5],
                  'showUnitSquare': true,
                  'vectors': [
                    {'name': 'v1', 'label': 'v₁', 'x': 2.0, 'y': 0.0},
                    {'name': 'v2', 'label': 'v₂', 'x': 1.0, 'y': 1.5},
                  ],
                },
              },
            ],
          },
          {
            'id': 'retest',
            'title': '2. 闭卷验证',
            'steps': [
              {
                'id': 's2',
                'kind': 'check',
                'title': '独立计算 2×2 行列式',
                'body': '计算矩阵 [[3, 1], [2, 4]] 的行列式值。',
                'closedBook': {
                  'stem': 'det([[3, 1], [2, 4]]) =',
                  'kind': 'calculation',
                  'expectedAnswer': '10',
                  'hint': '主对角线乘积减去副对角线乘积：3×4 - 1×2。',
                  'variantKey': '线性代数::线性变换与行列式面积缩放::v1',
                },
              },
            ],
          },
        ],
      }),
    );
  }

  if (lower.contains('算法') || lower.contains('数据结构') || lower.contains('编程') || lower.contains('组成') || lower.contains('系统')) {
    return EduOnboardingStarterLesson(
      id: 'starter-algo-invariant',
      subject: normalized,
      title: '首节互动课：循环不变量消灭二分死循环',
      tagline: '用左右闭区间不变量一次写对二分边界，不再靠猜 mid±1',
      sampleFormula: r'lo \le target \le hi,\quad mid = lo + \lfloor (hi - lo)/2 \rfloor',
      promptToTutor: '我想用互动白板开始我的第一节「$normalized」课：用循环不变量拆解二分查找的边界坑，并闭卷手写关键条件。$directive',
      boardJson: jsonEncode({
        'id': boardId('starter-algo-invariant', '算法'),
        'title': '首节互动课：循环不变量消灭二分死循环',
        'subject': normalized,
        'ledgerKey': '线性代数::二分查找循环不变量',
        'reveal': 'step',
        'columns': [
          {
            'id': 'invariant',
            'title': '1. 区间不变量',
            'steps': [
              {
                'id': 's1',
                'kind': 'concept',
                'title': '先定区间开闭，再写 while 条件',
                'body': '若定义搜索空间为闭区间 [lo, hi]，则 lo == hi 时区间仍有 1 个元素，循环条件必为 lo <= hi。',
                'why': boardTutorWhy,
                'formula': r'a[mid] < target \implies lo = mid + 1',
              },
              {
                'id': 's2',
                'kind': 'warning',
                'title': '死循环根因：区间未严格缩小',
                'body': '若在闭区间写成 lo = mid，当 hi = lo + 1 且 mid = lo 时区间不再收缩。',
              },
            ],
          },
          {
            'id': 'retest',
            'title': '2. 闭卷验证',
            'steps': [
              {
                'id': 's3',
                'kind': 'check',
                'title': '最大比较次数估算',
                'body': '对 1024 个有序元素做标准二分查找，最坏只需几次区间对半？',
                'closedBook': {
                  'stem': 'log2(1024) =',
                  'kind': 'calculation',
                  'expectedAnswer': '10',
                  'hint': '2 的几次方等于 1024？',
                  'variantKey': '线性代数::二分查找循环不变量::v1',
                },
              },
            ],
          },
        ],
      }),
    );
  }

  final fallbackSubject = normalized.isEmpty ? '综合自习' : normalized;
  return EduOnboardingStarterLesson(
    id: 'starter-general-active-recall',
    subject: fallbackSubject,
    title: '首节互动课：$fallbackSubject 拆题与防自欺闭环',
    tagline: '三步建立「直觉拆解 → 边界预警 → 独立复测」的私人学习节拍',
    sampleFormula: r'\text{理解} = \text{直觉骨架} + \text{边界条件} + \text{无提示复现}',
    promptToTutor: '我想开启我的第一节「$fallbackSubject」互动白板课：先帮我梳理最核心的 1 个高频概念，列出常见易错边界，再出一道小检题验证我真懂。$directive',
    boardJson: jsonEncode({
      'id': boardId('starter-general-active-recall', '综合自习'),
      'title': '首节互动课：$fallbackSubject 拆题与防自欺闭环',
      'subject': fallbackSubject,
      'ledgerKey': '综合自习::拆题与防自欺闭环',
      'reveal': 'step',
      'columns': [
        {
          'id': 'method',
          'title': '1. 拆题节拍',
          'steps': [
            {
              'id': 's1',
              'kind': 'concept',
              'title': '先遮答案，写出你的第一步思路',
              'body': '看懂老师写的过程最容易产生「我会了」的错觉；卡住时只向老师要下一步提示。',
              'why': boardTutorWhy,
              'formula': r'\text{卡壳} \to \text{一步提示} \to \text{自己推导}',
            },
            {
              'id': 's2',
              'kind': 'warning',
              'title': '每次复盘必查 2 个问题',
              'body': '1）这一步依赖什么隐藏前提或边界？2）换个数字或条件我还能独立写出来吗？',
            },
          ],
        },
        {
          'id': 'check',
          'title': '2. 闭卷自检与开工',
          'steps': [
            {
              'id': 's3',
              'kind': 'check',
              'title': '自检：哪种情况算真正独立掌握？',
              'body': '在不看提示与答案的前提下，选出唯一可记为「独立过关」的条件。',
              'closedBook': {
                'stem': '在防自欺学习规则下，以下哪种做法才记为「独立过关」？',
                'kind': 'choice',
                'options': [
                  '先看完整解答，再照着抄一遍',
                  '要了一步提示后把原题补完',
                  '无提示不看答案，独立做对一道换结构的同考点新题',
                ],
                'correctOptionIndex': 2,
                'hint': '受助或看过原题答案后，需要用同考点的换结构变式题重新无提示独立验证。',
                'variantKey': '综合自习::拆题与防自欺闭环::v1',
              },
            },
            {
              'id': 's4',
              'kind': 'note',
              'title': '把你的第一道题或讲义拖进书桌',
              'body': '现在可以直接发题、拍试卷或圈出任意一步向我追问。',
            },
          ],
        },
      ],
    }),
  );
}

/// Computes a clean `YYYY-MM-DD` date string [daysAhead] days from [now].
String eduSuggestedExamDateIso(DateTime now, int daysAhead) {
  final target = DateTime(now.year, now.month, now.day).add(Duration(days: daysAhead < 0 ? 0 : daysAhead));
  final y = target.year.toString().padLeft(4, '0');
  final m = target.month.toString().padLeft(2, '0');
  final d = target.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

/// Normalizes, deduplicates, and caps a list of subject names.
List<String> sanitizeEduOnboardingSubjects(Iterable<String> raw) {
  final seen = <String>{};
  final result = <String>[];
  for (final item in raw) {
    final display = normalizeEduSubjectDisplayName(item);
    if (display.isEmpty) continue;
    final key = normalizeEduSubjectName(display);
    if (!seen.add(key)) continue;
    result.add(display);
    if (result.length >= eduOnboardingMaxSubjects) break;
  }
  return List.unmodifiable(result);
}

final _isoDateRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

String? _sanitizeIsoDate(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  final match = _isoDateRe.firstMatch(trimmed);
  if (match == null) return null;
  final y = int.parse(match.group(1)!);
  final m = int.parse(match.group(2)!);
  final d = int.parse(match.group(3)!);
  final dt = DateTime.utc(y, m, d);
  if (dt.year != y || dt.month != m || dt.day != d) return null;
  return trimmed;
}

/// Persisted student onboarding & studio-calibration profile.
final class EduOnboardingProfile {
  const EduOnboardingProfile({
    this.completed = false,
    this.skipped = false,
    this.stage = EduStudyStage.universityStem,
    this.subjects = const ['高等数学', '大学物理', '数据结构与算法'],
    this.examLabel,
    this.examDateIso,
    this.tutorStyle = EduTutorStyle.socratic,
    this.paperStyle = EduPaperPreference.dotGrid,
    this.writingPace = EduWritingPace.medium,
    this.voiceLecturingEnabled = true,
    this.ambientAudioEnabled = false,
    this.sandboxInteractions = const {},
    this.completedMilestones = const {},
    this.checklistDismissed = false,
    this.updatedAtIso,
  });

  final bool completed;
  final bool skipped;
  final EduStudyStage stage;
  final List<String> subjects;
  final String? examLabel;
  final String? examDateIso;
  final EduTutorStyle tutorStyle;
  final EduPaperPreference paperStyle;
  final EduWritingPace writingPace;
  final bool voiceLecturingEnabled;
  final bool ambientAudioEnabled;
  final Set<String> sandboxInteractions;
  final Set<EduFirstDayMilestone> completedMilestones;
  final bool checklistDismissed;
  final String? updatedAtIso;

  /// Primary subject displayed first on the student's desk and starter lesson.
  String get primarySubject => subjects.isNotEmpty ? subjects.first : stage.defaultSubjects.first;

  /// Recommended starter lesson matched to [primarySubject] and [tutorStyle].
  EduOnboardingStarterLesson get recommendedStarterLesson =>
      eduStarterLessonFor(subject: primarySubject, style: tutorStyle);

  /// Days remaining until [examDateIso] relative to [now] (`0` today, `<0` past).
  int? daysUntilExam(DateTime now) {
    final iso = _sanitizeIsoDate(examDateIso);
    if (iso == null) return null;
    final parts = iso.split('-');
    final target = DateTime(int.parse(parts[0]), int.parse(parts[1]), int.parse(parts[2]));
    final today = DateTime(now.year, now.month, now.day);
    return target.difference(today).inDays;
  }

  /// Number of completed day-one milestones (`0..3`).
  int get checklistCompletedCount => completedMilestones.length;

  /// Total day-one milestones (`3`).
  int get checklistTotalCount => EduFirstDayMilestone.values.length;

  /// Whether all day-one milestones are complete.
  bool get isChecklistAllDone => completedMilestones.length >= EduFirstDayMilestone.values.length;

  /// Whether the calm collapsible day-one checklist should still be surfaced.
  bool get shouldShowFirstDayChecklist => !checklistDismissed && !isChecklistAllDone;

  /// Concise Chinese summary suitable for tutor context or studio preview cards.
  String buildTutorProfileSummary({DateTime? now}) {
    final buf = StringBuffer()
      ..write('学习阶段：${stage.labelZh}')
      ..write('；主攻学科：${subjects.isEmpty ? primarySubject : subjects.join("、")}');
    final days = now != null ? daysUntilExam(now) : null;
    if (examDateIso != null) {
      final label = (examLabel?.trim().isNotEmpty ?? false) ? examLabel!.trim() : '目标考试';
      buf.write('；$label：$examDateIso');
      if (days != null && days >= 0) buf.write('（还有 $days 天）');
    }
    buf.write('；导师策略：${tutorStyle.directiveZh}');
    return buf.toString();
  }

  EduOnboardingProfile copyWith({
    bool? completed,
    bool? skipped,
    EduStudyStage? stage,
    List<String>? subjects,
    String? examLabel,
    bool clearExamLabel = false,
    String? examDateIso,
    bool clearExamDate = false,
    EduTutorStyle? tutorStyle,
    EduPaperPreference? paperStyle,
    EduWritingPace? writingPace,
    bool? voiceLecturingEnabled,
    bool? ambientAudioEnabled,
    Set<String>? sandboxInteractions,
    Set<EduFirstDayMilestone>? completedMilestones,
    bool? checklistDismissed,
    String? updatedAtIso,
  }) => EduOnboardingProfile(
    completed: completed ?? this.completed,
    skipped: skipped ?? this.skipped,
    stage: stage ?? this.stage,
    subjects: subjects != null ? sanitizeEduOnboardingSubjects(subjects) : this.subjects,
    examLabel: clearExamLabel ? null : (examLabel ?? this.examLabel),
    examDateIso: clearExamDate ? null : (examDateIso != null ? _sanitizeIsoDate(examDateIso) : this.examDateIso),
    tutorStyle: tutorStyle ?? this.tutorStyle,
    paperStyle: paperStyle ?? this.paperStyle,
    writingPace: writingPace ?? this.writingPace,
    voiceLecturingEnabled: voiceLecturingEnabled ?? this.voiceLecturingEnabled,
    ambientAudioEnabled: ambientAudioEnabled ?? this.ambientAudioEnabled,
    sandboxInteractions: sandboxInteractions != null
        ? Set.unmodifiable(sandboxInteractions)
        : this.sandboxInteractions,
    completedMilestones: completedMilestones != null
        ? Set.unmodifiable(completedMilestones)
        : this.completedMilestones,
    checklistDismissed: checklistDismissed ?? this.checklistDismissed,
    updatedAtIso: updatedAtIso ?? this.updatedAtIso,
  );

  Map<String, Object?> toJson() => {
    'schemaVersion': eduOnboardingSchemaVersion,
    'completed': completed,
    'skipped': skipped,
    'stage': stage.name,
    'subjects': subjects,
    if (examLabel != null && examLabel!.trim().isNotEmpty) 'examLabel': examLabel!.trim(),
    if (examDateIso != null) 'examDateIso': examDateIso,
    'tutorStyle': tutorStyle.name,
    'paperStyle': paperStyle.wireName,
    'writingPace': writingPace.name,
    'voiceLecturingEnabled': voiceLecturingEnabled,
    'ambientAudioEnabled': ambientAudioEnabled,
    'sandboxInteractions': sandboxInteractions.toList()..sort(),
    'completedMilestones': completedMilestones.map((m) => m.name).toList()..sort(),
    'checklistDismissed': checklistDismissed,
    if (updatedAtIso != null) 'updatedAtIso': updatedAtIso,
  };

  static EduOnboardingProfile? tryFromJson(Object? raw) {
    if (raw is String) {
      try {
        return tryFromJson(jsonDecode(raw));
      } catch (_) {
        return null;
      }
    }
    if (raw is! Map) return null;
    final stage = EduStudyStage.parse(raw['stage']);
    final rawSubjects = raw['subjects'];
    final subjects = rawSubjects is List
        ? sanitizeEduOnboardingSubjects(rawSubjects.whereType<String>())
        : stage.defaultSubjects;
    final rawSandbox = raw['sandboxInteractions'];
    final sandbox = rawSandbox is List ? rawSandbox.whereType<String>().toSet() : const <String>{};
    final rawMilestones = raw['completedMilestones'];
    final milestones = <EduFirstDayMilestone>{};
    if (rawMilestones is List) {
      for (final item in rawMilestones) {
        final parsed = EduFirstDayMilestone.tryParse(item);
        if (parsed != null) milestones.add(parsed);
      }
    }
    final rawExamLabel = raw['examLabel'];
    final examLabel = rawExamLabel is String && rawExamLabel.trim().isNotEmpty ? rawExamLabel.trim() : null;
    final rawUpdated = raw['updatedAtIso'];
    return EduOnboardingProfile(
      completed: raw['completed'] == true,
      skipped: raw['skipped'] == true,
      stage: stage,
      subjects: subjects,
      examLabel: examLabel,
      examDateIso: _sanitizeIsoDate(raw['examDateIso']),
      tutorStyle: EduTutorStyle.parse(raw['tutorStyle']),
      paperStyle: EduPaperPreference.parse(raw['paperStyle']),
      writingPace: EduWritingPace.parse(raw['writingPace']),
      voiceLecturingEnabled: raw['voiceLecturingEnabled'] is bool ? raw['voiceLecturingEnabled'] as bool : true,
      ambientAudioEnabled: raw['ambientAudioEnabled'] == true,
      sandboxInteractions: Set.unmodifiable(sandbox),
      completedMilestones: Set.unmodifiable(milestones),
      checklistDismissed: raw['checklistDismissed'] == true,
      updatedAtIso: rawUpdated is String && rawUpdated.trim().isNotEmpty ? rawUpdated.trim() : null,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! EduOnboardingProfile) return false;
    if (completed != other.completed ||
        skipped != other.skipped ||
        stage != other.stage ||
        examLabel != other.examLabel ||
        examDateIso != other.examDateIso ||
        tutorStyle != other.tutorStyle ||
        paperStyle != other.paperStyle ||
        writingPace != other.writingPace ||
        voiceLecturingEnabled != other.voiceLecturingEnabled ||
        ambientAudioEnabled != other.ambientAudioEnabled ||
        checklistDismissed != other.checklistDismissed ||
        updatedAtIso != other.updatedAtIso ||
        subjects.length != other.subjects.length ||
        sandboxInteractions.length != other.sandboxInteractions.length ||
        completedMilestones.length != other.completedMilestones.length) {
      return false;
    }
    for (var i = 0; i < subjects.length; i++) {
      if (subjects[i] != other.subjects[i]) return false;
    }
    return sandboxInteractions.containsAll(other.sandboxInteractions) &&
        completedMilestones.containsAll(other.completedMilestones);
  }

  @override
  int get hashCode => Object.hash(
    completed,
    skipped,
    stage,
    Object.hashAll(subjects),
    examLabel,
    examDateIso,
    tutorStyle,
    paperStyle,
    writingPace,
    voiceLecturingEnabled,
    ambientAudioEnabled,
    Object.hashAllUnordered(sandboxInteractions),
    Object.hashAllUnordered(completedMilestones),
    checklistDismissed,
    updatedAtIso,
  );
}
