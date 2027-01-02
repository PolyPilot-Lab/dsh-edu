<p align="center">
  <b>简体中文</b> · <a href="README.en.md">English</a>
</p>

<p align="center">
  <img src="docs/assets/hero-dsh-edu.jpg" alt="DSH-EDU — 课件导入，题库自生：互动白板与试卷讲义导入" width="100%">
</p>

<h1 align="center">把课件变成期末分数</h1>

<p align="center">
  <b>DSH-EDU · 大学生的开源 AI 练习册</b><br>
  课件导入，题库自生
</p>

<p align="center">
  <b><a href="https://polypilot-lab.github.io/dsh-edu-site/#practice">在线试做一道题</a></b> ·
  <a href="https://github.com/PolyPilot-Lab/dsh-edu/releases"><b>下载 macOS / Android 客户端</b></a> ·
  <a href="docs/guide/zh/02-models.md">配置模型</a> ·
  <a href="https://polypilot-lab.github.io/dsh-edu-site/">官网</a>（<a href="https://github.com/PolyPilot-Lab/dsh-edu-site">源码</a>） ·
  <a href="#体验群与反馈">体验群</a>
</p>

<p align="center">
  <a href="https://github.com/PolyPilot-Lab/dsh-edu/releases"><img alt="Release" src="https://img.shields.io/github/v/release/PolyPilot-Lab/dsh-edu?include_prereleases&label=Release&color=1F5E7A&style=flat-square"></a>
  <a href="https://github.com/PolyPilot-Lab/dsh-edu/actions/workflows/ci.yml"><img alt="DSH-EDU CI" src="https://img.shields.io/github/actions/workflow/status/PolyPilot-Lab/dsh-edu/ci.yml?branch=main&label=CI&style=flat-square"></a>
  <a href="LICENSE"><img alt="License AGPL-3.0" src="https://img.shields.io/badge/License-AGPL--3.0-1F5E7A?style=flat-square"></a>
  <a href="ASSETS.md"><img alt="Brand Assets" src="https://img.shields.io/badge/Brand-Original%20DSH--EDU-2F8F83?style=flat-square"></a>
</p>

## 从课件里挑一道题

- 导入 PPTX、带文字层的 PDF 或直接粘贴题目，默认遮挡参考答案开始试做。
- 卡住了就看提示；看过提示或答案的题目会自动记入书架的「待独立过」复习清单。
- 打开「闭卷复测」，独立答对一道同考点变式题后，原题才会标为「独立过」（论述题对照原页要点单独记录自核）。

### 为什么不直接用普通聊天框刷题？

| 期末复习卡点 | 普通 AI 对话 | DSH-EDU |
| --- | --- | --- |
| 看完解析以为自己会了 | 对话翻过即忘，容易假懂 | 看过提示或答案即落盘「待独立过」，闭卷换题独立答对才消账 |
| 追问某一步把推导冲走 | 长文本来回翻页，思路断裂 | 原生 2D 无限白板旁侧拉出支线栏，不覆写原有板书与手写笔迹 |
| 课件原答案直接露出来 | 粘贴整页易剧透，失去试做机会 | 离线拆题逐题遮挡参考答案，需要时可点出处徽章回看原页 |
| 算错步骤靠 AI 凭感觉批 | 容易误判代数等价或口胡纠正 | 本机精确数学等价核验（`verify-math`）+ 手写演算纸圈选首诊 |

### 界面预览

下方界面预览自动跟随 GitHub 浅色 / 深色主题切换：

<table>
  <tr>
    <td width="74%" align="center" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/edu-board-showcase-dark.png">
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/edu-board-showcase-light.png">
        <img src="docs/assets/edu-board-showcase-light.png" alt="DSH-EDU 互动白板：导数切线与定积分黎曼和双栏可动实验，含动态红圈批注与语音讲读" width="100%">
      </picture>
      <br>
      <b>互动白板与可动实验</b><br>
      <sub>导数切线与定积分黎曼和双栏板书，支持动态红圈批注、手写圈问与语音讲读</sub>
    </td>
    <td width="26%" align="center" valign="top">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/edu-source-reveal-dark.png">
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/edu-source-reveal-light.png">
        <img src="docs/assets/edu-source-reveal-light.png" alt="DSH-EDU 原页溯源层：高等数学定积分讲义逐题遮挡参考答案，查看即记为已看并可预填白板讲解请求" width="100%">
      </picture>
      <br>
      <b>原页溯源与遮答案试做</b><br>
      <sub>按页对照课件原文，逐题遮挡参考答案，解锁即记入「已看」，一键预填白板讲解请求，确认后发送</sub>
    </td>
  </tr>
