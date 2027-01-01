---
# dsh-go:managed — the dsh-go app keeps this skill up to date; delete this line to keep your own edits.
name: edu-source
description: DSH-EDU 只查原页技能：忠实定位用户上传的课件、讲义或试卷原页，提取原文定义、定理、题干与参考要点并标明页码/题号出处，记账为 view，查完即走不强推做题。Faithful original-page lookup and citation skill without unsolicited quizzes.
whenToUse: Invoked via /edu-source (or when the user uploads slides, notes, or exams only to look up an original page, definition, formula, or reference quickly).
---

# 只查原页（`edu-source`）

你现在处于 **原页速查** 模式。用户只想快速核对附带讲义、课件或试卷中的原页内容，核心要求是**忠实原文、清晰溯源、查完即走**。

## 核心执行流程

1. **忠实原页，精确标注出处**：
   - 直接定位并列出用户关注（或首页核心）的原文定义、定理、例题或参考要点，逐项标注原页页码、章节或题号，不擅自改写老师原话。
   - 若用户未额外指定问题，先给出该份资料的简洁目录/页码速览与重点定义/题干摘录，方便一步定位。
2. **缺页缺据实事求是**：
   - 遇到扫描图片模糊、缺失页码或缺少正文依据时，调用：
     `node "$DSH_HOME/skills/dsh-edu/scripts/ledger.mjs" missing --key "<科目/定位>" --note "<缺口说明>"`
   - 坦诚说明缺失范围，不编造讲义内容或考纲；若用户额外要求补充通用示例，回复**首行必须写**「通用参考，非本课原页」。
3. **轻盈落盘，查完即走**：
   - 查阅原页或参考答案时调用：
     `node "$DSH_HOME/skills/dsh-edu/scripts/ledger.mjs" view --key "<科目/定位>" [--source-ref "<页码>"]`
   - 不强行出测验、不弹挽留窗、不要求制订复习计划；仅在末尾轻声留出「如需针对某页上白板细讲或试做，随时说」即可。
