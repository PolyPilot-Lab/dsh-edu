import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import test from 'node:test'
import { runInNewContext } from 'node:vm'
import { sampleLesson } from '../src/sample.js'

// Exercise exactly the single browser factory distributed in the plugin tarball.
const asset = await readFile(new URL('../lib/client.js', import.meta.url), 'utf8')
const pkg = JSON.parse(await readFile(new URL('../package.json', import.meta.url), 'utf8'))
const registrations = []
const window = { __ModuleLoader__: { load: entry => registrations.push(entry) } }
runInNewContext(asset, { window, URL }, { filename: 'lib/client.js' })
const client = registrations[0].factory(name => {
  assert.equal(name, 'react')
  return { createElement: (type, props, ...children) => ({ type, props, children }) }
})

function mount(t, services = {}) {
  const slots = new Map()
  const ctx = {
    ...services,
    effect: fn => t.after(fn()),
    slots: {
      inject(name, register) {
        register()
        assert.ok(slots.has(name))
      },
      register(spec, render) {
        assert.ok(!slots.has(spec.name))
        slots.set(spec.name, { spec, render })
      },
    },
  }
  client.apply(ctx)
  return slots
}

const text = node => typeof node === 'string' ? node : node?.children?.map(text).join('') ?? ''

test('the packaged client registers the DSH composer entry and keyed lesson renderer', t => {
  assert.equal(registrations.length, 1)
  assert.equal(registrations[0].id, pkg.name)
  assert.deepEqual([...client.inject].sort(), ['conversation', 'sessions', 'slots', 'uiConversation'])
  assert.ok(pkg.dsh.client.inject.includes('@deepseek-ai/dsh-client-ui-chat'))
  const slots = mount(t)
  assert.equal(slots.get('tool.call.toolview').spec.key, 'pp_lesson')
  const entry = slots.get('conversation.input.left').render({ sessionId: 'active' })
  assert.equal(entry.type, 'button')
  assert.match(entry.props['aria-label'], /课堂/)
  assert.equal(typeof entry.props.onClick, 'function')
})

test('partial calls wait for result metadata before offering the classroom', t => {
  const { render } = mount(t).get('tool.call.toolview')
  for (const phase of ['preparing', 'start']) {
    const row = render({ sessionId: 'active', phase, block: {} })
    assert.equal(row.props.role, 'status')
    assert.equal(row.props.onClick, undefined)
  }
})

test('a complete lesson card shows the model’s title, goal and count without the answers', t => {
  const { render } = mount(t).get('tool.call.toolview')
  const lesson = { ...sampleLesson, title: '课堂实例', chapters: sampleLesson.chapters.slice(0, 1) }
  const card = render({ sessionId: 'active', phase: 'result', block: { meta: { lesson } } })
  assert.equal(card.type, 'button')
  assert.equal(typeof card.props.onClick, 'function')
  assert.ok(text(card).includes(lesson.title))
  assert.ok(text(card).includes(lesson.goal))
  assert.match(text(card), /1\s*节/)
  assert.ok(!text(card).includes(lesson.chapters[0].quiz.explain))
})

test('the turn tail reads this session and turn only, including nested program calls', t => {
  const binding = {}
  const completed = (callId, title) => ({
    kind: 'tool-result', name: 'pp_lesson', callId, isError: false,
    meta: { lesson: { ...sampleLesson, title } }, subCalls: [],
  })
  const source = {
    turnDataSource(turn, kind) {
      assert.equal(kind, 'tool-call')
      assert.equal(typeof turn, 'number')
      return { getSnapshot: () => turn === 7 ? [
        { root: completed('a', '下午的课') },
        { root: { name: 'run_code', kind: 'tool-result', subCalls: [completed('b', '课后复习')] } },
      ] : [] }
    },
  }
  const { render, spec } = mount(t, {
    sessions: { binding: id => id === 'active' ? binding : undefined },
    uiConversation: { binding: token => {
      assert.equal(token, binding)
      return { target: key => {
        assert.equal(key, 'chat')
        return { getSnapshot: () => ({ nodes: source }) }
      } }
    } },
  }).get('conversation.chat.turnTail')
  assert.equal(spec.inject('expired').keyedHooks.lessonCalls('7'), undefined)
  const { keyedHooks } = spec.inject('active')
  const show = turn => render({
    sessionId: 'active', turn: { turn },
    useLessonCalls: key => {
      assert.equal(key, String(turn))
      return keyedHooks.lessonCalls(key).getSnapshot()
    },
  })
  assert.equal(show(6), null)
  const cards = show(7)
  assert.equal(cards.children.length, 2)
  assert.match(text(cards.children[0]), /下午的课/)
  assert.match(text(cards.children[1]), /课后复习/)
  for (const card of cards.children) {
    assert.equal(card.type, 'button')
    assert.equal(typeof card.props.onClick, 'function')
    assert.ok(text(card).includes(sampleLesson.goal))
    assert.match(text(card), /进入课堂/)
    assert.ok(!text(card).includes(sampleLesson.chapters[0].quiz.explain))
  }
  assert.equal(show(8), null)
})

