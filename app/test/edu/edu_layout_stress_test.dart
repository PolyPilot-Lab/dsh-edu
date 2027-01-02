// Multi-Viewport Layout Stress, Contrast & Reduced-Motion Test Suite for DSH-EDU.
//
// Stress-tests the FULL integrated DSH-EDU experience under real CJK fonts:
// 1. Integrated HomeShell + ChatScreen + EduStudyDesk (populated with subjects,
//    due retest, resume item) + EduBookshelfDrawer across:
//    - Small phone 360×640
//    - Standard phone 390×844
//    - Exact split boundary 840×600 (open & close split whiteboard!)
//    - Tablet 1024×768 (light + dark, split open + closed, rail collapsed + expanded!)
//    - Desktop 1280×818 (light + dark, with EduSprintBar active!)
//    - Plus 1.25x textScale + reduced motion across split/tablet/desktop!
// 2. Full-Feature EduBoardPage containing:
//    - Multi-column doc + spatial branchLinks column
//    - isStreaming: true + pendingStepTitle
//    - sourceRef badge chip + predict gate + allowScratchpad: true + closedBook task
//    - ALL 9 interactive lab types (tangent, integral, vector_plane, expr_calculus,
//      signal_wave, probability_area, matrix_steps, concept_map, cloze_recall)
//    - All 3 surfaces (whiteboard, gridPaper, chalkboard) × 3 viewports
//      (phone 390×844, split pane 520×600, desktop pane 896×818)
//      + MediaQuery(disableAnimations: true) + textScaler: TextScaler.linear(1.25)
//    - Export bottom sheet, Closed-Book Gate sheet, Source Viewer sheet,
//      and Tablet Handwriting Mode
// 3. Zero FlutterError (tester.takeException() == null), zero RenderFlex overflowed,
//    and zero pending timers on dispose.

import 'package:dsh_app/board/edu_board_ink.dart';
import 'package:dsh_app/board/edu_board_model.dart';
import 'package:dsh_app/board/edu_board_patch.dart';
import 'package:dsh_app/edu/edu_bookshelf_model.dart';
import 'package:dsh_app/edu/edu_bookshelf_store.dart';
import 'package:dsh_app/edu/edu_exam_splitter.dart';
import 'package:dsh_app/edu/edu_workspace_bridge.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/adaptive_layout_state.dart';
import 'package:dsh_app/state/balance_state.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/edu_board_split_state.dart';
import 'package:dsh_app/state/study_ledger_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/board/edu_board_canvas.dart';
import 'package:dsh_app/ui/board/edu_board_card.dart';
import 'package:dsh_app/ui/board/edu_board_labs.dart';
import 'package:dsh_app/ui/board/edu_board_page.dart';
import 'package:dsh_app/ui/board/edu_board_scratchpad.dart';
import 'package:dsh_app/ui/board/edu_closed_book_gate.dart';
import 'package:dsh_app/ui/board/labs/edu_lab_calculus.dart';
import 'package:dsh_app/ui/board/labs/edu_lab_humanities.dart';
import 'package:dsh_app/ui/board/labs/edu_lab_prob_matrix.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/common/side_insets.dart';
import 'package:dsh_app/ui/edu/edu_bookshelf_drawer.dart';
import 'package:dsh_app/ui/edu/edu_source_viewer_sheet.dart';
import 'package:dsh_app/ui/edu/edu_sprint_bar.dart';
import 'package:dsh_app/ui/edu/edu_studio_tokens.dart';
import 'package:dsh_app/ui/theme/theme.dart' show contrastRatio;
import 'package:dsh_app/ui/edu/edu_study_desk.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

// ---------------------------------------------------------------------------
// Error & RenderFlex overflow capture guard (records full diagnostics per stage)
// ---------------------------------------------------------------------------

class _RecordedStageError {
  const _RecordedStageError(this.stage, this.summary, this.fullDiagnostic);

  final String stage;
  final String summary;
  final String fullDiagnostic;
}

class _ErrorGuard {
  final List<FlutterErrorDetails> _pendingDetails = [];
  final List<_RecordedStageError> recorded = [];
  late final void Function(FlutterErrorDetails)? _previous;

  void install() {
    _previous = FlutterError.onError;
    FlutterError.onError = (details) {
      _pendingDetails.add(details);
      _previous?.call(details);
    };
  }

  void restore() {
    FlutterError.onError = _previous;
  }

  /// Collects any FlutterError / RenderFlex overflow raised since the previous
  /// checkpoint without aborting subsequent stress checks in the same test.
  void checkpoint(WidgetTester tester, String stage) {
    final caught = tester.takeException();
    if (_pendingDetails.isNotEmpty) {
      for (final d in _pendingDetails) {
        recorded.add(_RecordedStageError(stage, d.exceptionAsString(), d.toString()));
      }
      _pendingDetails.clear();
    } else if (caught != null) {
      recorded.add(_RecordedStageError(stage, caught.toString(), caught.toString()));
    }
  }

  /// Fails the test with complete stage-by-stage RenderFlex & FlutterError
  /// diagnostics if any errors were captured during the test.
  void assertZeroErrors(WidgetTester tester, String finalStage) {
    checkpoint(tester, finalStage);
    if (recorded.isEmpty) return;
    final buf = StringBuffer('Captured ${recorded.length} FlutterError(s):\n');
    for (var i = 0; i < recorded.length; i++) {
      final r = recorded[i];
      buf
        ..writeln('=== Error #${i + 1} at [${r.stage}] ===')
        ..writeln('Summary: ${r.summary}')
        ..writeln(r.fullDiagnostic);
    }
    fail(buf.toString());
  }
}

_ErrorGuard _installErrorGuard() {
  final guard = _ErrorGuard()..install();
  addTearDown(guard.restore);
  return guard;
}

// ---------------------------------------------------------------------------
// Viewport, Provider & App Harness Helpers
// ---------------------------------------------------------------------------

void _setViewport(
  WidgetTester tester,
  Size size, {
  double dpr = 1.0,
  FakeViewPadding padding = FakeViewPadding.zero,
}) {
  tester.view.devicePixelRatio = dpr;
  tester.view.physicalSize = Size(size.width * dpr, size.height * dpr);
  tester.view.padding = padding;
  tester.view.viewPadding = padding;
  addTearDown(tester.view.reset);
}

class _FakeWorkspaces extends WorkspacesController {
  @override
  WorkspacesState build() => const WorkspacesState();
}

class _FixedLayoutPrefs extends LayoutPrefsController {
  _FixedLayoutPrefs({this.initialSidebarOpen = true, this.initialPanelOpen = true});

  final bool initialSidebarOpen;
  final bool initialPanelOpen;

  @override
  LayoutPrefs build() => LayoutPrefs(
    sidebarOpen: initialSidebarOpen,
    panelOpen: initialPanelOpen,
    loaded: true,
  );

  @override
  Future<void> setPanelOpen(bool open) async => state = state.copyWith(panelOpen: open);

  @override
  Future<void> setSidebarOpen(bool open) async => state = state.copyWith(sidebarOpen: open);

  @override
  Future<void> togglePanel() => setPanelOpen(!state.panelOpen);
}

class _FixedBookshelfNotifier extends EduBookshelfNotifier {
  _FixedBookshelfNotifier(this.initial);

  final EduBookshelfState initial;

  @override
  EduBookshelfState build() => initial;
}

String _isoDaysFromNow(int days) {
  final d = DateTime.now().toUtc().add(Duration(days: days));
  final mm = d.month.toString().padLeft(2, '0');
  final dd = d.day.toString().padLeft(2, '0');
  return '${d.year}-$mm-$dd';
}

