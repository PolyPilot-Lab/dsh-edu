import assert from 'node:assert/strict'
import test from 'node:test'
import { createProgress, exportMarkdown, lessonId, submitAnswer, validateLesson } from '../src/engine.js'

const chapter = {
  title: '等分',
  idea: '把一个整体分成 $n$ 个相同的部分。',
  example: '把 8 个橘子平均分给两人，每人 4 个。',
  formula: 'x=\\frac{8}{2}',
  visual: { type: 'bars', labels: ['小林', '小李'], values: [4, 4] },
  quiz: {
    question: '把 6 块饼干平分给两人，每人几块？',
    options: ['2 块', '3 块', '6 块'],
    answer: [1],
    explain: '两份各三块，合起来正好是六块。',
    mistakes: ['分清份数和每份的量。', '', '六块是总数。'],
  },
  remedy: '把 12 颗珠子轮流放进三个小盒里，每盒有四颗。',
  retry: {
    question: '九颗珠子平分成三份。选出正确说法。',
    options: ['每份三颗', '每份六颗', '每份的数量一样'],
    answer: [2, 0],
    explain: '三盒相等，每盒三颗。',
  },
}
const course = {
  title: '  平均分  ',
  goal: '用除法解决生活问题。',
  chapters: [chapter, { ...chapter, title: '分组', visual: null }],
  sources: [{ title: '阅读材料', url: 'https://example.com/book(1)' }],
}
const progress = () => createProgress(course)
const withChapter = changes => validateLesson({ ...course, chapters: [{ ...chapter, ...changes }] })

test('normalizes generated fields without mutating the original or retaining unknown data', () => {
  const clean = validateLesson({ ...course, html: '<img>' })
  assert.equal(clean.title, '平均分')
  assert.equal(clean.html, undefined)
  assert.equal(clean.chapters[1].visual, undefined)
  assert.equal(clean.chapters[0].narration, chapter.idea + '\n' + chapter.example)
  assert.deepEqual(clean.chapters[0].retry.mistakes, ['', '', ''])
  assert.deepEqual(clean.chapters[0].retry.answer, [0, 2])
  assert.deepEqual(clean, validateLesson(clean))
  clean.chapters[0].visual.values[0] = 9
  assert.deepEqual(chapter.visual.values, [4, 4])
  assert.deepEqual(chapter.retry.answer, [2, 0])
})

test('checks the course envelope, required chapter fields and limits', () => {
  for (const input of [null, [], {}, { ...course, title: ' ' }, { ...course, goal: 1 },
    { ...course, chapters: [] }, { ...course, chapters: Array(13).fill(chapter) },
    { ...course, chapters: Array(2) }]) {
    assert.throws(() => validateLesson(input), TypeError)
  }
  for (const field of ['idea', 'example', 'remedy', 'quiz', 'retry']) {
    assert.throws(() => withChapter({ [field]: null }), new RegExp(field))
  }
  assert.throws(() => withChapter({ title: '字'.repeat(161) }), /title/)
  assert.throws(() => withChapter({ formula: '$x$' }), /formula/)
  assert.throws(() => withChapter({ narration: '坏\u0000字符' }), /narration/)
})

test('requires unambiguous answer keys, unique options, aligned feedback and a fresh retry', () => {
  const badQuiz = fields => withChapter({ quiz: { ...chapter.quiz, ...fields } })
  for (const answer of [1, [], [1, 1], [-1], [3], [0.1], ['1'], Array(1)]) {
    assert.throws(() => badQuiz({ answer }), /quiz.answer/)
  }
  for (const options of [['一'], ['一', ' 一 '], ['一', ''], [1, 2], Array(6)]) {
    assert.throws(() => badQuiz({ options }), /quiz.options/)
  }
  assert.throws(() => badQuiz({ mistakes: ['一'] }), /mistakes/)
  assert.throws(() => withChapter({ retry: { ...chapter.retry,
    question: chapter.quiz.question.replace('？', ' ?') } }), /新题/)
})

test('validates chart count, shape and numeric data before rendering', () => {
  for (const visual of [{ type: 'html' }, { type: 'steps', labels: ['甲'] },
    { type: 'steps', labels: Array(9).fill('甲') },
    ...[[1], [2, 3, 4], [1, NaN], [1, Infinity], [1, '2']]
      .map(values => ({ type: 'line', labels: ['甲', '乙'], values }))]) {
    assert.throws(() => withChapter({ visual }), /visual/)
  }
  for (const type of ['steps', 'line', 'bars', 'histogram', 'pixels', 'shuffle']) {
    assert.equal(withChapter({ visual: { ...chapter.visual, type } }).chapters[0].visual.type, type)
  }
})

test('accepts only HTTP(S) sources without embedded credentials', () => {
  for (const url of ['file:///tmp', '/x', 'data:text/plain,x', 'https://a:b@host',
    'javascript:alert(1)', 'https:///unknown', 'https://a\nb', 'http://.x:99999']) {
    assert.throws(() => validateLesson({ ...course, sources: [{ title: '来源', url }] }), /url/)
  }
  assert.equal(validateLesson({ ...course, sources: [{ title: '文档', url: 'http://example.com' }] })
    .sources[0].url, 'http://example.com/')
})

