// The host, browser and offline player share this boundary for generated lessons.
function check(ok, message) {
  if (!ok) throw new TypeError(message)
}

function record(value, path) {
  check(value !== null && typeof value === 'object' && !Array.isArray(value), path + ' 必须是对象')
}

function list(value, path, min, max) {
  const count = min === max ? min : min + '–' + max
  check(Array.isArray(value) && value.length >= min && value.length <= max,
    path + ' 必须是含 ' + count + ' 项的数组')
  return Array.from(value)
}

function text(value, path, limit, optional = false) {
  if (optional && value == null) return ''
  check(typeof value === 'string', path + ' 必须是文本')
  const result = value.replace(/\r\n?/g, '\n').trim().normalize('NFC')
  check(optional || result.length > 0, path + ' 不能为空')
  check(!/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/.test(result), path + ' 含有非法控制字符')
  check(result.length <= limit, path + ' 不能超过 ' + limit + ' 字')
  return result
}

function indices(value, size, path) {
  const choices = list(value, path, 1, size)
  check(choices.every(i => Number.isInteger(i) && i >= 0 && i < size),
    path + ' 只接受从 0 到 ' + (size - 1) + ' 的整数选项编号')
  check(new Set(choices).size === choices.length, path + ' 有重复选项')
  return choices.sort((a, b) => a - b)
}

function question(input, path) {
  record(input, path)
  const options = list(input.options, path + '.options', 2, 5)
    .map((option, i) => text(option, path + '.options[' + i + ']', 500))
  check(new Set(options).size === options.length, path + '.options 有重复选项')
  const mistakes = input.mistakes == null
    ? options.map(() => '')
    : list(input.mistakes, path + '.mistakes', options.length, options.length)
        .map((item, i) => text(item, path + '.mistakes[' + i + ']', 1000, true))
  return {
    question: text(input.question, path + '.question', 1000),
    options,
    answer: indices(input.answer, options.length, path + '.answer'),
    explain: text(input.explain, path + '.explain', 4000),
    mistakes,
  }
}

function visual(input, path) {
  record(input, path)
  const { type } = input
  check(['bars', 'line', 'steps', 'pixels', 'histogram', 'shuffle'].includes(type),
    path + '.type 须为 bars、line、steps、pixels、histogram 或 shuffle')
  const result = { type, caption: text(input.caption, path + '.caption', 500, true) }
  if (['bars', 'line', 'steps'].includes(type)) {
    result.labels = list(input.labels, path + '.labels', 2, type === 'steps' ? 8 : 12)
      .map((label, i) => text(label, path + '.labels[' + i + ']', 100))
    if (type !== 'steps') {
      const n = result.labels.length
      result.values = list(input.values, path + '.values', n, n)
      check(result.values.every(Number.isFinite), path + '.values 只接受有限数字')
    }
  }
  return result
}

function source(input, index) {
  const path = 'sources[' + index + ']'
  record(input, path)
  const title = text(input.title, path + '.title', 160)
  const raw = text(input.url, path + '.url', 2048)
  let url
  try {
    if (/^https?:\/\/[^/\s\\]/i.test(raw) && !/[\s\\]/.test(raw)) url = new URL(raw)
  } catch { /* Report the field along with other URL errors below. */ }
  check(url && !url.username && !url.password && url.href.length <= 2048,
    path + '.url 需要不含账号密码的有效 HTTP(S) 网址，最长 2048 字')
  return { title, url: url.href }
}

function chapter(input, index) {
  const path = 'chapters[' + index + ']'
  record(input, path)
  const title = text(input.title, path + '.title', 160)
  const idea = text(input.idea, path + '.idea', 4000)
  const example = text(input.example, path + '.example', 4000)
  const formula = text(input.formula, path + '.formula', 1000, true)
  check(!formula.startsWith('$') && !formula.endsWith('$'), path + '.formula 请用纯 TeX，不加 $ 定界符')
  const narration = text(input.narration, path + '.narration', 8001, true) || idea + '\n' + example
  const quiz = question(input.quiz, path + '.quiz')
  const retry = question(input.retry, path + '.retry')
  const stem = q => q.question.replace(/\s/g, '').replace(/[？?！!。.]+$/g, '')
  check(stem(quiz) !== stem(retry), path + '.retry 请换一道考查同一知识点的新题')
  return {
    title, idea, example, formula, narration,
    ...(input.visual == null ? {} : { visual: visual(input.visual, path + '.visual') }),
    quiz, remedy: text(input.remedy, path + '.remedy', 4000), retry,
  }
}

export function validateLesson(input) {
  record(input, '课程')
  return {
    title: text(input.title, 'title', 160),
    goal: text(input.goal, 'goal', 1000),
    sources: list(input.sources ?? [], 'sources', 0, 12).map(source),
    chapters: list(input.chapters, 'chapters', 1, 12).map(chapter),
  }
}

// A deterministic cache key over canonical fields, including both answer keys.
function cacheKey(lesson) {
  const body = JSON.stringify(lesson)
  let a = 0x811c9dc5, b = 5381
  for (let i = 0; i < body.length; i++) {
    const c = body.charCodeAt(i)
    a = Math.imul(a ^ c, 16777619)
    b = Math.imul(b, 33) ^ c
  }
  return 'pp1-' + (a >>> 0).toString(36) + '-' + (b >>> 0).toString(36)
}