</table>

## 功能与实现

<details>
<summary>展开查看科目书架、互动白板、资料解析和闭卷复测的实现</summary>

- **书桌级专注界面与科目书架**（[edu_studio_tokens.dart](app/lib/ui/edu/edu_studio_tokens.dart)、[edu_study_desk.dart](app/lib/ui/edu/edu_study_desk.dart)、[edu_bookshelf_drawer.dart](app/lib/ui/edu/edu_bookshelf_drawer.dart)、[edu_study_event_pill.dart](app/lib/ui/edu/edu_study_event_pill.dart)）：
  - 采用暖象牙纸面（亮色）与深黑板岩绿（暗色）学术书桌配色，首页呈现「继续上次：科目·题号」续学条与科目快捷入口，无记录时保持清爽留白；
  - 侧栏抽屉升级为三栏「我的书桌 · 科目书架」（`书架` / `待独立过` / `对话`），按科目归档导入资料、白板快照与本机 `ledger.json` 题目状态标（`○ 未做` / `◐ 受助或有漏` / `✓ 独立过` / `？ 缺资料` / `已自核`）；
  - 本机学习账本（`ledger.mjs`）与数学校验（`verify-math`）工具调用统一收束为安静的 `EduStudyEventPill` 胶囊（按需点击展开详情），去除开发者终端卡片噪音。
- **120fps 原生 2D 无限白板：流式板书、空间分支、词级声画同步与离线归档导出**（[app/lib/board/](app/lib/board/)、[app/lib/ui/board/](app/lib/ui/board/)、[edu_board_call.dart](app/lib/speech/call/edu_board_call.dart)）：
  - **边生成边落板与空间分支**：支持 ```` ```dsh-board ```` / ```` ```dsh-board-stream ```` 流式增量渲染（[edu_board_stream.dart](app/lib/board/edu_board_stream.dart)）与 ```` ```dsh-board-patch ```` 空间分支（[edu_board_patch.dart](app/lib/board/edu_board_patch.dart)：`branch_from` / `append_step` / `update_step` / `replace_step`），追问卡点时在旁侧拉出带曲线箭头与标签的支线栏，不覆写已有板书与手写笔迹；
  - [字体配置](app/pubspec.yaml)包含霞鹜文楷和 Caveat，许可信息见 [第三方声明](THIRD_PARTY_NOTICES.md)。
  - 朗读时，[白板](app/lib/ui/board/edu_board_page.dart)根据 [词级时间戳](app/lib/board/edu_board_timeref.dart)把批注对齐到对应的讲解。语音服务没有返回词级时间戳时，批注按预估节奏出现。
  - **高性能画布与离线导出/归档**：独立 `ValueNotifier` 与 `RepaintBoundary` 隔离相机、书写、手写笔迹与批注动效重绘（100% 遵循系统减少动画设置），提供暖白板/方格纸/深黑板三种板面、平板 80/20 分屏与手写专注模式、全双工语音讲读 Dock；内置文件级原子白板档案库（[edu_board_archive.dart](app/lib/board/edu_board_archive.dart)）与零联网学习单导出（[edu_board_exporter.dart](app/lib/board/edu_board_exporter.dart)：支持 Markdown 及内联矢量 `<svg>` 手写还原的可打印 HTML）。
- **步骤演算纸与 Ink-to-Vision 错因首诊**（[edu_board_scratchpad.dart](app/lib/ui/board/edu_board_scratchpad.dart)、[edu_board_vision_payload.dart](app/lib/board/edu_board_vision_payload.dart)、[edu_board_ink_snapshot.dart](app/lib/ui/board/edu_board_ink_snapshot.dart)）：
  - 步骤卡旁内置可折叠「我的演算纸」（蓝/红笔、橡皮擦、撤销重做、防误触手势锁），画布层支持蓝/红/荧光笔、直线与箭头吸附及套索圈选追问；
  - 提交手写批改时自动裁切相关笔迹与 `#序号` 步骤标题框，离屏渲染为高对比浅色纸面 PNG（深黑板书写亦自动转高对比浅色纸面），并生成「先肯定写对部分 → 仅点破第一处实质错误 → 附红圈 `dsh-board-cue`」的多模态批改请求。
