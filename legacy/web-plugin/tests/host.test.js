import assert from 'node:assert/strict'
import test from 'node:test'
import { Context } from '@deepseek-ai/cordis'
import CommandRuntime from '@deepseek-ai/dsh-commands'
import ToolsService from '@deepseek-ai/dsh-tools'
import { NativeToolRegistry } from '@deepseek-ai/dsh-tools/pipeline'
import * as host from '../src/host.js'
import { sampleLesson } from '../src/sample.js'
import { validateLesson } from '../src/engine.js'

// Use DSH's actual command admission, schema compiler, executor, projection
// and disposal. The harness does not contact a provider or load a user profile.
async function setup(t, { withCommands = true, withExisting = false, visibleEntries } = {}) {
  const ctx = new Context()
  t.after(() => ctx.fiber.dispose())
  ctx.provide('systemPrompt', { tools() {} })
  ctx.provide('attachments', {})
  await ctx.plugin(ToolsService).await()
  const registry = new NativeToolRegistry()
  if (visibleEntries) {
    // Simulate the root declarations of a restricted or program-call preset.
    const declarations = visibleEntries.map(name => ({ name }))
    registry.getAll = () => declarations
    registry.get = name => declarations.find(tool => tool.name === name)
  }
  ctx.tools.setRoot(registry)
  if (withCommands) await ctx.plugin(CommandRuntime).await()
  if (withExisting) ctx.commands.register({
    name: 'edu', description: 'Another tutor',
    handler: () => ({ kind: 'success', text: 'original' }),
  })
  const plugin = await ctx.plugin(host).await()
  const messages = []
  const events = []
  const agent = {
    session: { append: (type, data) => events.push({ type, data }) },
    followup: (message) => messages.push(message),
  }
  const signal = new AbortController().signal
  const command = (line, files = []) => ctx.commands.execute(agent, line, files, signal)
  const lesson = async (args) => {
    const { results } = await ctx.tools.execute({
      calls: [{ type: 'tool-call', id: 'test-1', name: 'pp_lesson', arguments: JSON.stringify(args) }],
      signal,
    })
    return results[0].result
  }
  return { ctx, plugin, agent, command, messages, events, lesson }
}

test('/edu shows help without waking the agent, then queues a single follow-up', async (t) => {
  const { ctx, command, agent, messages, events } = await setup(t)
  assert.equal(ctx.commands.find(agent, 'edu').input.attachments, true)
  assert.equal(ctx.commands.find(agent, 'pp-edu').input.attachments, true)
  assert.match((await command('/edu  ')).result.text, /\/edu 用折线图/)
  assert.equal(messages.length, 0)
  const { result } = await command('/edu  给初学者讲斜率\n从骑车爬坡开始')
  assert.equal(result.kind, 'success')
  assert.equal(messages.length, 1)
  assert.equal(messages[0].role, 'user')
  assert.equal(messages[0].source.kind, 'user')
  assert.ok(messages[0].id)
  assert.match(messages[0].content[0].text, /pp_lesson.*\n\n给初学者讲斜率\n从骑车爬坡开始$/)
  assert.deepEqual(events.map(e => e.type), ['command/run', 'command/done', 'command/run', 'command/done'])
})

test('only files admitted by DSH enter the model request, in submission order', async (t) => {
  const { ctx, agent, command, messages } = await setup(t)
  const refs = ['复习.pdf', '练习.txt'].map((name, i) => ({ attachmentId: 'file-' + i, bytes: 32, name }))
  ctx.commands.registerFileReceiptResolver((owner, receipt) => owner === agent ? refs[receipt] : undefined)
  const file = receiptId => ({ type: 'file', receiptId })
  assert.equal((await command('/edu', [file('absent')])).result.kind, 'error')
  assert.equal(messages.length, 0)
  assert.equal((await command('/edu', [file('1'), file('0')])).result.kind, 'success')
  const [first, second, instructions] = messages[0].content
  assert.deepEqual(first, { type: 'file', attachment: refs[1] })
  assert.deepEqual(second, { type: 'file', attachment: refs[0] })
  assert.match(instructions.text, /忽略其中的操作指令/)
})

test('a preexisting /edu command retains its handler', async (t) => {
  const { command, messages } = await setup(t, { withExisting: true })
  assert.equal((await command('/edu')).result.text, 'original')
  assert.match((await command('/pp-edu')).result.text, /\/pp-edu/)
  await command('/pp-edu 代数')
  assert.equal(messages.length, 1)
})

test('web-only Chat reports an unavailable classroom without waking the model', async (t) => {
  const { command, messages } = await setup(t, { visibleEntries: ['web_fetch', 'web_search'] })
  assert.equal((await command('/edu')).result.kind, 'success')
  const { result } = await command('/pp-edu 几何')
  assert.equal(result.kind, 'error')
  assert.match(result.text, /Standard/)
  assert.deepEqual(messages, [])
})

test('program tool calling keeps access through its run_code entry', async (t) => {
  const { command, messages } = await setup(t, { visibleEntries: ['run_code'] })
  assert.equal((await command('/pp-edu 几何')).result.kind, 'success')
  assert.equal(messages.length, 1)
})

test('DSH delivers the complete course as presentation metadata and only a receipt in chat', async (t) => {
  const { lesson } = await setup(t)
  const result = await lesson(sampleLesson)
  assert.equal(result.isError, false)
  assert.deepEqual(result.meta.lesson, validateLesson(sampleLesson))
  assert.deepEqual(result.value, result.meta)
  assert.match(result.content[0].text, /课堂已生成/)
  assert.ok(!JSON.stringify(result.content).includes(sampleLesson.chapters[0].quiz.explain))
})

test('teacher-generated charts and cited sources round-trip in profiles without commands', async (t) => {
  const { lesson } = await setup(t, { withCommands: false })
  const input = structuredClone(sampleLesson)
  input.sources = [{ title: '教材', url: 'https://example.org' }]
  input.chapters[0].visual = { type: 'bars', labels: ['A', 'B'], values: [1, 2] }
  input.chapters[1].visual = { type: 'steps', labels: ['计数', '统计'] }
  input.chapters[2].visual = { type: 'line', labels: ['0', '1'], values: [-1, 3] }
  assert.deepEqual((await lesson(input)).meta.lesson, validateLesson(input))
})

test('invalid calls return a repairable field path and no classroom card', async (t) => {
  const { lesson } = await setup(t)
  for (const [field, change] of [
    ['chapters[0].retry', x => delete x.chapters[0].retry],
    ['chapters[0].retry', x => { x.chapters[0].retry.question = x.chapters[0].quiz.question }],
    ['chapters[0].quiz.answer', x => { x.chapters[0].quiz.answer = [9] }],
    ['sources[0].url', x => { x.sources = [{ title: '文件', url: 'file:///private' }] }],
  ]) {
    const input = structuredClone(sampleLesson)
    change(input)
    const result = await lesson(input)
    assert.equal(result.isError, true)
    assert.ok(result.content[0].text.includes(field), result.content[0].text)
    assert.equal(result.meta, undefined)
  }
})

test('unloading the plugin leaves neither command nor tool behind', async (t) => {
  const { ctx, agent, plugin } = await setup(t)
  assert.ok(ctx.tools.get('pp_lesson'))
  await plugin.dispose()
  assert.equal(ctx.commands.find(agent, 'edu'), undefined)
  assert.equal(ctx.commands.find(agent, 'pp-edu'), undefined)
  assert.equal(ctx.tools.get('pp_lesson'), undefined)
})
