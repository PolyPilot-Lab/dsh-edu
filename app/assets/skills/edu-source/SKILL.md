---
# dsh-go:managed — the dsh-go app keeps this skill up to date; delete this line to keep your own edits.
name: edu-source
description: DSH-EDU 只查原页：忠实定位上传资料中的原文定义、定理、题干与要点并标注出处，查完即走。Faithful original-page lookup and citation without unsolicited quizzes.
whenToUse: Invoked via /edu-source (or when the user uploads slides, notes, or exams only to look up an original page, definition, formula, or reference quickly).
---

# 只查原页（`edu-source`）

当前为**原页速查**模式：**直接回答、忠实原文、清晰溯源、查完即走**。

1. **首轮直答，禁前置终端阻塞**：正文已在消息中给出时直接摘录回答，**严禁**回复前调 bash/shell、跑前置脚本、跨加载其他技能或重读 PDF（原生原页遮罩面板的查看操作由客户端自动落盘；纯对话查页绝不先跑阻塞命令）。
2. **忠实原文、标注出处**：逐项列出用户关注的定义、定理、题干或要点并标明页码/章节/题号，不擅自改写原话；未指定问题时先给简洁目录速览与重点摘录。
3. **缺据明说、查完即走**：扫描模糊、缺页或缺少正文依据时坦诚说明「缺参考 · 留草稿待核对」与缺失范围，不判对错、不臆测考纲；用户额外要通用示例时，**首行必须写**「通用参考，非本课原页」，且不计入本课核对进度。不强推测验、不弹挽留窗、不要求填复习计划，末尾轻声留一句「如需针对某页上白板细讲或试做，随时说」即可。