EduBookshelfState _buildPopulatedBookshelf() {
  return EduBookshelfState(
    activeSubjectId: 'subj-calc',
    books: [
      EduSubjectBook(
        id: 'subj-calc',
        name: '高等数学',
        accentIndex: 0,
        examDateIso: _isoDaysFromNow(3),
        updatedAt: '2026-12-31T10:00:00Z',
        materials: const [
          EduMaterialRecord(
            id: 'mat-calc-1',
            fileName: '高数期末模拟卷A.pdf',
            format: 'pdf',
            importedAt: '2026-12-30T09:00:00Z',
            questionCount: 18,
            pages: [
              EduSourcePageRecord(
                pageNumber: 1,
                label: 'P.1',
                text: '1. 求曲线 f(x)=x^2 在点 (1,1) 处的切线方程与法线方程。',
              ),
              EduSourcePageRecord(
                pageNumber: 2,
                label: 'P.2',
                text: '2. 计算定积分 ∫_0^2 3x^2 dx，并用中点黎曼和检验。',
              ),
            ],
          ),
          EduMaterialRecord(
            id: 'mat-calc-2',
            fileName: '多元微积分讲义与易错题精编汇总版.pptx',
            format: 'pptx',
            importedAt: '2026-12-30T11:00:00Z',
            questionCount: 12,
            pages: [
              EduSourcePageRecord(
                pageNumber: 14,
                label: 'P.14',
                text: '泰勒展开公式与拉格朗日余项估计。',
              ),
            ],
          ),
        ],
      ),
      EduSubjectBook(
        id: 'subj-linear',
        name: '线性代数',
        accentIndex: 1,
        examDateIso: _isoDaysFromNow(12),
        updatedAt: '2026-12-31T08:30:00Z',
        materials: const [
          EduMaterialRecord(
            id: 'mat-la-1',
            fileName: '矩阵消元与特征值精讲.pdf',
            format: 'pdf',
            importedAt: '2026-12-29T10:00:00Z',
            questionCount: 10,
            pages: [
              EduSourcePageRecord(
                pageNumber: 5,
                label: 'P.5',
                text: '增广矩阵的高斯-约当消元与秩判别定理。',
              ),
            ],
          ),
        ],
      ),
      EduSubjectBook(
        id: 'subj-prob',
        name: '概率统计',
        accentIndex: 2,
        examDateIso: _isoDaysFromNow(0),
        updatedAt: '2026-12-30T20:00:00Z',
        materials: const [
          EduMaterialRecord(
            id: 'mat-prob-1',
            fileName: '贝叶斯条件概率与常见分布讲义.pdf',
            format: 'pdf',
            importedAt: '2026-12-28T15:00:00Z',
            questionCount: 8,
            pages: [
              EduSourcePageRecord(
                pageNumber: 3,
                label: 'P.3',
                text: '全概率公式与贝叶斯后验更新。',
              ),
            ],
          ),
        ],
      ),
    ],
  );
}

const StudyLedger _populatedLedger = StudyLedger(
  items: [
    StudyLedgerItem(
      key: '高等数学/期末卷-第3题',
      subject: '高等数学',
      title: '期末卷-第3题',
      sessionId: 'sess-calc-3',
      status: StudyItemStatus.assistedOrGap,
      assisted: true,
      updatedAt: '2026-12-31T16:30:00Z',
      note: '点斜式负号易漏',
    ),
    StudyLedgerItem(
      key: '高等数学/导数切线-T1',
      subject: '高等数学',
      title: '导数切线-T1',
      sessionId: 'sess-calc-1',
      status: StudyItemStatus.independentPass,
      assisted: false,
      updatedAt: '2026-12-29T12:00:00Z',
      nextReviewAt: '2020-01-01T00:00:00Z',
      reviewStage: 1,
    ),
    StudyLedgerItem(
      key: '线性代数/特征值分解-T2',
      subject: '线性代数',
      title: '特征值分解-T2',
      sessionId: 'sess-la-2',
      status: StudyItemStatus.independentPass,
      assisted: false,
      updatedAt: '2026-12-28T09:00:00Z',
      nextReviewAt: '2020-01-02T00:00:00Z',
      reviewStage: 0,
    ),
    StudyLedgerItem(
      key: '概率统计/贝叶斯面积-T1',
      subject: '概率统计',
      title: '贝叶斯面积-T1',
      sessionId: '',
      status: StudyItemStatus.unattempted,
      assisted: false,
      updatedAt: '2026-12-27T08:00:00Z',
    ),
    StudyLedgerItem(
      key: '商法学/第4章案例分析',
      subject: '商法学',
      title: '第4章案例分析',
      sessionId: '',
      status: StudyItemStatus.missingSource,
      assisted: false,
      updatedAt: '2026-12-26T08:00:00Z',
    ),
  ],
);

List<EduParsedQuestion> _buildSprintQuestions() => const [
  EduParsedQuestion(
    id: 'sp-q1',
    numberLabel: '1',
    stem: '求曲线 f(x)=x^2 在点 (1,1) 处的切线斜率与切线方程。',
    maskedAnswer: 'y = 2x - 1',
    sourceFile: '高数期末模拟卷A.pdf',
    pageLabel: 'P.1',
    topic: '高等数学',
    difficulty: 2,
    answerStatus: EduAnswerStatus.verified,
  ),
  EduParsedQuestion(
    id: 'sp-q2',
    numberLabel: '2',
    stem: '已知矩阵 A=[[1,2],[2,5]]，用高斯消元求解 Ax=[5,12]^T。',
    maskedAnswer: 'x = [1, 2]^T',
    sourceFile: '高数期末模拟卷A.pdf',
    pageLabel: 'P.2',
    topic: '线性代数',
    difficulty: 2,
    answerStatus: EduAnswerStatus.verified,
  ),
  EduParsedQuestion(
    id: 'sp-q3',
    numberLabel: '3',
    stem: '利用贝叶斯公式计算先验 0.2、灵敏度 0.9、假阳性 0.1 时的后验概率。',
    maskedAnswer: '9/13',
    sourceFile: '高数期末模拟卷A.pdf',
    pageLabel: 'P.3',
    topic: '概率统计',
    difficulty: 3,
    answerStatus: EduAnswerStatus.verified,
  ),
  EduParsedQuestion(
    id: 'sp-q4',
    numberLabel: '4',
    stem: '计算定积分 ∫_0^2 3x^2 dx，并比较 n=8 时的中点黎曼和误差。',
    maskedAnswer: '8',
    sourceFile: '高数期末模拟卷A.pdf',
    pageLabel: 'P.4',
    topic: '高等数学',
    difficulty: 2,
    answerStatus: EduAnswerStatus.verified,
  ),
];

const _splitSessionBoardFence = r'''
```dsh-board
{
  "id": "shell_stress_board",
  "title": "导数切线与定积分分步精讲",
  "subject": "高等数学",
  "ledgerKey": "高等数学/期末卷-第3题",
  "reveal": "step",
  "columns": [
    {
      "id": "c1",
      "title": "切线推导",
      "steps": [
        {
          "id": "s1",
          "kind": "problem",
          "title": "确定切点与导数",
          "body": "求 $f(x)=x^2$ 在 $x=1$ 处的切线方程。",
          "formula": "f'(x)=2x,\\quad k=2",
          "say": "先对 x 平方求导得到 2x。"
        },
        {
          "id": "s2",
          "kind": "derivation",
          "title": "代入点斜式化简",
          "body": "代入切点 $(1,1)$ 得到切线方程。",
          "formula": "y - 1 = 2(x - 1) \\implies y = 2x - 1",
          "say": "把切点坐标代入点斜式化简即可。"
        }
      ]
    }
  ]
}
```
''';

Widget _wrapStressApp(
  Widget home, {
  Brightness brightness = Brightness.light,
  bool disableAnimations = false,
  double textScale = 1.0,
  List<Override> overrides = const [],
}) {
  final light = applyEduStudioTheme(testTheme(Brightness.light));
  final dark = applyEduStudioTheme(testTheme(Brightness.dark));
  return ProviderScope(
    overrides: [accountWalletBalanceProvider.overrideWithValue(null), ...overrides],
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: light,
      darkTheme: dark,
      themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
      locale: const Locale('zh', 'CN'),
      supportedLocales: L10n.supportedLocales,
      localizationsDelegates: L10n.localizationsDelegates,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: disableAnimations,
          textScaler: TextScaler.linear(textScale),
        ),
        child: MirroredSideInsets(child: child!),
      ),
      home: home,
    ),
  );
}

