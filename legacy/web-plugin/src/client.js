import { createElement as h } from 'react'
import { mountClassroom } from './classroom.js'
import { sampleLesson } from './sample.js'
import { validateLesson } from './engine.js'

export const inject = ['slots', 'sessions', 'conversation', 'uiConversation']

// Hand control back to the student's composer. Never overwrite an unsent message.
export function prepareDraft(ctx, sessionId, binding, text, newCourse = false) {
  if (!binding || ctx.sessions.binding(sessionId) !== binding) throw Error('会话已切换，请在原会话重新打开课堂。')
  const input = ctx.conversation.input.for(binding.ctx)
  const state = input.state.getSnapshot()
  if (state.phase !== 'plain' || state.draft.length || state.occurrences.length)
    throw Error('输入框忙碌或有草稿。请先处理原有内容，课堂进度已保留。')
  if (!newCourse && state.attachmentIds?.length)
    throw Error('现有附件不会附到课堂追问中。请先处理附件，或复制下方内容。')
  if (newCourse && !state.attachmentIds?.length && text.trim() === '/pp-edu')
    throw Error('请填写学习主题，或先在 DSH 里附上教材。')
  input.setDraft(text)
  return () => input.focus()
}

export function apply(ctx) {
  const lastLesson = new WeakMap()
  let dispose
  ctx.effect(() => () => dispose?.())
  const open = (sessionId, lesson) => {
    dispose?.()
    const binding = ctx.sessions.binding(sessionId)
    const dialog = document.createElement('dialog')
    dialog.setAttribute('aria-label', 'PolyPilot 课堂')
    dialog.style.cssText = 'width:min(1480px,98vw);height:94dvh;max-height:100dvh;max-width:100vw;padding:0;margin:auto;border:0;border-radius:18px;box-shadow:0 20px 80px #1522323d;background:#f5f7f7;overflow:auto'
    const target = document.createElement('div')
    dialog.append(target)
    document.body.append(dialog)
    const close = () => dialog.close()
    const unmount = mountClassroom(target, lesson ?? lastLesson.get(binding) ?? sampleLesson, {
      onLesson: course => { if (binding) lastLesson.set(binding, course) },
      close, scope: String(sessionId),
      draft: (text, newCourse) => {
        const focus = prepareDraft(ctx, sessionId, binding, text, newCourse)
        close()
        queueMicrotask(focus)
      },
    })
    const cleanup = () => {
      unmount()
      dialog.remove()
      if (cleanup === dispose) dispose = undefined
    }
    dialog.addEventListener('close', cleanup, { once: true })
    dispose = cleanup
    dialog.showModal()
  }

  function Entry({ sessionId }) {
    return h('button', {
      type: 'button', title: '打开 PolyPilot 课堂', 'aria-label': '打开 PolyPilot 课堂',
      style: { cursor: 'pointer', color: 'inherit', background: 'transparent', border: 0, padding: '4px 6px', fontSize: '13px', display: 'inline-flex', alignItems: 'center', gap: 4, whiteSpace: 'nowrap' },
      onClick: () => open(sessionId),
    }, h('svg', { width: 18, height: 18, viewBox: '0 0 24 24', fill: 'none', stroke: 'currentColor', strokeWidth: 1.8, 'aria-hidden': true },
      h('path', { d: 'M3 4q5-1 9 2 4-3 9-2v15q-5-1-9 2-4-3-9-2zM12 6v15' })), '课堂')
  }

  function LessonCard({ sessionId, phase, block, inspect }) {
    if (phase !== 'result') return h('span', { role: 'status' }, '正在准备互动课堂…')
    let lesson
    try {
      if (block.isError) throw Error()
      lesson = validateLesson(block.meta?.lesson)
    } catch {
      const reason = block.content?.find?.(item => item.type === 'text')?.text
      return h('div', null, '课程未能加载。', reason?.slice(0, 300),
        inspect && h('button', { onClick: inspect }, '查看详情'))
    }
    return lessonButton(sessionId, lesson, block.callId)
  }

  function lessonButton(sessionId, lesson, key) {
    return h('button', {
      key,
      type: 'button',
      onClick: () => open(sessionId, lesson),
      style: { background: '#f1faf7', border: '1px solid #c5e3db', borderRadius: 14, color: '#174b44', padding: '16px 20px', textAlign: 'left', display: 'grid', gap: 6, width: '100%', cursor: 'pointer', overflowWrap: 'anywhere' },
    }, h('small', null, 'PolyPilot 课堂 · ' + lesson.chapters.length + ' 节'),
    h('strong', { style: { fontSize: 18 } }, lesson.title),
    h('span', null, lesson.goal), h('b', null, '进入课堂 →'))
  }

  // The process panel auto-collapses once the assistant replies. Keep each
  // successful lesson on its own turn, including calls nested under run_code.
  function TurnLessons({ sessionId, turn, useLessonCalls }) {
    const calls = useLessonCalls(String(turn.turn))
    if (!calls?.length) return null
    const cards = []
    function visit(block) {
      if (block.kind === 'tool-result' && block.name === 'pp_lesson' && !block.isError) {
        let lesson
        try { lesson = validateLesson(block.meta?.lesson) }
        catch { return } // Diagnostics belong to the expanded tool row.
        cards.push(lessonButton(sessionId, lesson, block.callId))
      }
      for (const child of block.subCalls ?? []) visit(child)
    }
    for (const { root } of calls) visit(root)
    if (!cards.length) return null
    return h('div', {
      'data-pp-lessons': '', style: { display: 'grid', gap: 8, margin: '8px 0', minWidth: 0 },
    }, ...cards)
  }

  ctx.slots.inject('conversation.chat.turnTail', () => ctx.slots.register({
    name: 'conversation.chat.turnTail', id: 'polypilot-edu-lessons',
    inject: sessionId => {
      const binding = ctx.sessions.binding(sessionId)
      const chat = binding && ctx.uiConversation.binding(binding).target('chat')
      return {
        keyedHooks: {
          lessonCalls: turn => chat?.getSnapshot()?.nodes.turnDataSource(Number(turn), 'tool-call'),
        },
      }
    },
  }, TurnLessons))
  ctx.slots.inject('conversation.input.left', () => ctx.slots.register({
    name: 'conversation.input.left', id: 'polypilot-edu', order: 65,
  }, Entry))
  ctx.slots.inject('tool.call.toolview', () => ctx.slots.register({
    name: 'tool.call.toolview', key: 'pp_lesson',
  }, LessonCard))
}