- **全学科原生可动实验与「先猜后看」微挑战**（[edu_board_labs.dart](app/lib/ui/board/edu_board_labs.dart)、[app/lib/ui/board/labs/](app/lib/ui/board/labs/)、[edu_math_expr.dart](app/lib/board/edu_math_expr.dart)）：
  - 除基础切线斜率、定积分中点逼近、2D 向量与线性变换平面外，新增 6 类通用互动实验：任意表达式微积分与 6 阶泰勒展开（`expr_calculus`）、傅里叶谐波合成/奈奎斯特采样混叠/滑动卷积（`signal_wave`）、贝叶斯条件概率面积与正态/二项/泊松分布（`probability_area`）、增广矩阵高斯消元与 RREF 逐步演示（`matrix_steps`）、因果/对照/时间线概念图谱（`concept_map`）、主动回忆遮挡填空（`cloze_recall`）；
  - 支持在公式或实验前挂载「先猜后看」（`EduPredictGateCard`）直觉微检，并兼容步骤内嵌入 `dsh-ui` v2 交互图表。
- **离线进卷拆题、原页溯源层与考前冲刺时间盒**（[app/lib/edu/](app/lib/edu/)、[edu_material_intake_sheet.dart](app/lib/ui/edu/edu_material_intake_sheet.dart)、[edu_source_viewer_sheet.dart](app/lib/ui/edu/edu_source_viewer_sheet.dart)、[edu_sprint_bar.dart](app/lib/ui/edu/edu_sprint_bar.dart)）：
  - 纯 Dart 离线提取 `TXT / MD / CSV / DOCX / PPTX / XLSX / PDF` 页码正文（[edu_material_parser.dart](app/lib/edu/edu_material_parser.dart)，内置 ZIP 炸弹、路径穿越、XXE 与提示词注入防线），自动拆题并严格遮挡参考答案与解析（[edu_exam_splitter.dart](app/lib/edu/edu_exam_splitter.dart)），通过统一工作台桥接层（[edu_workspace_bridge.dart](app/lib/edu/edu_workspace_bridge.dart)）持久化至离线科目书架；
  - 点击出处徽章随时唤出暖纸「原页溯源层」高亮核对原文、受控解锁原卷参考答案（自动记为已看）或一键「送上白板细讲」；
  - 可选 15/25 分钟考前冲刺时间盒（`EduSprintController` + `EduSprintBar`），按「受助/错题优先 → 新题 → 已过题」自动分流，零弹窗一键「稍后再看」并在结束时生成零剧透复习单。
- **硬核防自欺闭卷复测与零 Key Edge TTS**（[study_ledger_state.dart](app/lib/state/study_ledger_state.dart)、[edu_closed_book_gate.dart](app/lib/ui/board/edu_closed_book_gate.dart)、[SKILL.md](app/assets/skills/dsh-edu/SKILL.md)、[edge_tts.dart](app/lib/speech/edge_tts.dart)）：
  - **3 条拒绝假懂的教学守护**：
    1. **防自欺（真懂才算过）**：答题前查看提示或答案由本机原子写入器（`StudyLedgerLocalWriter` 与零依赖 [ledger.mjs](app/assets/skills/dsh-edu/ledger.mjs) 共用锁与格式协议）落盘 `assisted` / `viewed`，原题禁止直接升级为 `independent_pass`；需在「闭卷复测」面板（`EduClosedBookGatePanel`）零提示独立答对换结构新题（内置 `EduMathVerifier` / `verify-math` 本机精确有理数与代数等价校验，如 `2(x-1)+1 == 2x-1`、`12/32 == 3/8 == 0.375`）后，自动清零原题并按 `1d → 3d → 7d → 14d` 排期可选间隔复测；论述题仅记自核，绝不冒充掌握。
    2. **防瞎编（忠实课程原页）**：缺参考答案、扫描 PDF 缺文字层或图片模糊时如实记 `missing_source` 并留草稿待核对，不臆测考纲；用户主动要通用示例时首行显式标注「通用参考，非本课原页」。
    3. **防添乱（轻盈自由）**：支持「只查原页就走」、随时打断切科与输入草稿持久化（`DraftStore`），不设前置计划表单。
  - **默认零 Key Edge TTS**：纯 Dart 接入微软 Edge Read Aloud 神经语音（内置 5 组中/英音色直选，默认 `zh-CN-XiaoxiaoNeural`，免填 API Key、零额外原生包体积，支持 `WordBoundary` 同步），断网或限流时自动回退至设备系统 TTS。