test('empty, unrelated, pending and unsuccessful calls leave no turn-tail element', t => {
  const { render } = mount(t).get('conversation.chat.turnTail')
  const valid = { kind: 'tool-result', name: 'pp_lesson', meta: { lesson: sampleLesson } }
  for (const calls of [undefined, [], [
    { root: { ...valid, name: 'other' } },
    { root: { ...valid, kind: undefined, phase: 'start' } },
    { root: { ...valid, isError: true } },
    { root: { ...valid, meta: { lesson: {} } } },
  ]]) {
    assert.equal(render({ sessionId: 'active', turn: { turn: 8 }, useLessonCalls: () => calls }), null)
  }
})

test('explicit errors and invalid restored metadata cannot open a lesson', t => {
  const { render } = mount(t).get('tool.call.toolview')
  let inspections = 0
  const failure = render({
    sessionId: 'active', phase: 'result', inspect: () => inspections++,
    block: { isError: true, meta: { lesson: sampleLesson }, content: [{ type: 'text', text: '题干重复' }] },
  })
  assert.match(text(failure), /题干重复/)
  assert.equal(failure.props?.onClick, undefined)
  failure.children.find(child => child?.type === 'button').props.onClick()
  assert.equal(inspections, 1)
  for (const block of [{}, { meta: { lesson: { ...sampleLesson, chapters: [] } } }]) {
    const row = render({ sessionId: 'active', phase: 'result', block })
    assert.equal(row.props?.onClick, undefined)
    assert.match(text(row), /未能|无法|失败/)
  }
})

function composer(overrides = {}) {
  const binding = { ctx: {} }
  const snapshot = { phase: 'plain', draft: '', occurrences: [], attachmentIds: [], ...overrides }
  const calls = []
  const ctx = {
    sessions: { binding: id => id === 'active' ? binding : undefined },
    conversation: { input: {
      for(scope) {
        assert.equal(scope, binding.ctx)
        return {
          state: { getSnapshot: () => snapshot },
          setDraft: text => calls.push(['draft', text]),
          focus: () => calls.push(['focus']),
          submit: () => assert.fail('only the student may submit the draft'),
        }
      },
    } },
  }
  const write = (text, newCourse, current = binding) =>
    client.prepareDraft(ctx, 'active', current, text, newCourse)
  return { write, calls, binding }
}

test('preparing a question only fills the draft and defers focus to the caller', () => {
  const { write, calls } = composer()
  const focus = write('这个数是怎么来的？')
  assert.deepEqual(calls, [['draft', '这个数是怎么来的？']])
  focus()
  assert.deepEqual(calls.at(-1), ['focus'])
})

test('both writing modes preserve existing input and refuse stale session generations', () => {
  for (const newCourse of [true, false]) {
    const prompt = newCourse ? '/pp-edu 图像处理' : '如何理解灰度？'
    for (const state of [
      { draft: '未写完' }, { draft: ' ' }, { occurrences: [{ id: 'ref' }] },
      ...['claimed', 'adjudicating', 'submitting', 'sending'].map(phase => ({ phase })),
    ]) {
      const { write, calls } = composer(state)
      assert.throws(() => write(prompt, newCourse))
      assert.deepEqual(calls, [])
    }
    const { write, calls, binding } = composer()
    assert.throws(() => write(prompt, newCourse, null), /会话/)
    assert.throws(() => write(prompt, newCourse, { ...binding }), /会话/)
    assert.deepEqual(calls, [])
  }
})

test('existing attachments stay out of Q&A and remain available when starting a course', () => {
  const attachmentIds = ['booklet.pdf']
  const { write, calls } = composer({ attachmentIds })
  assert.throws(() => write('什么是直方图？'), /附件|材料|文件/)
  assert.deepEqual(calls, [])
  write('/pp-edu 按讲义讲解', true)
  assert.deepEqual(calls, [['draft', '/pp-edu 按讲义讲解']])
  assert.deepEqual(attachmentIds, ['booklet.pdf'])
})

test('a topic-free course command requires teaching material', () => {
  const empty = composer()
  assert.throws(() => empty.write('/pp-edu  ', true), /主题|教材/)
  assert.deepEqual(empty.calls, [])
  const files = composer({ attachmentIds: ['slides'] })
  files.write('/pp-edu ', true)
  assert.deepEqual(files.calls, [['draft', '/pp-edu ']])
})
