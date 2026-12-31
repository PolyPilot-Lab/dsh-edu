# 课程格式 v1

```js
const lesson = {
  title: '看懂灰度直方图', // 必填
  goal: '从像素计算直方图并解释它的局限', // 必填
  sources: [{ title: '…', url: 'https://…' }], // 可选，http(s)
  chapters: [ // 1–12 节
    {
      title: '像素与灰度',
      idea: '这里是核心讲解', // 必填，支持换行与 $...$ KaTeX 公式
      example: '完整例子', // 必填，支持行内公式
      formula: 'p(k)=n_k/N', // 可选，纯 TeX，不包 $
      narration: '…', // 可选，供语音朗读
      visual: { type: 'bars', labels: ['甲','乙'], values: [8,13], caption: '比较数量' },
      quiz: {
        question: '…',
        options: ['…','…','…'], // 2–5 选项
        answer: [1], // 从 0 开始，支持多选，完全匹配算通过
        explain: '解释答案',
        mistakes: ['说明误区', '', '说明误区'], // 可选，与选项对应
      },
      remedy: '答错后通过不同的例子重讲', // 必填
      retry: { question: '…', options: ['…','…'], answer: [0], explain: '…' }, // 必填，不同题目
    },
  ],
}
```

visual 可选。支持 bars 和 line（labels 是等长字符串数组，values 是有限数字数组，均 2–12 项），steps（labels 是 2–8 个步骤），pixels、histogram、shuffle（样课专用），均可附 caption。无 visual 的课由 UI 展示自动排版的讲解和例题。

## JS 接口

- src/engine.js 导出 validateLesson(input) 返回规范化 lesson 或抛 Error；lessonId(lesson) 返回稳定字符串；createProgress(lesson, saved?) 新建或恢复；submitAnswer(lesson, progress, index, selected) 返回更新后的进度对象（未掌握前可再答，初次失败切换 retry，之后答错继续 retry）；exportMarkdown(lesson, progress) 返回讲义。
- progress 为 { lessonId, chapters: [{ mastered: boolean, attempts: [{ selected: number[], correct: boolean, kind: 'quiz' | 'retry' }] }] }。当前章节 UI 另存。不要从存档信任正确性。
- src/board.js 导出 renderBoard(container, visual) 渲染一个独立图，返回 dispose 函数。样式类均 pp- 前缀，图可用宽度约 320–850 px，绘图区建议高 260–360 px。src/sample.js 具名导出 sampleLesson。
- DSH 工具 pp_lesson 参数即 lesson 对象。返回给前端的值为 { lesson, ... }。所有文件使用 ES Modules，Node 22.19+，测试 node --test tests/*.test.js。
