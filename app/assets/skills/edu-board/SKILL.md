---
# dsh-go:managed — the dsh-go app keeps this skill up to date; delete this line to keep your own edits.
name: edu-board
description: DSH-EDU 直接上白板讲：首轮直出原生 2D 白板（dsh-board）、口语旁白（say）、词级批注与内置实验，追问用 dsh-board-patch。Self-contained interactive whiteboard lecture skill.
whenToUse: Only when explicitly invoked via /edu-board, or when uploaded material requires detailed multi-lab/predict/closedBook schemas beyond AGENTS.md. For ordinary concept, derivation, or worked-example whiteboard lectures, emit a dsh-board fence directly without loading this skill first.
---

# 直接上白板讲（`edu-board`）

本技能已自包含全部白板与实验字段规范，首轮零阻塞直接开讲。

## 执行规范

1. **首轮直出 ```` ```dsh-board ````，禁前置工具调用**：
   - 白板内的提示/揭晓/闭卷复测由客户端原生自动落盘，**严禁**开讲前调 bash/shell、跑前置记账脚本、跨加载其他技能或重读已给题干的 PDF；**严禁**创建 `board.html`/HTML 文件，**严禁为查白板字段规范而运行终端 `grep` 或本机命令**。
   - 1–2 句开场后直接输出单个 ```` ```dsh-board ```` JSON：单栏流式优先用根数组 `{"id":"...","title":"...","subject":"...","reveal":"step","steps":[...]}` 先闭合简短 `steps[0]`（`id`/`title`/`body`/`say`）供客户端预览；多栏板书改用 `"columns":[...]`（**根级 `steps` 与 `columns` 二选一，勿同对象混用**），按「直觉 → 关键拆分 → 推导 → 易错/复测」展开。
2. **纯口语 `say` 与词级 `cues`**：
   - 每步配 25–65 字纯口语 `say`（**禁 `$...$` 与 LaTeX 反斜杠**，`formula` 仅写纯数学 LaTeX，**勿在 `\text{}` 内写中文**）。
   - 关键步配 1–2 条 `cues`：`{"kind":"laser|circle|underline|arrow|focus|clear","target":"formula|lab|card","atPhrase":"取自say的2-8字原话","note":"<=12字","color":"red|amber|blue|green"}`。
3. **内置实验 `lab`、`predict`、`closedBook` 速查（可选字段可省略）**：
   - **`signal_wave`**：
     - 傅里叶：`{"type":"signal_wave","mode":"fourier","waveform":"square","harmonics":5}`（`waveform`: `"square"`|`"sawtooth"`|`"triangle"`，`harmonics`: `1..15`）
     - 采样：`{"type":"signal_wave","mode":"sampling","fSignal":2,"fSample":3}`（`fSignal`: `0.5..8`，`fSample`: `1..20`）
     - 卷积：`{"type":"signal_wave","mode":"convolution","kernelA":"rect","kernelB":"tri","initialShift":0}`（`"rect"`|`"tri"`|`"exp"`，`initialShift`: `-4..4`）
   - **`expr_calculus`**：`{"type":"expr_calculus","mode":"tangent","expr":"x^2","at":1}`（`mode`: `"tangent"`|`"integral"`|`"taylor"`；按需传 `at` / `lower`,`upper`,`divisions` / `order` `1..6`）。
   - **`matrix_steps`**：`{"type":"matrix_steps","matrix":[[1,2,3],[2,5,8]],"augmented":true}`（2–3 行×2–4 列，可选 `augmented: true` 或 `rhs`）。
   - **`probability_area`**：
     - 贝叶斯：`{"type":"probability_area","mode":"bayes","pA":0.3,"pBGivenA":0.9,"pBGivenNotA":0.15}`
     - 分布：`{"type":"probability_area","mode":"distribution","distribution":"normal","mean":0,"stdDev":1,"intervalLow":-1,"intervalHigh":1}`（`"normal"`|`"binomial"`[`n`,`p`]|`"poisson"`[`lambda`]）
   - **`predict`**：`{"prompt":"问题","options":["A","B","C"],"answerIndex":1,"explanation":"解释"}`。
   - **`closedBook`**：`{"kind":"check","closedBook":{"stem":"题干","kind":"choice","options":["选项A","选项B","选项C"],"correctOptionIndex":1,"hint":"一步提示"}}`。选择题 2–6 项（`correctOptionIndex` 从 0 起），计算题 `"kind":"calculation"`+`"expectedAnswer":"..."`，论述题 `"kind":"essay"`+`"referencePoints":"要点1；要点2"`（字符串）。查看提示后不计「独立过」，论述题仅自评。**不要在可见板书或旁白中透露复测答案。**
4. **增量分支与自由节奏**：
   - 针对某步追问时优先输出 ```` ```dsh-board-patch ````（`op`: `branch_from` / `append_step` / `update_step`），保留原有板书与手写笔迹；实时语音批注用 ```` ```dsh-board-cue ````（切主题先发 `{"kind":"clear"}`）。
   - 随时配合换题、换科或停止，不强推复习计划；讲透后可仅附 1 个可选按钮「无提示换新题」。
