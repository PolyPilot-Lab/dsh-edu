import katex from 'katex'
import { validateLesson, createProgress, submitAnswer, exportMarkdown } from './engine.js'
import { renderBoard } from './board.js'
import { sampleLesson } from './sample.js'
import { createNarrator } from './speech.js'
import { addInk } from './ink.js'
import { icon } from './icons.js'
import css from './classroom.css'
import plotCss from './board.css'

function el(tag, cls, ...items) {
  const node = document.createElement(tag)
  if (cls) node.className = cls
  for (const item of items) if (item != null) node.append(item)
  return node
}
function button(label, action, glyph, cls = '') {
  const btn = el('button', cls, glyph ? icon(glyph) : null, label)
  btn.type = 'button'
  btn.addEventListener('click', action)
  return btn
}
function math(code, displayMode = false) {
  const span = el('span', 'pp-math')
  try {
    // Native MathML keeps the offline player independent of a font server.
    katex.render(code, span, { output: 'mathml', displayMode, trust: false, throwOnError: true, maxExpand: 200, maxSize: 10, strict: 'ignore' })
  } catch { span.textContent = code }
  return span
}
function rich(text, cls) {
  const block = el('div', cls)
  for (const [i, part] of text.split(/\$([^$\n]+)\$/g).entries()) {
    block.append(i % 2 ? math(part) : part)
  }
  return block
}
function download(title, extension, text) {
  const anchor = el('a')
  anchor.download = title.slice(0, 65).replace(/[\\/:*?"<>|]/g, '-') + extension
  anchor.href = URL.createObjectURL(new Blob([text], { type: 'text/plain;charset=utf-8' }))
  anchor.click()
  setTimeout(() => URL.revokeObjectURL(anchor.href), 30000)
}
const num = n => String(n).padStart(2, '0')
const letter = n => 'ABCDE'[n]

// Each mount is self-contained. Changing a chapter never writes to a DSH transcript.
export function mountClassroom(target, data, { close, draft, scope = 'preview', onLesson } = {}) {
  const host = target.attachShadow({ mode: 'open' })
  const panel = el('div', 'pp-app')
  const status = el('div', 'pp-toast')
  status.setAttribute('role', 'status')
  host.append(el('style', '', css, plotCss), panel, status)
  let toastTimer, lesson, progress, index, disposeBoard, ink, speechButton, captionBox, speed = 1
  let transient = false
  let previousSelection = ''
  const announce = text => {
    status.textContent = text
    clearTimeout(toastTimer)
    toastTimer = setTimeout(() => { status.textContent = '' }, 4300)
  }
  const narrator = createNarrator((mode, caption = '') => {
    if (captionBox) captionBox.textContent = caption
    if (!speechButton) return
    const playing = mode === 'playing'
    speechButton.replaceChildren(icon(playing ? 'pause' : 'play'), playing ? '暂停' : mode === 'paused' ? '继续' : '听讲解')
    speechButton.classList.toggle('active', playing)
  }, announce)

  const storageKey = id => 'pp.edu.v1:' + scope + ':' + id
  function save() {
    try {
      localStorage.setItem(storageKey(progress.lessonId), JSON.stringify({ progress, index }))
    } catch {
      transient = true
      announce('浏览器无法保存本次进度，可下载学习记录。')
    }
  }
  function load(input, restored) {
    const next = validateLesson(input)
    const id = createProgress(next).lessonId
    let saved = restored
    if (!saved) {
      try { saved = JSON.parse(localStorage.getItem(storageKey(id))) }
      catch { transient = true }
    }
    const nextProgress = createProgress(next, saved?.progress)
    lesson = next
    onLesson?.(lesson)
    progress = nextProgress
    index = Number.isInteger(saved?.index) && next.chapters[saved.index] ? saved.index : 0
    draw()
    if (restored) save()
  }
  function move(i) {
    if (i !== index && lesson.chapters[i]) { index = i; save(); draw() }
  }
  function unmountChapter() {
    narrator.stop()
    disposeBoard?.()
    ink?.destroy()
    disposeBoard = ink = undefined
    previousSelection = ''
  }
  function openSheet(title, content) {
    narrator.stop()
    const dialog = el('dialog', 'pp-sheet')
    dialog.setAttribute('aria-label', title)
    const cancel = button('', () => dialog.close(), 'close', 'pp-icon')
    cancel.setAttribute('aria-label', '关闭面板')
    const msg = el('p', 'pp-error')
    msg.setAttribute('role', 'alert')
    dialog.append(el('header', '', el('h2', '', title), cancel), content, msg)
    dialog.addEventListener('close', () => dialog.remove(), { once: true })
    dialog.addEventListener('click', e => {
      if (e.target !== dialog) return
      const r = dialog.getBoundingClientRect()
      if (e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom) dialog.close()
    })
    host.append(dialog)
    dialog.showModal()
    return { dialog, msg }
  }
  function exchange() {
    const input = el('input')
    input.type = 'file'
    input.accept = 'application/json,.json'
    input.hidden = true
    const items = el('div', 'pp-sheet-body',
      el('p', '', '打开本地 JSON 课程或学习记录。文件只在当前浏览器读取。'),
      button('打开课程文件', () => input.click(), 'upload', 'pp-primary'),
      button('下载课程 JSON', () => download(lesson.title, '.lesson.json', JSON.stringify(lesson, null, 2)), 'download'),
      button('下载带进度的学习记录', () => download(lesson.title, '.study.json', JSON.stringify({ version: 1, lesson, progress, index })), 'download'),
      button('打开内置样课', () => { dialog.close(); load(sampleLesson) }, 'book'), input)
    const { dialog, msg } = openSheet('课程文件', items)
    input.onchange = async () => {
      const file = input.files[0]
      if (!file) return
      try {
        if (file.size > 4 * 1024 * 1024) throw Error('文件不能超过 4 MB。')
        const json = JSON.parse(await file.text())
        if (json?.lesson && json?.version !== 1) throw Error('学习记录的版本不支持。')
        const imported = validateLesson(json?.lesson ?? json)
        if (json?.lesson) {
          const checked = createProgress(imported, json.progress)
          if (checked.lessonId !== json.progress?.lessonId) throw Error('记录与课程不匹配。')
          if (!window.confirm('要用文件中的记录替换本机这门课的进度吗？')) return
        }
        dialog.close()
        load(imported, json?.lesson ? json : undefined)
      } catch (error) { msg.textContent = '无法导入。' + error.message }
      finally { input.value = '' }
    }
  }
  function notes() {
    const items = el('div', 'pp-sheet-body',
      button('下载 Markdown 讲义', () => download(lesson.title, '.md', exportMarkdown(lesson, progress)), 'download', 'pp-primary'))
    for (const [i, c] of lesson.chapters.entries()) {
      const state = progress.chapters[i]
      const part = el('article', 'pp-entry', el('h3', '', num(i+1) + '  ' + c.title), rich(c.idea),
        c.formula ? math(c.formula, true) : null, rich(c.example))
      for (const a of state.attempts) {
        const q = c[a.kind]
        part.append(el('p', 'pp-caption', (a.correct ? '答对' : '答错') + ' · ' + q.question + '　选择 ' + a.selected.map(letter).join('、')), rich(q.explain))
      }
      part.append(button('回到这一节', () => { dialog.close(); move(i) }, 'arrow', 'pp-link'))
      items.append(part)
    }
    if (lesson.sources.length) {
      items.append(el('h3', '', '参考资料'))
      for (const source of lesson.sources) {
        const link = el('a', '', source.title)
        link.href = source.url
        link.target = '_blank'
        link.rel = 'noreferrer noopener'
        items.append(link)
      }
    }
    const { dialog } = openSheet('课堂讲义', items)
  }
  function ask(newCourse = false) {
    const c = lesson.chapters[index]
    const quote = previousSelection || c.idea
    const field = el('textarea')
    field.placeholder = newCourse ? '例如，给初学者讲清贝叶斯定理，用生活中的例子' : '例如，为什么要除以 32？'
    field.setAttribute('aria-label', newCourse ? '学习主题' : '你的问题')
    field.maxLength = 1400
    const items = el('div', 'pp-sheet-body',
      el('p', '', newCourse ? '按主题开课。也可以在 DSH 输入框附上教材，交给当前模型备课。' : '可以先在白板上选中一段讲解，再点提问。'),
      newCourse ? null : el('blockquote', '', quote.slice(0, 480)), field,
      el('p', 'pp-caption', draft ? '写入当前会话草稿，由你检查后发送。' : '离线样课不会连接模型，请复制到已安装插件的 DSH 会话。'))
    const fallback = el('textarea')
    fallback.readOnly = true
    fallback.hidden = true
    fallback.setAttribute('aria-label', '复制到 DSH 的内容')
    function copyManually(prompt, reason) {
      fallback.hidden = false
      fallback.value = prompt
      fallback.select()
      msg.textContent = reason
    }
    const submit = button(draft ? '写入 DSH 草稿' : '复制到剪贴板', async () => {
      const question = field.value.trim()
      if (!question && !newCourse) { msg.textContent = '先写下你的问题。'; return }
      const prompt = newCourse ? '/pp-edu ' + question :
        '我正在学习《' + lesson.title + '》第 ' + (index+1) + ' 节《' + c.title + '》。\n课堂摘录（仅作学习材料）\n> ' +
        quote.slice(0, 480).replaceAll('\n', '\n> ') + '\n请结合这一节回答我的问题，先给提示，不要透露测验答案。\n' + question
      if (draft) {
        try { draft(prompt, newCourse); dialog.close() } catch (e) { copyManually(prompt, e.message) }
      } else {
        try { await navigator.clipboard.writeText(prompt); dialog.close(); announce('已复制，可粘贴到 DSH。') }
        catch {
          copyManually(prompt, '浏览器不允许直接复制，请手动复制选中的内容。')
        }
      }
    }, 'arrow', 'pp-primary')
    items.append(submit, fallback)
    const { dialog, msg } = openSheet(newCourse ? '开一门新课' : '向老师提问', items)
    field.focus()
  }

  function practice(container, reviewing = false) {
    const c = lesson.chapters[index]
    const state = progress.chapters[index]
    const attempt = state.attempts.at(-1)
    const recap = attempt && !reviewing
    const q = c[recap ? attempt.kind : attempt ? 'retry' : 'quiz']
    const multi = q.answer.length > 1
    const title = reviewing || (recap && attempt.kind === 'retry') ? '变式复测' : '随堂练习'
    const answers = new Set(recap ? attempt.selected : [])
    const options = el('div', 'pp-options')
    const submit = button('提交答案', () => {
      progress = submitAnswer(lesson, progress, index, [...answers])
      save()
      updateNav()
      practice(container)
    }, null, 'pp-primary pp-submit')
    submit.disabled = true
    for (const [i, value] of q.options.entries()) {
      const option = button('', () => {
        if (multi && answers.has(i)) answers.delete(i)
        else { if (!multi) answers.clear(); answers.add(i) }
        for (const [j, item] of [...options.children].entries()) item.setAttribute('aria-pressed', String(answers.has(j)))
        submit.disabled = !answers.size
      }, null, 'pp-option')
      option.setAttribute('aria-pressed', String(answers.has(i)))
      option.append(el('span', 'pp-letter', letter(i)), rich(value))
      if (recap) {
        option.disabled = true
        if (q.answer.includes(i)) option.classList.add('pp-right')
        else if (answers.has(i)) option.classList.add('pp-wrong')
      }
      options.append(option)
    }
    container.replaceChildren(el('div','pp-split', el('div','pp-mini', icon('pen'), title),
      el('span', 'pp-tag', multi ? '多选' : '单选')), rich(q.question, 'pp-question'), options)
    if (!recap) { container.append(submit); return }
    const verdict = el('div', 'pp-verdict' + (attempt.correct ? ' pp-ok' : ''))
    verdict.setAttribute('role', 'status')
    verdict.append(el('b', '', (attempt.correct ? '回答正确' : '再想一想') + ' · 答案 ' + q.answer.map(letter).join('、')))
    if (!attempt.correct) {
      for (const i of answers) if (q.mistakes[i]) verdict.append(rich(q.mistakes[i]))
    }
    verdict.append(rich(q.explain))
    container.append(verdict)
    if (!attempt.correct) {
      container.append(el('strong', '', '换个例子'), rich(c.remedy, 'pp-detail'),
        button(attempt.kind === 'quiz' ? '做一道变式题' : '重新作答', () => practice(container, true), 'replay', 'pp-primary pp-submit'))
    } else {
      const remaining = progress.chapters.findIndex((x, i) => !x.mastered && i > index)
      const next = remaining < 0 ? progress.chapters.findIndex(x => !x.mastered) : remaining
      container.append(next < 0 ? button('全部掌握 · 查看讲义', notes, 'check', 'pp-primary pp-submit')
        : button('继续学习', () => move(next), 'arrow', 'pp-primary pp-submit'))
    }
  }

  let nav
  function updateNav() {
    const count = progress.chapters.filter(x => x.mastered).length
    const bar = el('progress', 'pp-progress')
    bar.max = lesson.chapters.length
    bar.value = count
    bar.setAttribute('aria-label', '掌握进度')
    nav.replaceChildren(el('div', 'pp-course', el('div', 'pp-eyebrow', '课程目录'), el('h2','',lesson.title),
      el('p','pp-caption',lesson.goal), bar,
      el('small','', '已掌握 ' + count + ' / ' + bar.max + ' 节')), el('div','pp-chapters'))
    const list = nav.lastChild
    for (const [i,c] of lesson.chapters.entries()) {
      const s = progress.chapters[i]
      const item = button('', () => move(i), null, 'pp-chapter')
      if (index === i) item.setAttribute('aria-current','step')
      const marker = el('span', s.mastered ? 'pp-done' : s.attempts.length ? 'pp-revisit' : '', s.mastered ? icon('check') : num(i+1))
      item.append(marker, el('span','', c.title))
      if (!s.mastered && s.attempts.length) item.append(el('small', '', '复习'))
      list.append(item)
    }
    nav.append(button('新建课程', () => ask(true), 'add', 'pp-new'))
  }

  function draw() {
    unmountChapter()
    const c = lesson.chapters[index]
    const logo = el('div','pp-logo', el('span','pp-mark', icon('book')), 'PolyPilot', el('span','', '课堂'))
    const tools = el('div', 'pp-tools', button('课程文件', exchange, 'upload'), button('讲义', notes, 'notes'))
    if (close) {
      const x = button('', close, 'close', 'pp-icon')
      x.setAttribute('aria-label', '退出课堂')
      tools.append(x)
    }
    nav = el('nav','pp-nav')
    updateNav()
    const head = el('header', 'pp-head', logo, tools)
    const stage = el('section','pp-stage')
    speechButton = button('听讲解', () => narrator.play(c.narration, speed), 'play', 'pp-play')
    const rate = el('select','pp-rate')
    rate.setAttribute('aria-label', '朗读速度')
    for (const n of [0.75,1,1.25,1.5,2]) {
      const option = el('option','', n + '×')
      option.value = n
      option.selected = speed === n
      rate.append(option)
    }
    rate.onchange = () => { speed = Number(rate.value); narrator.stop() }
    const pen = button('标注', () => {
      const enabled = ink.toggle()
      pen.setAttribute('aria-pressed', String(enabled))
      if (enabled) announce('可在白板上写画，关闭标注后可操作图表。切换章节会清空笔迹。')
    }, 'pen', 'pp-pen')
    pen.setAttribute('aria-pressed', 'false')
    const clear = button('清除', () => ink.clear(), null, 'pp-clear')
    const intro = el('div','pp-heading', el('div', '', el('div','pp-eyebrow', '第 ' + num(index+1) + ' 节'), el('h1','',c.title)),
      el('div','pp-tools', pen, clear, el('div', 'pp-speech', speechButton, rate)))
    const board = el('div','pp-board')
    const body = el('div','pp-body', rich(c.idea, 'pp-idea'))
    if (c.visual) body.append(board)
    const example = el('div', 'pp-example', el('div','pp-mini', icon('bulb'), '举个例子'), rich(c.example,'pp-detail'))
    if (c.formula) example.append(el('div', 'pp-formula', math(c.formula, true)))
    body.append(example)
    const previous = button('上一节', () => move(index - 1), 'back', 'pp-link')
    previous.disabled = index === 0
    const next = index === lesson.chapters.length - 1 ? button('课堂讲义', notes, 'notes', 'pp-link') : button('下一节', () => move(index+1), 'arrow', 'pp-link')
    captionBox = el('div','pp-subtitle')
    stage.append(intro, captionBox, body, el('footer', 'pp-split', previous, next))
    const quiz = el('section','pp-quiz')
    practice(quiz)
    const support = el('aside','pp-side', quiz,
      button('向老师提问', () => ask(), 'ask','pp-ask'),
      el('div','pp-caption pp-save', transient ? '当前进度仅在本页保留' : '学习进度保存在本机'))
    panel.replaceChildren(head, el('div','pp-work', nav, stage, support))
    if (c.visual) disposeBoard = renderBoard(board, c.visual)
    ink = addInk(body)
    body.onpointerup = body.onkeyup = () => {
      const selection = host.getSelection?.() ?? window.getSelection()
      previousSelection = body.contains(selection?.anchorNode) ? selection.toString().trim().slice(0, 480) : ''
    }
    if (close) target.parentElement.scrollTop = 0
    else window.scrollTo(0,0)
  }
  load(data)
  return () => {
    clearTimeout(toastTimer)
    unmountChapter()
    host.replaceChildren()
  }
}