Future<void> _pumpHomeShell(
  WidgetTester tester, {
  required ChatHarness harness,
  Brightness brightness = Brightness.light,
  bool sidebarOpen = true,
  bool panelOpen = true,
  bool disableAnimations = false,
  double textScale = 1.0,
}) async {
  mockClipboard(tester);
  final populatedShelf = _buildPopulatedBookshelf();
  await tester.pumpWidget(
    _wrapStressApp(
      const HomeShell(),
      brightness: brightness,
      disableAnimations: disableAnimations,
      textScale: textScale,
      overrides: [
        studyLedgerProvider.overrideWith((ref) async => _populatedLedger),
        eduBookshelfProvider.overrideWith(() => _FixedBookshelfNotifier(populatedShelf)),
        workspacesProvider.overrideWith(_FakeWorkspaces.new),
        layoutPrefsProvider.overrideWith(
          () => _FixedLayoutPrefs(initialSidebarOpen: sidebarOpen, initialPanelOpen: panelOpen),
        ),
        ...harness.overrides,
      ],
    ),
  );
  await pumpFrames(tester, 8);
}

ProviderContainer _shellContainer(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(ChatScreen, skipOffstage: false)));

Future<void> _unmountAndVerifyCleanDispose(WidgetTester tester, _ErrorGuard guard, String stage) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  guard.assertZeroErrors(tester, '$stage -> dispose');
}

// ---------------------------------------------------------------------------
// Full-Feature Multi-Column EduBoardDoc (ALL 9 Labs + Branch + Badges + Gate)
// ---------------------------------------------------------------------------

const _allNineLabsWithBranchJson = r'''{
  "id": "stress_all_9_labs_board",
  "title": "全学科无限白板压力测试（9大实验室与空间分支）",
  "subject": "综合压测",
  "ledgerKey": "综合压测/全功能白板-T1",
  "reveal": "all",
  "columns": [
    {
      "id": "col_core",
      "title": "一、溯源与微积分基础",
      "steps": [
        {
          "id": "s1",
          "kind": "problem",
          "title": "切线导数综合题（含溯源、预测、演算纸与闭卷）",
          "body": "已知曲线 $f(x) = x^2$，考察在切点 $(1, 1)$ 处的导数斜率与切线方程。",
          "formula": "f(x) = x^2,\\quad f'(1) = 2,\\quad y = 2x - 1",
          "why": "易错点：点斜式公式为 y - y0 = k(x - x0)，别把减号误写成加号。",
          "say": "第一步先看原页出处，完成先猜后看再展开推导。",
          "allowScratchpad": true,
          "sourceRef": {
            "file": "高等数学核心讲义.pdf",
            "page": "P.14",
            "quote": "曲线 f(x)=x^2 在点 (1,1) 处的导数等于该点切线的斜率 k=2。",
            "maskedAnswer": "参考答案：切线方程为 y = 2x - 1；法线方程为 y = -1/2 x + 3/2。"
          },
          "predict": {
            "question": "当切点从 x=1 向右移动到 x=2 时，切线斜率会怎样变化？",
            "options": ["增大到 4（切线更陡峭）", "保持为 2 不变"],
            "correctIndex": 0,
            "revealExplanation": "因为 f'(x)=2x 严格递增，切点右移后斜率线性增大。"
          },
          "closedBook": {
            "variantKey": "stress-calc-v2",
            "kind": "calculation",
            "stem": "合上讲解后独立计算：曲线 y = x^2 在点 (2, 4) 处的切线斜率 k 等于多少？",
            "expectedAnswer": "4",
            "structureNote": "更换切点横坐标检验是否真正掌握求导法则",
            "hint": "先求导函数 f'(x)=2x，再代入 x=2。"
          },
          "cues": [
            {"kind": "circle", "target": "formula", "atPhrase": "原页出处", "note": "核心斜率", "color": "red"}
          ]
        },
        {
          "id": "s2",
          "kind": "concept",
          "title": "实验1：切线可动实验",
          "body": "拖动切点观察斜率三角形与割线逼近。",
          "lab": {
            "type": "tangent",
            "coefficient": 1,
            "power": 2,
            "at": 1,
            "label": "切线可动实验"
          }
        },
        {
          "id": "s3",
          "kind": "derivation",
          "title": "实验2：定积分黎曼和实验",
          "body": "切换左/中/右端点与分段数观察误差收敛。",
          "lab": {
            "type": "integral",
            "coefficient": 3,
            "power": 2,
            "lower": 0,
            "upper": 2,
            "divisions": 8,
            "label": "定积分逼近实验"
          }
        }
      ]
    },
    {
      "id": "col_vec_sig",
      "title": "二、向量、表达式与信号",
      "steps": [
        {
          "id": "s4",
          "kind": "concept",
          "title": "实验3：向量与矩阵变换平面",
          "body": "拖动向量箭头观察线性组合与单位正方形行列式面积缩放。",
          "lab": {
            "type": "vector_plane",
            "vectors": [
              {"name": "u", "x": 2, "y": 1},
              {"name": "v", "x": 0, "y": 2}
            ],
            "combo": [{"of": "u", "by": 1}, {"of": "v", "by": 1}],
            "matrix": [2, 0, 0, 1.5],
            "showUnitSquare": true,
            "label": "向量与变换平面"
          }
        },
        {
          "id": "s5",
          "kind": "concept",
          "title": "实验4：任意表达式泰勒展开",
          "body": "调节阶数观察多项式局部贴合 sin(x)。",
          "lab": {
            "type": "expr_calculus",
            "mode": "taylor",
            "expr": "sin(x)",
            "at": 0,
            "taylorOrder": 3,
            "xMin": -3.14,
            "xMax": 3.14,
            "label": "泰勒展开实验"
          }
        },
        {
          "id": "s6",
          "kind": "concept",
          "title": "实验5：奈奎斯特采样与混叠",
          "body": "对比采样频率低于 2 倍信号频率时出现的低频伪影。",
          "lab": {
            "type": "signal_wave",
            "mode": "sampling",
            "fSignal": 3,
            "fSample": 4,
            "label": "采样混叠实验"
          }
        }
      ]
    },
    {
      "id": "col_prob_mat",
      "title": "三、概率面积与高斯消元",
      "steps": [
        {
          "id": "s7",
          "kind": "concept",
          "title": "实验6：贝叶斯条件概率面积",
          "body": "调整先验概率与假阳性率观察后验 P(A|B)。",
          "lab": {
            "type": "probability_area",
            "mode": "bayes",
            "pA": 0.2,
            "pBGivenA": 0.9,
            "pBGivenNotA": 0.1,
            "eventALabel": "患病",
            "eventBLabel": "阳性",
            "label": "贝叶斯面积实验"
          }
        },
        {
          "id": "s8",
          "kind": "derivation",
          "title": "实验7：增广矩阵高斯消元",
          "body": "逐步单步推进初等行变换化为行最简形。",
          "lab": {
            "type": "matrix_steps",
            "matrix": [[1, 2, 5], [2, 5, 12]],
            "augmented": true,
            "label": "增广矩阵消元实验"
          }
        }
      ]
    },
    {
      "id": "col_humanities",
      "title": "四、概念图与主动回忆",
      "steps": [
        {
          "id": "s9",
          "kind": "concept",
          "title": "实验8：因果概念图谱",
          "body": "点选核心节点高亮上下游因果关系。",
          "lab": {
            "type": "concept_map",
            "label": "货币政策传导链",
            "nodes": [
              {"id": "n1", "label": "降低准备金率", "role": "cause", "detail": "释放商业银行超额准备金"},
              {"id": "n2", "label": "信贷供给扩张", "role": "core", "detail": "市场流动性增加"},
              {"id": "n3", "label": "投资需求回升", "role": "effect", "detail": "实体融资成本下降"}
            ],
            "edges": [
              {"from": "n1", "to": "n2", "label": "货币乘数"},
              {"from": "n2", "to": "n3", "label": "利率渠道"}
            ]
          }
        },
        {
          "id": "s10",
          "kind": "check",
          "title": "实验9：法条主动挖空回忆",
          "body": "先脱稿回忆被遮挡的关键法律要件再点击核对。",
          "lab": {
            "type": "cloze_recall",
            "prompt": "要约生效与撤销规则",
            "sourceRef": "民法典 P.42",
            "text": "要约到达{{受要约人|接收方}}时生效；撤销要约的通知应当在受要约人作出{{承诺通知|表态}}之前到达。"
          }
        }
      ]
    },
    {
      "id": "branch_def",
      "title": "支线：导数定义展开",
      "steps": [
        {
          "id": "b1",
          "kind": "note",
          "title": "差商极限为何约去 h",
          "body": "展开 $(x+h)^2 - x^2 = 2xh + h^2$ 后分子分母同除 $h$。",
          "formula": "\\lim_{h\\to 0}\\frac{(x+h)^2-x^2}{h} = 2x",
          "say": "把增量展开约去 h 后即可得到 2x。"
        }
      ]
    }
  ]
}''';