test('canonical identity is stable after normalization, reordering fields or reloading', () => {
  const copy = JSON.parse(JSON.stringify(validateLesson(course)))
  assert.equal(lessonId(copy), lessonId(course))
  assert.equal(lessonId(Object.fromEntries(Object.entries(course).reverse())), lessonId(course))
  copy.chapters[1].quiz.answer = [0]
  assert.notEqual(lessonId(copy), lessonId(course))
  const old = submitAnswer(course, progress(), 1, [1])
  assert.deepEqual(createProgress(copy, old), createProgress(copy))
  assert.throws(() => submitAnswer(copy, old, 0, [1]), /课程已变更/)
})

test('grading is immutable, chapter-scoped and final once the learner passes', () => {
  const old = progress()
  const chosen = [1]
  const updated = submitAnswer(course, old, 1, chosen)
  chosen[0] = 2
  assert.deepEqual(old, progress())
  assert.deepEqual(updated.chapters[0], old.chapters[0])
  assert.deepEqual(updated.chapters[1], { mastered: true,
    attempts: [{ kind: 'quiz', selected: [1], correct: true }] })
  assert.throws(() => submitAnswer(course, updated, 1, [2]), /已掌握/)
})

test('a failed quiz always switches to the new question, even across restarts', () => {
  const first = submitAnswer(course, progress(), 0, [0])
  const second = submitAnswer(course, first, 0, [0])
  const third = submitAnswer(course, second, 0, [2, 0, 1])
  assert.equal(first.chapters[0].mastered, false)
  assert.equal(second.chapters[0].mastered, false)
  assert.equal(third.chapters[0].mastered, false)
  const resumed = createProgress(course, JSON.parse(JSON.stringify(third)))
  assert.deepEqual(resumed, third)
  const last = submitAnswer(course, resumed, 0, [2, 0])
  assert.equal(last.chapters[0].mastered, true)
  assert.deepEqual(last.chapters[0].attempts.map(x => x.kind), ['quiz', 'retry', 'retry', 'retry'])
  assert.deepEqual(last.chapters[0].attempts.at(-1).selected, [0, 2])
})

test('invalid choices do not consume attempts or accidentally pass', () => {
  for (const index of [-1, 0.5, '1', 2]) {
    assert.throws(() => submitAnswer(course, progress(), index, [1]), /章节/)
  }
  for (const choice of [undefined, [], [1, 2], [0, 0], ['1'], [NaN], [4]]) {
    assert.throws(() => submitAnswer(course, progress(), 0, choice), TypeError)
  }
})

test('resume recalculates every result and stops at the first incoherent record', () => {
  const actual = submitAnswer(course, progress(), 0, [2])
  const unsafe = structuredClone(actual)
  const first = unsafe.chapters[0]
  first.mastered = true
  first.attempts[0].correct = true
  first.attempts.push({ kind: 'quiz', selected: [1] }, { kind: 'retry', selected: [0, 2] })
  unsafe.chapters[1] = { mastered: true, attempts: [{ kind: 'retry', selected: [0, 2] }] }
  assert.deepEqual(createProgress(course, unsafe), actual)
  for (const item of [null, false, { kind: 'retry', selected: [] }, { kind: 'retry', selected: [40] }]) {
    first.attempts[1] = item
    assert.deepEqual(createProgress(course, unsafe), actual)
  }
  assert.deepEqual(createProgress(course, { lessonId: lessonId(course), chapters: [null] }), progress())
})

test('Markdown keeps teaching material and mistake feedback, withholding unseen questions', () => {
  const fresh = exportMarkdown(course, progress())
  assert.match(fresh, /已掌握 0\/2/)
  assert.ok(fresh.includes('$$\n' + chapter.formula + '\n$$'))
  assert.ok(fresh.includes('小林：4'))
  assert.ok(fresh.includes('[阅读材料](<https://example.com/book(1)>)'))
  assert.ok(!fresh.includes(chapter.quiz.explain))
  const wrong = submitAnswer(course, progress(), 0, [0])
  const notes = exportMarkdown(course, wrong)
  assert.ok(notes.includes(chapter.quiz.mistakes[0]))
  assert.ok(!notes.includes(chapter.quiz.mistakes[2]))
  assert.ok(notes.includes(chapter.remedy))
  assert.ok(!notes.includes(chapter.retry.question))
  const passed = exportMarkdown(course, submitAnswer(course, wrong, 0, [2, 0]))
  assert.ok(passed.includes(chapter.retry.explain))
  assert.match(passed, /已掌握 1\/2/)
})

test('Markdown treats HTML and external image markup in lesson text as prose', () => {
  const notes = exportMarkdown({ ...course,
    chapters: [{ ...chapter, formula: '<iframe src=x></iframe>' }],
    goal: '<img src=x> ![x](https://example.com/a) $x_i$ 和 $x_i < x_j$' })
  assert.ok(!notes.includes('<img'))
  assert.ok(!notes.includes('<iframe'))
  assert.ok(!notes.includes('![x]'))
  assert.ok(notes.includes('$x_i$'))
  assert.ok(notes.includes('$x_i \\lt{} x_j$'))
})