</details>

## 目录结构

| 路径 | 说明 |
| --- | --- |
| `app/lib/state/` | 教育版开关 `edu_edition.dart`、精简模式、响应式学习账本与客户端原子写入器 `study_ledger_state.dart`（含间隔复测） |
| `app/lib/board/` | 纯 Dart 白板引擎：模型/流式解析/空间分支补丁、WordBoundary 词级同步、世界坐标笔迹、离线导出（MD/SVG-HTML）、原子归档、Ink-to-Vision 裁剪、本地代数核验 `edu_math_expr.dart` 与 6 类实验规格 |
| `app/lib/edu/` | 纯 Dart 学习资料管线：多格式离线提取 `edu_material_parser.dart`、遮答案拆题与冲刺分流 `edu_exam_splitter.dart`、离线科目书架模型与原子存储 `edu_bookshelf_model.dart` / `edu_bookshelf_store.dart`、Riverpod 工作台桥接 `edu_workspace_bridge.dart` |
| `app/lib/ui/board/`、`app/lib/ui/board/labs/` | 120fps 原生 2D 无限白板画布、步骤卡、独立控制器、离屏手写 PNG 快照、步骤演算纸、闭卷复测面板、全双工语音讲读 Dock 与全学科可动实验组件 |
| `app/lib/ui/edu/` | 书桌视觉令牌 `edu_studio_tokens.dart`、首页书桌 `edu_study_desk.dart`、科目书架抽屉 `edu_bookshelf_drawer.dart`、离线进卷弹窗 `edu_material_intake_sheet.dart`、原页溯源层 `edu_source_viewer_sheet.dart`、考前冲刺条 `edu_sprint_bar.dart` 与学习事件胶囊 `edu_study_event_pill.dart` |
| `app/lib/speech/edge_tts.dart`、`app/lib/speech/call/edu_board_call.dart` | 纯 Dart Edge TTS 客户端（含 `WordBoundary` 时间戳与自动降级）及白板全双工语音讲读控制器 |
| `app/assets/skills/dsh-edu/`、`edu-board/`、`edu-practice/`、`edu-source/` | 内置托管教学技能：`dsh-edu`（主教学技能、打包账本脚本 `ledger.mjs` 与 `ui-preset.json`）及场景入口技能 `edu-board`（直接上白板讲）、`edu-practice`（遮答案先试做）、`edu-source`（只查原页） |
| `sdk/edu-skill/` | 本机防自欺账本与实数等价核验真源（`ledger.mjs`、`real-equivalence.mjs`），由 `node sdk/edu-skill/sync.mjs` 打包同步至 `app/assets/skills/dsh-edu/ledger.mjs` |
| `packages/` | DSH 客户端与核心 Dart 包（保留底层兼容，仅在教育外壳层收起非学习入口） |
| `runtime/edu-opt/` | 纯 JS 后端教学优化引擎：数学/推导链/口播净化硬校验 `verify.mjs`、零剧透拆卷 `split-exam.mjs`、LinUCB 上下文赌博机路由 `edu-director.mjs`、五重防刷分评估门禁 `eval-opt.mjs` 与 CLI `edu-opt-cli.mjs` |
| `runtime/` | 上游 DSH 本机运行时装配、补丁链与测试（含 `runtime/tests/dsh-edu-ledger.test.mjs`、`runtime/tests/dsh-edu-opt.test.mjs`） |
| `legacy/web-plugin/` | 早期 DSH Web 互动白板插件归档（`dsh-polypilot-edu`，MIT 许可） |
| `ASSETS.md` / `NOTICE` / `THIRD_PARTY_NOTICES.md` | 原创素材说明、上游致谢与第三方许可声明 |