export function lessonId(lesson) {
  return cacheKey(validateLesson(lesson))
}

function grade(chapter, state, selected) {
  const kind = state.attempts.length ? 'retry' : 'quiz'
  const { options, answer } = chapter[kind]
  const choices = indices(selected, options.length, '作答')
  check(answer.length > 1 || choices.length === 1, '单选题只能选择一项')
  const correct = choices.length === answer.length && answer.every((n, i) => choices[i] === n)
  state.attempts.push({ kind, selected: choices, correct })
  state.mastered = correct
}

function restore(lesson, saved) {
  const lessonId = cacheKey(lesson)
  const history = saved?.lessonId === lessonId && Array.isArray(saved.chapters) ? saved.chapters : []
  const chapters = lesson.chapters.map((chapter, i) => {
    const state = { mastered: false, attempts: [] }
    const attempts = history[i]?.attempts
    if (!Array.isArray(attempts)) return state
    // Only replay a coherent prefix. Never trust saved scores or completion flags.
    for (const entry of attempts) {
      if (state.mastered || entry?.kind !== (state.attempts.length ? 'retry' : 'quiz')) break
      try {
        grade(chapter, state, entry.selected)
      } catch {
        break
      }
    }
    return state
  })
  return { lessonId, chapters }
}

export function createProgress(lesson, saved) {
  return restore(validateLesson(lesson), saved)
}

export function submitAnswer(lesson, progress, index, selected) {
  const course = validateLesson(lesson)
  const next = restore(course, progress)
  check(progress?.lessonId === next.lessonId, '课程已变更，请重新打开课程')
  check(Number.isInteger(index) && index >= 0 && index < course.chapters.length, '章节编号无效')
  check(!next.chapters[index].mastered, '本节已掌握，无需重复提交')
  grade(course.chapters[index], next.chapters[index], selected)
  return next
}

// Some Markdown readers allow raw HTML or do not support math. Render markup
// inside a formula as literal code instead of letting it escape the math block.
function math(value, block = false) {
  if (/\$\$|!\[|\]\s*[(\[]|`|\\(?:href|url|includegraphics|html)/i.test(value)) {
    return block ? value.replace(/^/gm, '    ') : escapeText(value)
  }
  const body = value.replace(/</g, '\\lt{}').replace(/>/g, '\\gt{}')
  return block ? '$$\n' + body + '\n$$' : body
}

function escapeText(text) {
  return text.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
    .replace(/([\\`*_{}\[\]#!|~])/g, '\\$1')
}

function prose(value) {
  return value.split(/(\$[^$\n]+\$)/g)
    .map((piece, i) => i % 2 ? math(piece) : escapeText(piece)).join('')
}

function appendVisual(lines, figure) {
  if (!figure) return
  if (figure.caption) lines.push(prose(figure.caption))
  if (figure.type === 'steps') {
    lines.push(figure.labels.map(prose).join(' → '))
  } else if (figure.values) {
    lines.push(figure.labels.map((name, i) => '- ' + prose(name) + '：' + figure.values[i]).join('\n'))
  }
}

function appendReview(lines, section, attempts) {
  if (!attempts.length) return
  lines.push('### 答题回顾')
  for (const kind of ['quiz', 'retry']) {
    const records = attempts.filter(a => a.kind === kind)
    if (!records.length) continue
    const q = section[kind]
    lines.push('**' + (kind === 'quiz' ? '初测' : '复测') + '** ' + prose(q.question))
    const mistakes = new Set()
    for (const { selected, correct } of records) {
      const choices = selected.map(i => prose(q.options[i])).join('、')
      lines.push('我的选择：' + choices + '（' + (correct ? '正确' : '未通过') + '）')
      for (const i of selected) {
        if (!q.answer.includes(i) && q.mistakes[i]) mistakes.add(q.mistakes[i])
      }
    }
    for (const message of mistakes) lines.push('容易混淆：' + prose(message))
    lines.push('解析：' + prose(q.explain))
    if (kind === 'quiz' && !records[0].correct) lines.push('换个例子：' + prose(section.remedy))
  }
}

export function exportMarkdown(lesson, progress) {
  const course = validateLesson(lesson)
  const { chapters } = restore(course, progress)
  const count = chapters.filter(c => c.mastered).length
  const lines = ['# ' + prose(course.title), '学习目标：' + prose(course.goal),
    '已掌握 ' + count + '/' + chapters.length + ' 节']
  course.chapters.forEach((section, i) => {
    const { mastered, attempts } = chapters[i]
    const status = mastered ? '已掌握' : attempts.length ? '待复测' : '待测验'
    lines.push('## ' + (i + 1) + '. ' + prose(section.title) + '（' + status + '）', prose(section.idea))
    if (section.formula) lines.push(math(section.formula, true))
    appendVisual(lines, section.visual)
    lines.push('### 例题', prose(section.example))
    appendReview(lines, section, attempts)
  })
  if (course.sources.length) {
    lines.push('## 参考资料', course.sources.map(({ title, url }) =>
      '- [' + prose(title) + '](<' + url + '>)').join('\n'))
  }
  return lines.join('\n\n') + '\n'
}