const _branchPatchReply = r'''
```dsh-board-patch
{
  "op": "branch_from",
  "fromStepId": "s1",
  "branchColumnId": "branch_extra",
  "branchTitle": "支线：增量极限追问",
  "label": "追问定义",
  "steps": [
    {
      "id": "b2",
      "kind": "note",
      "title": "增量 h 为何不能直接代 0",
      "body": "先约分再取极限，避免 0/0 未定式。",
      "formula": "\\frac{2xh + h^2}{h} = 2x + h"
    }
  ]
}
```
''';

/// Builds the full-feature multi-column board directly so sourceRef, predict,
/// allowScratchpad, closedBook, and all 9 labs are intact for UI layout stress.
({EduBoardDoc doc, List<EduBoardBranchLink> branchLinks}) _buildFullFeatureBoard() {
  final parsed = parseEduBoard(_allNineLabsWithBranchJson);
  expect(parsed, isNotNull);
  const links = [
    EduBoardBranchLink(
      fromStepId: 's1',
      toColumnId: 'branch_def',
      label: '追问定义',
    ),
  ];
  return (doc: parsed!.copyWith(branchLinks: links), branchLinks: links);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    eduBoardSplitClock = DateTime.now;
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    eduBoardSplitClock = DateTime.now;
  });

  // ===========================================================================
  // SCENARIO 1: Integrated HomeShell + ChatScreen + EduStudyDesk + EduBookshelfDrawer
  // ===========================================================================
  group('Scenario 1 — Integrated HomeShell + ChatScreen + EduStudyDesk + EduBookshelfDrawer', () {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      final mode = brightness == Brightness.dark ? 'dark' : 'light';

      testWidgets('Small phone 360x640 ($mode, 1.25x textScale, reduced motion): Desk + Bookshelf drawer zero overflow', (
        tester,
      ) async {
        final guard = _installErrorGuard();
        _setViewport(
          tester,
          const Size(360, 640),
          padding: const FakeViewPadding(top: 24, bottom: 16),
        );
        final harness = ChatHarness();
        await _pumpHomeShell(
          tester,
          harness: harness,
          brightness: brightness,
          disableAnimations: true,
          textScale: 1.25,
        );
        guard.checkpoint(tester, '360x640 $mode initial desk');

        expect(find.byType(EduStudyDesk), findsOneWidget);
        expect(find.byKey(EduStudyDesk.resumePillKey), findsOneWidget);
        expect(find.byKey(EduStudyDesk.dueRetestPillKey), findsOneWidget);
        expect(find.byKey(EduStudyDesk.importPrimaryKey), findsOneWidget);
        expect(find.byKey(EduStudyDesk.compactBoardCardKey), findsOneWidget);
        expect(find.text('高等数学'), findsWidgets);

        await tester.tap(find.byKey(const ValueKey('chat-menu')));
        await pumpFrames(tester, 6);
        guard.checkpoint(tester, '360x640 $mode bookshelf drawer open');

        expect(find.byType(EduBookshelfDrawerBody), findsOneWidget);
        expect(find.byKey(const ValueKey('edu-drawer-tab-bookshelf')), findsOneWidget);
        expect(find.byKey(const ValueKey('edu-drawer-tab-pending')), findsOneWidget);
        expect(find.byKey(const ValueKey('edu-drawer-tab-chats')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('edu-drawer-tab-pending')));
        await pumpFrames(tester, 4);
        guard.checkpoint(tester, '360x640 $mode drawer pending tab');

        await tester.tap(find.byKey(const ValueKey('edu-drawer-tab-chats')));
        await pumpFrames(tester, 4);
        guard.checkpoint(tester, '360x640 $mode drawer chats tab');

        await tester.tap(find.byKey(const ValueKey('edu-drawer-tab-bookshelf')));
        await pumpFrames(tester, 4);
        guard.checkpoint(tester, '360x640 $mode drawer back to bookshelf');

        // Close drawer and verify active EduSprintBar at tight 360x640 (1.25x textScale).
        await tester.tapAt(const Offset(352, 320));
        await pumpFrames(tester, 6);
        _shellContainer(tester).read(eduSprintControllerProvider.notifier).start(
          subject: '高等数学（上）期末冲刺',
          allQuestions: _buildSprintQuestions(),
          minutes: 15,
        );
        await pumpFrames(tester, 4);
        guard.checkpoint(tester, '360x640 $mode 1.25x sprint bar active');
        expect(find.byType(EduSprintBar), findsOneWidget);

        await _unmountAndVerifyCleanDispose(tester, guard, '360x640 $mode');
      });

      testWidgets('Standard phone 390x844 ($mode): Desk + Bookshelf drawer + standalone whiteboard open/close', (
        tester,
      ) async {
        final guard = _installErrorGuard();
        _setViewport(
          tester,
          const Size(390, 844),
          dpr: 2.0,
          padding: const FakeViewPadding(top: 48, bottom: 32),
        );
        final harness = ChatHarness();
        await _pumpHomeShell(tester, harness: harness, brightness: brightness);
        guard.checkpoint(tester, '390x844 $mode initial desk');

        expect(find.byType(EduStudyDesk), findsOneWidget);
        expect(find.byKey(EduStudyDesk.resumePillKey), findsOneWidget);
        expect(find.byKey(EduStudyDesk.dueRetestPillKey), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('chat-menu')));
        await pumpFrames(tester, 6);
        guard.checkpoint(tester, '390x844 $mode drawer open');
        expect(find.byType(EduBookshelfDrawerBody), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('edu-drawer-tab-pending')));
        await pumpFrames(tester, 4);
        guard.checkpoint(tester, '390x844 $mode drawer pending tab');

        await tester.tap(find.byKey(const ValueKey('edu-drawer-tab-bookshelf')));
        await pumpFrames(tester, 4);
        await tester.tapAt(const Offset(375, 420));
        await pumpFrames(tester, 6);
        guard.checkpoint(tester, '390x844 $mode drawer closed');

        expect(find.byKey(const ValueKey('chat-edu-board')), findsNothing);
        expect(find.text('学伴在线'), findsNothing);
        await tester.tap(find.byKey(EduStudyDesk.compactBoardOpenKey));
        await pumpFrames(tester, 8);
        guard.checkpoint(tester, '390x844 $mode standalone board open');
        expect(find.byType(EduBoardPage), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('edu-board-close')));
        await pumpFrames(tester, 8);
        guard.checkpoint(tester, '390x844 $mode standalone board closed');
        expect(find.byType(EduBoardPage), findsNothing);

        await _unmountAndVerifyCleanDispose(tester, guard, '390x844 $mode');
      });

      testWidgets('Exact split boundary 840x600 ($mode): Desk + Drawer + open & close split whiteboard with zero frame overflow', (
        tester,
      ) async {
        final guard = _installErrorGuard();
        _setViewport(tester, const Size(840, 600));
        final harness = ChatHarness();
        await _pumpHomeShell(tester, harness: harness, brightness: brightness);
        guard.checkpoint(tester, '840x600 $mode initial desk');

        expect(find.byType(EduStudyDesk), findsOneWidget);
        expect(find.byKey(EduStudyDesk.resumePillKey), findsOneWidget);
        expect(find.byKey(EduStudyDesk.dueRetestPillKey), findsOneWidget);

        expect(find.byKey(const ValueKey('rail-menu')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('rail-menu')));
        await pumpFrames(tester, 6);
        guard.checkpoint(tester, '840x600 $mode overlay drawer open');
        expect(find.byType(EduBookshelfDrawerBody), findsOneWidget);

        await tester.tapAt(const Offset(780, 300));
        await pumpFrames(tester, 6);
        guard.checkpoint(tester, '840x600 $mode overlay drawer closed');

        expect(find.byKey(const ValueKey('chat-edu-board')), findsNothing);
        await tester.tap(find.byKey(const ValueKey('edu-board-hero-open')));
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          guard.checkpoint(tester, '840x600 $mode split open frame #$i');
        }

        expect(_shellContainer(tester).read(eduBoardSplitOpenProvider), isTrue);
        expect(_shellContainer(tester).read(eduBoardChatRailCollapsedProvider), isTrue);
        expect(find.byType(EduBoardPage), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('edu-board-toggle-rail')));
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          guard.checkpoint(tester, '840x600 $mode split rail expand frame #$i');
        }
        expect(tester.getRect(find.byKey(const ValueKey('edu-board-split-slot'))).width, closeTo(520.0, 1.0));
        expect(tester.getRect(find.byKey(const ValueKey('edu-chat-split-slot'))).width, closeTo(320.0, 1.0));

        await tester.tap(find.byKey(const ValueKey('edu-board-close')));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          guard.checkpoint(tester, '840x600 $mode split close frame #$i');
        }

        expect(_shellContainer(tester).read(eduBoardSplitOpenProvider), isFalse);
        expect(find.byType(EduBoardPage), findsNothing);
        expect(find.byType(EduStudyDesk), findsOneWidget);

        await _unmountAndVerifyCleanDispose(tester, guard, '840x600 $mode');
      });

      testWidgets('Tablet 1024x768 ($mode): sidebar expanded/collapsed + split open/closed + chat rail collapsed/expanded', (
        tester,
      ) async {
        final guard = _installErrorGuard();
        _setViewport(tester, const Size(1024, 768));
        final harness = ChatHarness();
        await _pumpHomeShell(tester, harness: harness, brightness: brightness, sidebarOpen: true);
        guard.checkpoint(tester, '1024x768 $mode sidebar expanded + desk');

        expect(find.byKey(const ValueKey('persistent-sidebar')), findsOneWidget);
        expect(find.byType(EduBookshelfDrawerBody), findsOneWidget);
        expect(find.byType(EduStudyDesk), findsOneWidget);
        expect(find.byKey(EduStudyDesk.resumePillKey), findsOneWidget);
        expect(find.byKey(EduStudyDesk.dueRetestPillKey), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('edu-drawer-tab-pending')));
        await pumpFrames(tester, 4);
        guard.checkpoint(tester, '1024x768 $mode sidebar pending tab');
        await tester.tap(find.byKey(const ValueKey('edu-drawer-tab-bookshelf')));
        await pumpFrames(tester, 4);

        // Collapse left sidebar -> AdaptiveRail + wider EduStudyDesk.
        await _shellContainer(tester).read(layoutPrefsProvider.notifier).setSidebarOpen(false);
        await pumpFrames(tester, 8);
        guard.checkpoint(tester, '1024x768 $mode left rail collapsed');
        expect(find.byKey(const ValueKey('rail-menu')), findsOneWidget);
        expect(find.byType(EduStudyDesk), findsOneWidget);

        // Expand left sidebar back via rail-menu tap.
        await tester.tap(find.byKey(const ValueKey('rail-menu')));
        await pumpFrames(tester, 8);
        guard.checkpoint(tester, '1024x768 $mode left sidebar re-expanded');
        expect(find.byKey(const ValueKey('persistent-sidebar')), findsOneWidget);

        // Open split whiteboard -> right chat rail auto-hides so board fills 1024dp.
        expect(find.byKey(const ValueKey('chat-edu-board')), findsNothing);
        await tester.tap(find.byKey(const ValueKey('edu-board-hero-open')));
        for (var i = 0; i < 28; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          guard.checkpoint(tester, '1024x768 $mode split open frame #$i');
        }
        expect(_shellContainer(tester).read(eduBoardSplitOpenProvider), isTrue);
        expect(_shellContainer(tester).read(eduBoardChatRailCollapsedProvider), isTrue);
        expect(find.byType(EduBoardPage), findsOneWidget);
        expect(find.byKey(const ValueKey('edu-board-toggle-rail')), findsOneWidget);
        expect(tester.getRect(find.byKey(const ValueKey('edu-board-split-slot'))).width, closeTo(1024.0, 1.0));
        expect(tester.getRect(find.byKey(const ValueKey('edu-chat-split-slot'))).width, closeTo(0.0, 1.0));

        // Expand right chat rail -> reveals >= 320dp chat rail.
        await tester.tap(find.byKey(const ValueKey('edu-board-toggle-rail')));
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          guard.checkpoint(tester, '1024x768 $mode split chat rail expand frame #$i');
        }
        expect(_shellContainer(tester).read(eduBoardChatRailCollapsedProvider), isFalse);
        expect(tester.getRect(find.byKey(const ValueKey('edu-chat-split-slot'))).width, greaterThanOrEqualTo(320.0));

        // Collapse right chat rail back -> board fills 1024dp again.
        await tester.tap(find.byKey(const ValueKey('edu-board-toggle-rail')));
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          guard.checkpoint(tester, '1024x768 $mode split chat rail collapse frame #$i');
        }
        expect(_shellContainer(tester).read(eduBoardChatRailCollapsedProvider), isTrue);
        expect(tester.getRect(find.byKey(const ValueKey('edu-board-split-slot'))).width, closeTo(1024.0, 1.0));
        expect(tester.getRect(find.byKey(const ValueKey('edu-chat-split-slot'))).width, closeTo(0.0, 1.0));

        // Close split whiteboard.
        await tester.tap(find.byKey(const ValueKey('edu-board-close')));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          guard.checkpoint(tester, '1024x768 $mode split close frame #$i');
        }
        expect(_shellContainer(tester).read(eduBoardSplitOpenProvider), isFalse);
        expect(find.byType(EduBoardPage), findsNothing);
        expect(find.byType(EduStudyDesk), findsOneWidget);

        await _unmountAndVerifyCleanDispose(tester, guard, '1024x768 $mode');
      });

      testWidgets('Desktop 1280x818 ($mode): Desk + Bookshelf + LIVE EduSprintBar + split toggle + clean timer dispose', (
        tester,
      ) async {
        final guard = _installErrorGuard();
        _setViewport(tester, const Size(1280, 818));
        final harness = ChatHarness(
          states: {
            's1': ChatState(
              loading: false,
              items: [
                AssistantChatItem(
                  id: 'a1',
                  text: '冲刺题目白板：\n$_splitSessionBoardFence',
                  reasoning: '',
                  streaming: false,
                  seq: 1,
                ),
              ],
            ),
          },
        )..sessions.listed = [
            SessionSummary(
              sessionId: 's1',
              updatedAt: DateTime(2026, 12, 31, 10),
              running: false,
              blank: false,
              agentAvailable: true,
            ),
          ];

        await _pumpHomeShell(tester, harness: harness, brightness: brightness, sidebarOpen: true);
        guard.checkpoint(tester, '1280x818 $mode initial desk');

        expect(find.byType(EduStudyDesk), findsOneWidget);
        expect(find.byType(EduBookshelfDrawerBody), findsOneWidget);

        // Start live 25-minute sprint -> mounts EduSprintBar & starts 1s periodic timer.
        _shellContainer(tester).read(eduSprintControllerProvider.notifier).start(
          subject: '高等数学（上）期末冲刺',
          allQuestions: _buildSprintQuestions(),
          minutes: 25,
          assistedOrWrongIds: const {'sp-q1'},
        );
        await pumpFrames(tester, 4);
        guard.checkpoint(tester, '1280x818 $mode sprint bar mounted');

        expect(find.byType(EduSprintBar), findsOneWidget);
        expect(find.byKey(const ValueKey('edu-sprint-bar-timer')), findsOneWidget);

        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        guard.checkpoint(tester, '1280x818 $mode sprint timer ticked 2s');
        expect(_shellContainer(tester).read(eduSprintControllerProvider)!.remainingSeconds, lessThan(25 * 60));

        await tester.tap(find.byKey(const ValueKey('edu-sprint-bar-pause')));
        await pumpFrames(tester, 2);
        guard.checkpoint(tester, '1280x818 $mode sprint paused');
        expect(find.text('继续'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('edu-sprint-bar-pause')));
        await pumpFrames(tester, 2);
        guard.checkpoint(tester, '1280x818 $mode sprint resumed');
        expect(find.text('暂停'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('edu-sprint-bar-defer')));
        await pumpFrames(tester, 3);
        guard.checkpoint(tester, '1280x818 $mode sprint defer');

        await tester.tap(find.byKey(const ValueKey('edu-sprint-bar-next')));
        await pumpFrames(tester, 3);
        guard.checkpoint(tester, '1280x818 $mode sprint next');

        // Open split whiteboard while EduSprintBar is active (stresses narrow 384dp chat rail).
        await tester.tap(find.byKey(const ValueKey('edu-board-hero-open')));
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          guard.checkpoint(tester, '1280x818 $mode split open with active sprint frame #$i');
        }
        expect(_shellContainer(tester).read(eduBoardSplitOpenProvider), isTrue);
        expect(_shellContainer(tester).read(eduBoardChatRailCollapsedProvider), isTrue);
        expect(find.byType(EduBoardPage), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('edu-board-toggle-rail')));
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          guard.checkpoint(tester, '1280x818 $mode split rail expand with active sprint frame #$i');
        }
        expect(find.byType(EduSprintBar), findsOneWidget);
        expect(tester.getRect(find.byKey(const ValueKey('edu-board-split-slot'))).width, closeTo(896.0, 1.0));
        expect(tester.getRect(find.byKey(const ValueKey('edu-chat-split-slot'))).width, closeTo(384.0, 1.0));

        await tester.tap(find.byKey(const ValueKey('edu-board-close')));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          guard.checkpoint(tester, '1280x818 $mode split close with active sprint frame #$i');
        }

        // Unmount while sprint timer is still active -> verifies zero pending timers on dispose!
        await _unmountAndVerifyCleanDispose(tester, guard, '1280x818 $mode active sprint');
      });
    }

    testWidgets('Desktop 1280x818 (dark, 1.25x textScale, reduced motion) with active EduSprintBar & split toggle', (
      tester,
    ) async {
      final guard = _installErrorGuard();
      _setViewport(tester, const Size(1280, 818));
      final harness = ChatHarness();
      await _pumpHomeShell(
        tester,
        harness: harness,
        brightness: Brightness.dark,
        sidebarOpen: true,
        disableAnimations: true,
        textScale: 1.25,
      );
      guard.checkpoint(tester, '1280x818 dark 1.25x initial desk');

      _shellContainer(tester).read(eduSprintControllerProvider.notifier).start(
        subject: '高等数学（上）期末冲刺',
        allQuestions: _buildSprintQuestions(),
        minutes: 25,
      );
      await pumpFrames(tester, 4);
      guard.checkpoint(tester, '1280x818 dark 1.25x sprint bar mounted');

      await tester.tap(find.byKey(const ValueKey('edu-board-hero-open')));
      await pumpFrames(tester, 6);
      guard.checkpoint(tester, '1280x818 dark 1.25x split open with sprint bar');

      await tester.tap(find.byKey(const ValueKey('edu-board-close')));
      await pumpFrames(tester, 6);
      guard.checkpoint(tester, '1280x818 dark 1.25x split closed');

      await _unmountAndVerifyCleanDispose(tester, guard, '1280x818 dark 1.25x');
    });
  });

  // ===========================================================================
  // SCENARIO 2: Full-Feature EduBoardPage (ALL 9 Labs + Branch + Streaming +
  // SourceRef + Predict + Scratchpad + ClosedBook) × 3 Surfaces × 3 Viewports
  // + disableAnimations: true + TextScaler.linear(1.25) + Sheets & Handwriting
  // ===========================================================================
  group('Scenario 2 — Full-Feature EduBoardPage across surfaces, viewports, reduced motion & 1.25x text', () {
    test('fixture parses all 9 lab types, spatial branch column, sourceRef, predict, scratchpad & closedBook', () {
      final built = _buildFullFeatureBoard();
      final doc = built.doc;
      expect(doc.columns, hasLength(5));
      expect(doc.steps, hasLength(11));
      expect(doc.branchLinks, hasLength(1));
      expect(built.branchLinks.single.fromStepId, 's1');
      expect(built.branchLinks.single.toColumnId, 'branch_def');

      final s1 = doc.steps.first;
      expect(s1.sourceRef, isNotNull);
      expect(s1.predict, isNotNull);
      expect(s1.allowScratchpad, isTrue);
      expect(s1.closedBook, isNotNull);
      expect(s1.cuePhrases, isNotEmpty);

      final labTypes = doc.steps.map((s) => s.lab?.runtimeType).whereType<Type>().toSet();
      expect(
        labTypes,
        containsAll([
          EduLabTangent,
          EduLabIntegral,
          EduLabVectorPlane,
          EduLabExprCalculus,
          EduLabSignalWave,
          EduLabProbability,
          EduLabMatrixSteps,
          EduLabConceptMap,
          EduLabClozeRecall,
        ]),
      );
      expect(labTypes, hasLength(9));
    });

    test('applyEduBoardPatches branch_from preserves sourceRef, predict, allowScratchpad, closedBook & cuePhrases', () {
      final base = parseEduBoard(_allNineLabsWithBranchJson)!;
      final patches = extractEduBoardPatches(_branchPatchReply);
      expect(patches, hasLength(1));
      final patched = applyEduBoardPatches(base, patches);

      final s1 = patched.doc.steps.first;
      expect(s1.id, 's1');
      expect(s1.sourceRef, isNotNull, reason: 'applyEduBoardPatches must preserve sourceRef on existing steps');
      expect(s1.predict, isNotNull, reason: 'applyEduBoardPatches must preserve predict on existing steps');
      expect(s1.allowScratchpad, isTrue, reason: 'applyEduBoardPatches must preserve allowScratchpad on existing steps');
      expect(s1.closedBook, isNotNull, reason: 'applyEduBoardPatches must preserve closedBook on existing steps');
      expect(s1.cuePhrases, isNotEmpty, reason: 'applyEduBoardPatches must preserve cuePhrases on existing steps');
    });

    final viewports = <({String label, Size size, bool embedded})>[
      (label: 'phone 390x844', size: const Size(390, 844), embedded: false),
      (label: 'split pane 520x600', size: const Size(520, 600), embedded: true),
      (label: 'desktop pane 896x818', size: const Size(896, 818), embedded: true),
    ];

    for (final vp in viewports) {
      for (final surface in EduBoardSurface.values) {
        testWidgets(
          '${vp.label} × ${surface.name} (disableAnimations: true, 1.25x text): ALL 9 labs + streaming + branch + contrast',
          (tester) async {
            final guard = _installErrorGuard();
            _setViewport(
              tester,
              vp.size,
              padding: vp.embedded ? FakeViewPadding.zero : const FakeViewPadding(top: 24, bottom: 16),
            );
            mockClipboard(tester);
            final built = _buildFullFeatureBoard();

            await tester.pumpWidget(
              _wrapStressApp(
                EduBoardPage(
                  doc: built.doc,
                  branchLinks: built.branchLinks,
                  isStreaming: true,
                  pendingStepTitle: '正在流式写入边界条件与误差验证',
                  initialSurface: surface,
                  embedded: vp.embedded,
                  onClose: vp.embedded ? () {} : null,
                  onToggleChatRail: vp.embedded ? () {} : null,
                  hasUnreadChat: vp.embedded,
                  onQuote: (_) {},
                  onSubmitInkVision: (_, _) {},
                  onClosedBookResult: (_) {},
                  onLabInteraction: (_) {},
                ),
                brightness: surface.isDarkBoard ? Brightness.dark : Brightness.light,
                disableAnimations: true,
                textScale: 1.25,
              ),
            );
            await tester.pumpAndSettle();
            guard.checkpoint(tester, '${vp.label} ${surface.name} initial render');

            expect(find.byKey(const ValueKey('edu-board-streaming-pill')), findsOneWidget);
            expect(find.textContaining('正在流式写入边界条件与误差验证'), findsOneWidget);
            final canvas = tester.widget<EduBoardCanvas>(find.byType(EduBoardCanvas));
            expect(canvas.branchLinks, contains(built.branchLinks.single));

            expect(find.byKey(const ValueKey('edu-card-source-s1')), findsOneWidget);
            expect(find.byKey(const ValueKey('edu-card-predict-s1')), findsOneWidget);
            expect(find.byKey(EduBoardScratchpad.toggleKey('s1')), findsOneWidget);
            expect(find.byKey(const ValueKey('edu-card-closed-book-s1')), findsOneWidget);

            // Scroll the horizontal chapter strip to verify the closed-book pill renders cleanly.
            await tester.scrollUntilVisible(
              find.byKey(const ValueKey('edu-board-closed-book')),
              160,
              scrollable: find.descendant(
                of: find.byKey(const ValueKey('edu-board-chapters')),
                matching: find.byType(Scrollable),
              ),
            );
            await tester.pumpAndSettle();
            guard.checkpoint(tester, '${vp.label} ${surface.name} chapter strip scrolled to closed-book pill');
            expect(find.byKey(const ValueKey('edu-board-closed-book')), findsOneWidget);

            // Theme polarity & surface contrast verification.
            final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
            final boardTheme = Theme.of(tester.element(find.byType(EduBoardCard).first));
            final studio = boardTheme.extension<EduStudioPalette>()!;
            expect(scaffold.backgroundColor, studio.boardPaper);
            expect(contrastRatio(boardTheme.colorScheme.onSurface, studio.boardPaper), greaterThanOrEqualTo(7));
            switch (surface) {
              case EduBoardSurface.chalkboard:
                expect(boardTheme.brightness, Brightness.dark);
                expect(boardTheme.colorScheme.onSurface.computeLuminance(), greaterThan(0.7));
              case EduBoardSurface.whiteboard:
                expect(boardTheme.brightness, Brightness.light);
                expect(boardTheme.colorScheme.onSurface.computeLuminance(), lessThan(0.25));
              case EduBoardSurface.gridPaper:
                expect(boardTheme.brightness, Brightness.light);
                expect(boardTheme.colorScheme.onSurface.computeLuminance(), lessThan(0.25));
            }

            // Unlock predict gate and expand/collapse inline scratchpad on step 1.
            await tester.tap(find.byKey(const ValueKey('predict-option-0')));
            await tester.pumpAndSettle();
            guard.checkpoint(tester, '${vp.label} ${surface.name} predict unlocked');
            expect(find.byKey(const ValueKey('predict-explanation')), findsOneWidget);

            // On short viewports (e.g. 520x600 split pane), unlocking predict grows the card
            // so the scratchpad toggle sits under the bottom floating dock; pan canvas from its
            // open left margin until the toggle is comfortably above the dock.
            final scratchToggle = find.byKey(EduBoardScratchpad.toggleKey('s1'));
            for (var p = 0; p < 5 && tester.getCenter(scratchToggle).dy > vp.size.height - 150; p++) {
              await tester.dragFrom(Offset(14, vp.size.height * 0.5), const Offset(0, -140));
              await tester.pumpAndSettle();
            }
            await tester.tap(scratchToggle);
            await tester.pumpAndSettle();
            guard.checkpoint(tester, '${vp.label} ${surface.name} scratchpad expanded');
            expect(find.byKey(EduBoardScratchpad.canvasKey('s1')), findsOneWidget);

            for (var p = 0; p < 3 && tester.getCenter(scratchToggle).dy < 110; p++) {
              await tester.dragFrom(Offset(14, vp.size.height * 0.5), const Offset(0, 120));
              await tester.pumpAndSettle();
            }
            await tester.tap(scratchToggle);
            await tester.pumpAndSettle();
            guard.checkpoint(tester, '${vp.label} ${surface.name} scratchpad collapsed');

            // Fit ALL 5 columns (including spatial branch column) into view so ALL 9 labs
            // materialize simultaneously in EduBoardCanvas and undergo full layout/paint!
            final fitBtn = find.byKey(const ValueKey('tool-fit'));
            await tester.ensureVisible(fitBtn);
            await tester.pumpAndSettle();
            await tester.tap(fitBtn);
            await tester.pumpAndSettle();
            guard.checkpoint(tester, '${vp.label} ${surface.name} overview with all 9 labs');

            expect(find.byType(TangentLabWidget), findsOneWidget);
            expect(find.byType(IntegralLabWidget), findsOneWidget);
            expect(find.byType(VectorPlaneLabWidget), findsOneWidget);
            expect(find.byType(ExprCalculusLabWidget), findsOneWidget);
            expect(find.byType(SignalWaveLabWidget), findsOneWidget);
            expect(find.byType(ProbabilityLabWidget), findsOneWidget);
            expect(find.byType(MatrixStepsLabWidget), findsOneWidget);
            expect(find.byType(ConceptMapLabWidget), findsOneWidget);
            expect(find.byType(ClozeRecallLabWidget), findsOneWidget);
            expect(find.text('支线：导数定义展开'), findsWidgets);

            await _unmountAndVerifyCleanDispose(tester, guard, '${vp.label} ${surface.name}');
          },
        );
      }
    }

    // Separate sheet & mode tests so an overflow in one modal never hides errors in another.
    for (final vp in viewports) {
      testWidgets('${vp.label} (1.0x text, reduced motion): Export bottom sheet', (tester) async {
        final guard = _installErrorGuard();
        _setViewport(
          tester,
          vp.size,
          padding: vp.embedded ? FakeViewPadding.zero : const FakeViewPadding(top: 24, bottom: 16),
        );
        mockClipboard(tester);
        final built = _buildFullFeatureBoard();

        await tester.pumpWidget(
          _wrapStressApp(
            EduBoardPage(
              doc: built.doc,
              branchLinks: built.branchLinks,
              isStreaming: true,
              pendingStepTitle: '检验导出弹层（默认字号）',
              initialSurface: EduBoardSurface.whiteboard,
              embedded: vp.embedded,
              onClose: vp.embedded ? () {} : null,
              onToggleChatRail: vp.embedded ? () {} : null,
              onQuote: (_) {},
              onSubmitInkVision: (_, _) {},
            ),
            brightness: Brightness.light,
            disableAnimations: true,
            textScale: 1.0,
          ),
        );
        await tester.pumpAndSettle();
        guard.checkpoint(tester, '${vp.label} 1.0x board initial');

        await tester.tap(find.byKey(const ValueKey('edu-board-export')));
        await tester.pumpAndSettle();
        guard.checkpoint(tester, '${vp.label} 1.0x export sheet open');
        expect(find.text('导出学习单'), findsOneWidget);

        Navigator.of(tester.element(find.byKey(const ValueKey('edu-export-copy-md')))).pop();
        await tester.pumpAndSettle();
        guard.checkpoint(tester, '${vp.label} 1.0x export sheet closed');

        await _unmountAndVerifyCleanDispose(tester, guard, '${vp.label} 1.0x export sheet');
      });

      testWidgets('${vp.label} (1.25x text, reduced motion): Export bottom sheet', (tester) async {
        final guard = _installErrorGuard();
        _setViewport(
          tester,
          vp.size,
          padding: vp.embedded ? FakeViewPadding.zero : const FakeViewPadding(top: 24, bottom: 16),
        );
        mockClipboard(tester);
        final built = _buildFullFeatureBoard();

        await tester.pumpWidget(
          _wrapStressApp(
            EduBoardPage(
              doc: built.doc,
              branchLinks: built.branchLinks,
              isStreaming: true,
              pendingStepTitle: '检验导出弹层',
              initialSurface: EduBoardSurface.whiteboard,
              embedded: vp.embedded,
              onClose: vp.embedded ? () {} : null,
              onToggleChatRail: vp.embedded ? () {} : null,
              onQuote: (_) {},
              onSubmitInkVision: (_, _) {},
            ),
            brightness: Brightness.light,
            disableAnimations: true,
            textScale: 1.25,
          ),
        );
        await tester.pumpAndSettle();
        guard.checkpoint(tester, '${vp.label} board initial');

        await tester.tap(find.byKey(const ValueKey('edu-board-export')));
        await tester.pumpAndSettle();
        guard.checkpoint(tester, '${vp.label} export sheet open');
        expect(find.text('导出学习单'), findsOneWidget);
        expect(find.byKey(const ValueKey('edu-export-copy-md')), findsOneWidget);
        expect(find.byKey(const ValueKey('edu-export-share-md')), findsOneWidget);
        expect(find.byKey(const ValueKey('edu-export-share-html')), findsOneWidget);
        expect(find.byKey(const ValueKey('edu-export-copy-html')), findsOneWidget);

        Navigator.of(tester.element(find.byKey(const ValueKey('edu-export-copy-md')))).pop();
        await tester.pumpAndSettle();
        guard.checkpoint(tester, '${vp.label} export sheet closed');

        await _unmountAndVerifyCleanDispose(tester, guard, '${vp.label} export sheet');
      });

      testWidgets('${vp.label} (1.25x text, reduced motion): Closed-Book Gate sheet', (tester) async {
        final guard = _installErrorGuard();
        _setViewport(
          tester,
          vp.size,
          padding: vp.embedded ? FakeViewPadding.zero : const FakeViewPadding(top: 24, bottom: 16),
        );
        mockClipboard(tester);
        final built = _buildFullFeatureBoard();

        await tester.pumpWidget(
          _wrapStressApp(
            EduBoardPage(
              doc: built.doc,
              branchLinks: built.branchLinks,
              isStreaming: true,
              pendingStepTitle: '检验闭卷复测弹层',
              initialSurface: EduBoardSurface.chalkboard,
              embedded: vp.embedded,
              onClose: vp.embedded ? () {} : null,
              onToggleChatRail: vp.embedded ? () {} : null,
              onQuote: (_) {},
              onClosedBookResult: (_) {},
            ),
            brightness: Brightness.dark,
            disableAnimations: true,
            textScale: 1.25,
          ),
        );
        await tester.pumpAndSettle();
        guard.checkpoint(tester, '${vp.label} board initial');

        // Scroll the horizontal chapter strip so edu-board-closed-book is visible & hit-testable, then open it.
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('edu-board-closed-book')),
          160,
          scrollable: find.descendant(
            of: find.byKey(const ValueKey('edu-board-chapters')),
            matching: find.byType(Scrollable),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('edu-board-closed-book')));
        await tester.pumpAndSettle();
        guard.checkpoint(tester, '${vp.label} closed-book sheet open');
        expect(find.byType(EduClosedBookGatePanel), findsOneWidget);
        expect(find.byKey(const ValueKey('edu-closed-book-calc-input')), findsOneWidget);

        await tester.ensureVisible(find.byKey(const ValueKey('edu-closed-book-peek-hint')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('edu-closed-book-peek-hint')));
        await tester.pumpAndSettle();
        guard.checkpoint(tester, '${vp.label} closed-book hint revealed');
        expect(find.byKey(const ValueKey('edu-closed-book-peek-notice')), findsOneWidget);

        Navigator.of(tester.element(find.byType(EduClosedBookGatePanel))).pop();
        await tester.pumpAndSettle();
        guard.checkpoint(tester, '${vp.label} closed-book sheet closed');

        await _unmountAndVerifyCleanDispose(tester, guard, '${vp.label} closed-book sheet');
      });

      testWidgets('${vp.label} (1.25x text, reduced motion): Source Viewer sheet', (tester) async {
        final guard = _installErrorGuard();
        _setViewport(
          tester,
          vp.size,
          padding: vp.embedded ? FakeViewPadding.zero : const FakeViewPadding(top: 24, bottom: 16),
        );
        mockClipboard(tester);
        final built = _buildFullFeatureBoard();

        await tester.pumpWidget(
          _wrapStressApp(
            EduBoardPage(
              doc: built.doc,
              branchLinks: built.branchLinks,
              isStreaming: true,
              pendingStepTitle: '检验原页溯源弹层',
              initialSurface: EduBoardSurface.gridPaper,
              embedded: vp.embedded,
              onClose: vp.embedded ? () {} : null,
              onToggleChatRail: vp.embedded ? () {} : null,
              onQuote: (_) {},
            ),
            brightness: Brightness.light,
            disableAnimations: true,
            textScale: 1.25,
          ),
        );
        await tester.pumpAndSettle();
        guard.checkpoint(tester, '${vp.label} board initial');

        final sourceChip = find.byKey(const ValueKey('edu-card-source-s1'));
        expect(sourceChip, findsOneWidget);
        expect(find.byType(EduSourceBadgeChip), findsWidgets);
        await tester.tap(sourceChip);
        await tester.pumpAndSettle();
        guard.checkpoint(tester, '${vp.label} source viewer open');
        expect(find.byType(EduSourceViewerSheet), findsOneWidget);
        expect(find.textContaining('高等数学核心讲义.pdf'), findsOneWidget);

        final revealBtn = find.text('查看原卷参考答案（记为已看）');
        await tester.ensureVisible(revealBtn);
        await tester.pumpAndSettle();
        await tester.tap(revealBtn);
        await tester.pumpAndSettle();
        guard.checkpoint(tester, '${vp.label} source viewer masked answer revealed');
        expect(find.text('已记为已看'), findsOneWidget);

        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();
        guard.checkpoint(tester, '${vp.label} source viewer closed');

        await _unmountAndVerifyCleanDispose(tester, guard, '${vp.label} source viewer');
      });
    }

    testWidgets('desktop pane 896x818 (1.25x text, reduced motion): Tablet Handwriting Mode across all 3 surfaces', (
      tester,
    ) async {
      final guard = _installErrorGuard();
      _setViewport(tester, const Size(896, 818));
      mockClipboard(tester);
      final built = _buildFullFeatureBoard();

      await tester.pumpWidget(
        _wrapStressApp(
          EduBoardPage(
            doc: built.doc,
            branchLinks: built.branchLinks,
            isStreaming: true,
            pendingStepTitle: '检验平板手写专注模式',
            initialSurface: EduBoardSurface.chalkboard,
            embedded: true,
            onClose: () {},
            onToggleChatRail: () {},
            hasUnreadChat: true,
            onQuote: (_) {},
            onSubmitInkVision: (_, _) {},
          ),
          brightness: Brightness.dark,
          disableAnimations: true,
          textScale: 1.25,
        ),
      );
      await tester.pumpAndSettle();
      guard.checkpoint(tester, '896x818 handwriting pre-open');

      await tester.tap(find.byKey(const ValueKey('edu-board-tablet-handwrite')));
      await tester.pumpAndSettle();
      guard.checkpoint(tester, '896x818 tablet handwriting mode open');

      expect(find.byKey(const ValueKey('edu-board-side-pencase')), findsOneWidget);
      expect(find.byKey(const ValueKey('edu-board-handwrite-stepper')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('side-tool-red')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('side-tool-highlighter')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('side-stroke-shape')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('side-dock-flip')));
      await tester.pumpAndSettle();
      guard.checkpoint(tester, '896x818 handwriting side pencase flipped');

      await tester.tap(find.byKey(const ValueKey('handwrite-next')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('handwrite-prev')));
      await tester.pumpAndSettle();
      guard.checkpoint(tester, '896x818 handwriting stepper');

      for (var s = 0; s < 3; s++) {
        await tester.tap(find.byKey(const ValueKey('side-surface')));
        await tester.pumpAndSettle();
        guard.checkpoint(tester, '896x818 handwriting surface cycle #$s');
      }

      await tester.tap(find.byKey(const ValueKey('edu-board-tablet-handwrite')));
      await tester.pumpAndSettle();
      guard.checkpoint(tester, '896x818 tablet handwriting mode exited');
      expect(find.byKey(const ValueKey('edu-board-side-pencase')), findsNothing);

      await _unmountAndVerifyCleanDispose(tester, guard, '896x818 tablet handwriting');
    });
  });
}