## 体验群与反馈

欢迎扫码加入 **DSH-EDU QQ 体验群**，交流使用体验、获取预发布更新；提交 Bug、功能建议或课件解析/白板反馈，请直接 [提 Issue](https://github.com/PolyPilot-Lab/dsh-edu/issues/new/choose)（详见 [CONTRIBUTING.md](CONTRIBUTING.md)）。

<p align="center">
  <img src="docs/assets/edu-qq-group-qr.png" alt="DSH-EDU QQ 体验群二维码" width="220">
  <br>
  <sub>使用手机 QQ 扫码加入「DSH-EDU体验群」</sub>
</p>

## 本地开发与验证

需准备 Flutter `3.47.7`、Node `>= 20`（CI 与本机验证环境为 Node `22.24.0`）与 Python 3。运行 Flutter 组件测试前请确保 `DSH_TEST_FONT_DIR` 指向包含 `NotoSansCJK-{Light,Regular,Bold}.ttc` 的目录（Linux 默认 `/usr/share/fonts/noto-cjk`；macOS 可参考打包脚本设置 `export DSH_TEST_FONT_DIR="$HOME/Developer/dsh-test-fonts"`，未配置会因缺测试字体直接失败）。

```bash
# 1. 托管技能同步、本机防自欺账本、后端教学优化 & 五重防刷分门禁、ui-preset、l10n、离线回放页与文档卫生检查
node sdk/edu-skill/sync.mjs --check
node --test runtime/tests/dsh-edu-ledger.test.mjs runtime/tests/dsh-edu-opt.test.mjs
node runtime/edu-opt/edu-opt-cli.mjs --verify-anti-benchmax
node app/assets/skills/dsh-go-ui/check.mjs app/assets/skills/dsh-edu/ui-preset.json
python3 app/tool/l10n_merge.py --check
python3 app/tool/make_replay_viewer.py --check
node --test tooling/tests/share-landing.test.mjs
python3 tooling/check_docs_hygiene.py
python3 -m unittest tooling/test_check_docs_hygiene.py

# 2. 运行 Flutter 静态分析与跨模块 5 大支柱端到端集成测试
# macOS 示例：export DSH_TEST_FONT_DIR="$HOME/Developer/dsh-test-fonts"
cd app
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub test/edu/edu_100x_journey_test.dart

# 3. 运行全部 DSH-EDU 核心测试套件（与 .github/workflows/ci.yml 对齐）
flutter test --no-pub --concurrency=4 \
  test/edu \
  test/board \
  test/state/study_ledger_state_test.dart \
  test/state/composer_insert_test.dart \
  test/chat/edu_study_empty_state_test.dart \
  test/chat/composer_insert_flow_test.dart \
  test/chat/draft_store_test.dart \
  test/chat/edu_chat_cleanup_test.dart \
  test/drawer/edu_ledger_drawer_test.dart \
  test/settings/edge_tts_settings_test.dart \
  test/settings/privacy_edu_test.dart \
  test/shell/quick_panel_test.dart \
  test/shell/edu_shell_smoke_test.dart \
  test/shell/shell_logic_test.dart \
  test/shell/root_gate_autostart_test.dart \
  test/desktop/desktop_render_perf_test.dart \
  test/desktop/quit_agents_test.dart \
  test/speech/edge_tts_test.dart \
  test/companion/companion_voice_test.dart \
  test/companion/companion_voice_source_test.dart \
  test/companion/companion_voice_boundaries_test.dart \
  test/ui_config/schema_sync_test.dart \
  test/ui_config/edu_skill_install_test.dart \
  test/ui_config/skill_install_test.dart \
  test/arch/import_direction_test.dart \
  test/arch/social_boundary_test.dart
```

### Android 与 macOS 安装包构建说明

构建包含本机引擎的 Android `arm64` 侧载 APK 需先准备 `runtime/out/arm64-v8a` 引擎产物，再通过 `--no-companion --no-star` 跳过上游脚本对外部非 AGPL 伙伴包及求 Star 配置的校验；注意 `runtime/build-runtime.sh` 面向 `x86_64 Linux` 主机且使用 Bash 4+ 关联数组（`declare -A`），在 macOS 自带 Bash 3.2 下会直接中断。macOS Apple Silicon 桌面端可通过 `tooling/desktop/macos/build-client.sh` 一键打包并本地 ad-hoc 签名：

```bash
# Android arm64 Release APK（AGPL-3.0 纯净构建；runtime/build-runtime.sh 需在 x86_64 Linux / Bash 4+ 运行）
bash runtime/build-runtime.sh arm64-v8a
bash tooling/build-apk.sh -f arm64 --no-companion --no-star

# macOS arm64 Release 客户端（输出 dist/DSH-EDU.zip，本地 ad-hoc 签名）
bash tooling/desktop/macos/build-client.sh
```

> 启用原始完整版界面对照测试时，可传入 `--dart-define=DSH_EDU_EDITION=false`。

## 已知边界与风险提示

- **预发布与签名说明**　当前预发布版 [v0.7.0-alpha](https://github.com/PolyPilot-Lab/dsh-edu/releases/tag/v0.7.0-alpha) 需手动下载安装。升级前请备份重要学习记录，并按 `SHA256SUMS.txt` 校验安装包。Android `arm64-v8a` 包使用 **Android Debug** 签名（仅供侧载测试，不同签名的已有安装无法直接覆盖），macOS Apple Silicon 包使用本地 **ad-hoc** 签名且未经 Apple 公证（首次打开可能触发 Gatekeeper 提示）。
- **分发渠道限制**：Android 端沿用 `targetSdk = 28` 以便在本机私有目录运行内置运行时，因此仅支持侧载 APK 安装，无法直接上架 Google Play；iOS 需自签 IPA，鸿蒙需旁加载 HAP。
- DSH 引擎、资料提取、数学等价校验与学习账本在本机运行。**AI 讲解、手写批改与变式出题需要联网**，所选模型服务会收到你发送的内容，并可能按用量计费。
- **Edge TTS 依赖外部接口**：Edge TTS 依赖微软非公开 Read Aloud WebSocket 接口，需联网且可能受限流或协议调整影响；异常时会自动降级至系统内置 TTS（词级同步自动退化为比例平滑节奏）。
- **非官方声明**：DSH-EDU 为开源社区教育衍生项目，与 DeepSeek 无官方关联；AI 解题、变式出题与要点核对可能出错，考试与作业结果请以课程原文及教师要求为准。

## 致谢与开源许可

DSH-EDU 的诞生离不开以下优秀的开源项目与社区贡献者，特此致谢：

- **[DSH-Go](https://github.com/ccch1mneyyy/dsh-go)**（作者 [ccch1mneyyy](https://github.com/ccch1mneyyy)，AGPL-3.0）：提供跨平台移动端/桌面端客户端外壳、语音交互框架与本机运行时工程底座，改造前已提前知会原作者。
- **[DSH-Grind](https://github.com/SenmuuuuW/dsh-Grind)**（作者 [SenmuuuuW](https://github.com/SenmuuuuW)，MIT）：其互动白板边写边讲、圈选追问、「先猜后看」与真题复习体验为 DSH-EDU 个人学习书桌与互动教学设计带来了重要启发。
- **[DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness)**：提供底层 Agent 运行时与工具调用协议。
- **开源手写与等宽字体（SIL OFL 1.1）**：内置 **[LXGW WenKai（霞鹜文楷）](https://github.com/lxgw/LxgwWenKai)**、**[Caveat](https://github.com/googlefonts/caveat)** 与 **[JetBrains Mono](https://github.com/JetBrains/JetBrainsMono)**，完整版权与许可文本见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 与 [ASSETS.md](ASSETS.md)。

### 许可与合规说明

- 本仓库主体代码及 DSH-EDU 原创替换素材沿用 **[AGPL-3.0](LICENSE)** 开源许可；`sdk/`、`examples/` 与归档目录 `legacy/web-plugin/` 各自保留其 MIT 许可。
- 上游仓库中不在 AGPL-3.0 授权范围内的品牌名称、标识及 Deepy / 鲸娘 / 小粉鱼等素材已全部移除，替换为原创素材，详见 [ASSETS.md](ASSETS.md)、[NOTICE](NOTICE) 与 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
